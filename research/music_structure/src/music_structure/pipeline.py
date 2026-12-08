"""Validate, infer and publish a complete result; CLI-independent orchestration."""
from datetime import datetime, timezone
from pathlib import Path
import os
import platform
import resource
import shutil
import tempfile
import time
import uuid

from . import __version__
from .artifacts import export_artifacts
from .audio import inspect_audio
from .contracts import AnalysisError, normalize_sections, read_json, validate_result, write_json

OWNED_FILES = {'result.json', 'raw_result.json', 'artifacts.json', 'metrics.json',
               'embeddings.npy', 'activations.npz'}


def validate_replacement(directory: Path) -> None:
    if not (directory / 'result.json').is_file():
        raise AnalysisError('--force only replaces a previous complete analysis directory')
    validate_result(read_json(directory / 'result.json'))
    if any(p.name not in OWNED_FILES or not p.is_file() or p.is_symlink() for p in directory.iterdir()):
        raise AnalysisError('--force refuses directories with foreign files, subdirectories or symbolic links')


def analyze(input_path: Path, output_dir: Path, backend, *, embeddings=False,
            activations=False, stems_dir: Path | None = None, force=False) -> dict:
    input_path, output_dir = Path(input_path).resolve(), Path(output_dir).absolute()
    if output_dir.is_symlink():
        raise AnalysisError('Output directory must not be a symbolic link')
    output_dir = output_dir.resolve()
    if output_dir == input_path or output_dir in input_path.parents:
        raise AnalysisError('Output directory must not contain the input audio')
    if stems_dir and (output_dir == Path(stems_dir).resolve() or output_dir in Path(stems_dir).resolve().parents):
        raise AnalysisError('Output directory must not contain source stems')
    if output_dir.exists():
        if not force:
            raise AnalysisError('Output already exists; choose a new directory or use --force')
        validate_replacement(output_dir)
    started = time.perf_counter()
    audio = inspect_audio(input_path)
    validation_seconds = time.perf_counter() - started
    output_dir.parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(tempfile.mkdtemp(prefix='.music-structure-', dir=output_dir.parent))
    try:
        payload = backend.run(input_path, audio, embeddings=embeddings, activations=activations, stems_dir=stems_dir)
        raw = payload['raw']
        sections, corrections = normalize_sections(raw['segments'], audio['duration'])
        export_artifacts(temporary, payload.get('embeddings'), payload.get('activations'),
                         want_embeddings=embeddings, want_activations=activations,
                         duration=audio['duration'], provenance=payload.get('provenance', {}))
        write_json(temporary / 'raw_result.json', raw)
        total = time.perf_counter() - started
        metrics = dict(payload.get('metrics', {}), schema_version=1, status='success',
                       audio_duration_seconds=audio['duration'], total_processing_seconds=total,
                       validation_seconds=validation_seconds, real_time_factor=total / audio['duration'],
                       sections=len(sections), cached_result=False)
        metrics['peak_process_rss_bytes'] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if platform.system() == 'Darwin' else 1024)
        metrics['rss_scope'] = 'process lifetime high-water mark through artifact export; includes imports'
        result = {'schema_version': 1, 'audio': audio,
                  'analysis': dict(backend.identity, pipeline_version=__version__,
                                   analyzed_at=datetime.now(timezone.utc).isoformat(),
                                   processing_time_seconds=total, corrections=corrections),
                  'rhythm': {key: raw.get(key) for key in ('bpm', 'beats', 'downbeats')},
                  'sections': sections,
                  'artifacts': {'raw_result': 'raw_result.json', 'embeddings': 'embeddings.npy' if embeddings else None,
                                'activations': 'activations.npz' if activations else None,
                                'metadata': 'artifacts.json', 'metrics': 'metrics.json'}}
        validate_result(result)
        write_json(temporary / 'metrics.json', metrics)
        write_json(temporary / 'result.json', result)
        # Preserve a previous successful run until the replacement is fully valid.
        backup = output_dir.with_name('.' + output_dir.name + '.backup-' + uuid.uuid4().hex)
        if output_dir.exists():
            if not force:
                raise AnalysisError('Output was created during inference; select a new output directory')
            validate_replacement(output_dir)
            os.rename(output_dir, backup)
        try:
            os.rename(temporary, output_dir)
        except BaseException:
            if backup.exists():
                os.rename(backup, output_dir)
            raise
        if backup.exists():
            shutil.rmtree(backup)
        return result
    finally:
        if temporary.exists():
            shutil.rmtree(temporary)
