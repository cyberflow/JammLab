"""Offline, single-job bundled structure worker. Swift owns process lifecycle/cancellation."""
import argparse
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import sys

PROTOCOL_VERSION = 2
HELPER_VERSION = '2'


def bundle_root():
    return Path(getattr(sys, '_MEIPASS', Path(__file__).parent))


def atomic_json(path, value):
    path = Path(path)
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_text(json.dumps(value, allow_nan=False), encoding='utf-8')
    os.replace(temporary, path)


def validate_bundle(root):
    manifest = json.loads((root / 'helper-manifest.json').read_text())
    if manifest['protocolVersion'] != PROTOCOL_VERSION or manifest['helperVersion'] != HELPER_VERSION:
        raise ValueError('Bundled structure helper manifest is incompatible; rebuild the helper.')
    for relative, expected in manifest['modelFiles'].items():
        path = (root / 'models' / relative).resolve()
        if not path.is_relative_to((root / 'models').resolve()) or not path.is_file():
            raise ValueError(f'Missing bundled model {relative}; reinstall JammLab.')
        with path.open('rb') as stream:
            actual = hashlib.file_digest(stream, 'sha256').hexdigest()
        if actual != expected:
            raise ValueError(f'Corrupt bundled model {relative}; reinstall JammLab.')
    if not manifest['modelFiles']:
        raise ValueError('Bundled model manifest is empty.')
    return manifest


def owned_path(job, relative):
    if not isinstance(relative, str) or Path(relative).is_absolute() or '..' in Path(relative).parts:
        raise ValueError('Job paths must be relative to the staged job directory.')
    path = (job / relative).resolve()
    if not path.is_relative_to(job) or path == job:
        raise ValueError('Job path escapes the staged directory.')
    return path


def execute_job(job, *, root=None, backend_factory=None, analyze_fn=None, group_fn=None):
    job = Path(job).resolve()
    root = Path(root) if root is not None else bundle_root()
    request = json.loads((job / 'request.json').read_text())
    job_id = request['jobID']
    if request.get('protocolVersion') != PROTOCOL_VERSION or job_id != job.name:
        raise ValueError('Structure job identity or protocol is incompatible.')

    def status(phase, message):
        atomic_json(job / 'status.json', dict(protocolVersion=PROTOCOL_VERSION, jobID=job_id, phase=phase, message=message))

    try:
        status('checkingBackend', 'Checking bundled models')
        validate_bundle(root)
        audio = owned_path(job, request['audioRelativePath'])
        stems = owned_path(job, request['stemsRelativeDirectory']) if request.get('stemsRelativeDirectory') else None
        runtime = job / 'runtime'
        runtime.mkdir(exist_ok=True)
        # Writable caches must never point into the signed model bundle or the developer's home.
        os.environ['MPLCONFIGDIR'] = str(runtime / 'matplotlib')
        os.environ['NUMBA_CACHE_DIR'] = str(runtime / 'numba')
        os.environ['HF_HUB_OFFLINE'] = '1'
        os.environ['TRANSFORMERS_OFFLINE'] = '1'
        os.environ['NATTEN_MLX_BACKEND'] = 'metal'
        if backend_factory is None:
            from music_structure.backend import MLXBackend
            backend_factory = MLXBackend
        if analyze_fn is None:
            from music_structure.pipeline import analyze
            analyze_fn = analyze
        status('processing', 'Analyzing music structure')
        analyze_fn(audio, job / 'output', backend_factory(root / 'models'), embeddings=True, stems_dir=stems)
        status('grouping', 'Finding repeated sections')
        if group_fn is None:
            from music_structure.grouping import enrich_analysis
            group_fn = enrich_analysis
        group_fn(job / 'output')
        atomic_json(job / 'result.json', dict(protocolVersion=PROTOCOL_VERSION, jobID=job_id,
                                              resultRelativePath='output/result.json'))
        status('completed', 'Music structure analysis complete')
    except Exception as error:
        status('failed', f'{type(error).__name__}: {error}')
        raise


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    command = parser.add_mutually_exclusive_group(required=True)
    command.add_argument('--capabilities', action='store_true')
    command.add_argument('--self-test', action='store_true')
    command.add_argument('--job', type=Path)
    args = parser.parse_args(argv)
    try:
        if args.job:
            execute_job(args.job)
        else:
            manifest = validate_bundle(bundle_root())
            if args.self_test:
                import mlx.core as mx
                mx.eval(mx.ones((1,)))
                from mlx_audio_io._native_loader import load_native_module
                load_native_module()  # Preserve upstream RECORD, signature and ABI checks.
            print(json.dumps(dict(protocolVersion=PROTOCOL_VERSION, helperVersion=HELPER_VERSION,
                                  model=manifest['model'], python=sys.version.split()[0],
                                  mlx=importlib.metadata.version('mlx'), offline=True)))
        return 0
    except Exception as error:
        print(f'{type(error).__name__}: {error}', file=sys.stderr)
        return 3


if __name__ == '__main__':
    import multiprocessing
    multiprocessing.freeze_support()
    raise SystemExit(main())
