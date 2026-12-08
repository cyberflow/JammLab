"""Pinned All-In-One MLX adapter. No detection algorithms or production integration."""
from dataclasses import asdict
from pathlib import Path
import importlib.metadata
import os
import platform
import time

from .audio import load_jammlab_stems
from .contracts import AnalysisError, fingerprint, write_json

COMMIT = '8f67ccd0f6460a1e02bc1c68d6d1c3572a16e368'
MODEL = 'harmonix-fold0'
MODEL_SOURCE = 'da5f3474503fde41860b454a48bc9e7899cd5dfa'
WEIGHTS = {
    'harmonix-fold0_mlx.npz': '2d04d162842b048c34d9476c061f2612e4b9cd339d264aa2fb6ec88c59fde1c0',
    'harmonix-fold0_mlx.yaml': '669edb57eb2e1a527081b0e1c41455314a5a1b093f30b2407d9ba356e6f0a2d5',
}


class SingleModelAdapter:
    """Upstream helpers pass return_embeddings, which the single model does not accept.

    The pinned single model always returns hidden states. Do not monkeypatch it or
    change numerical behavior; compilation is intentionally disabled in this PoC.
    """
    def __init__(self, model):
        self.model = model
        self.cfg = model.cfg

    def __call__(self, inputs, *, return_embeddings=False):
        return self.model(inputs)


def check_runtime():
    if platform.system() != 'Darwin' or platform.machine() != 'arm64':
        raise AnalysisError('MLX inference requires native arm64 Python on Apple Silicon macOS')
    try:
        version = importlib.metadata.version('all-in-one-mlx')
        direct = importlib.metadata.distribution('all-in-one-mlx').read_text('direct_url.json')
        import json
        installed_commit = json.loads(direct or '{}').get('vcs_info', {}).get('commit_id')
        if version != '1.0.14' or installed_commit != COMMIT:
            raise AnalysisError('Backend is not the evaluated commit; reinstall with uv sync --locked --extra inference')
    except importlib.metadata.PackageNotFoundError as exc:
        raise AnalysisError('Install inference extras with uv sync --locked --extra inference') from exc


def validate_weights(cache: Path):
    for name, digest in WEIGHTS.items():
        path = cache / 'structure' / name
        if not path.is_file() or fingerprint(path) != 'sha256:' + digest:
            raise AnalysisError(f'Missing or corrupt {name}; run music-structure prepare --cache-dir {cache}')


def prepare(cache: Path):
    """Only this operation downloads; inference uses explicit paths with conversion disabled."""
    check_runtime()
    cache = cache.resolve()
    cache.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault('TORCH_HOME', str(cache / 'torch'))
    from allin1_mlx.models.loaders_mlx import _download_verified_file
    started = time.perf_counter()
    for name, digest in WEIGHTS.items():
        _download_verified_file(name, digest, cache / 'structure')
    structure_seconds = time.perf_counter() - started
    from demucs_mlx.mlx_convert import load_mlx_model, convert_htdemucs_weights, SafeCacheError
    started = time.perf_counter()
    try:
        load_mlx_model('htdemucs', cache_dir=str(cache / 'demucs'), auto_convert=False, verbose=False)
    except (FileNotFoundError, SafeCacheError):
        convert_htdemucs_weights('htdemucs', output_dir=str(cache / 'demucs'), verbose=True)
    report = {'schema_version': 1, 'structure_download_or_verify_seconds': structure_seconds,
              'demucs_download_conversion_or_verify_seconds': time.perf_counter() - started,
              'model': MODEL, 'structure_source_revision': MODEL_SOURCE,
              'files': {str(p.relative_to(cache)): fingerprint(p) for folder in ('structure', 'demucs')
                        for p in (cache / folder).rglob('*') if p.is_file()}}
    write_json(cache / 'preparation.json', report)
    return report


class MLXBackend:
    identity = {'provider': 'all-in-one-mlx', 'provider_version': '1.0.14',
                'provider_commit': COMMIT, 'model_version': MODEL + '@' + MODEL_SOURCE}

    def __init__(self, cache_dir: Path):
        self.cache = Path(cache_dir).resolve()
        self.model = None
        self.separator = None

    def run(self, path, audio, *, embeddings=False, activations=False, stems_dir=None):
        started = time.perf_counter()
        check_runtime()
        validate_weights(self.cache)
        os.environ.setdefault('NATTEN_MLX_BACKEND', 'metal')
        os.environ.setdefault('MPLCONFIGDIR', str(self.cache / 'matplotlib'))
        os.environ.setdefault('NUMBA_CACHE_DIR', str(self.cache / 'numba'))
        import mlx.core as mx
        from allin1_mlx.models.loaders_mlx import load_pretrained_model_mlx
        from allin1_mlx.helpers import run_inference_mlx_spec
        from allin1_mlx.spectrogram import spectrogram_from_stems
        mx.reset_peak_memory()
        if self.model is None:
            model = load_pretrained_model_mlx(model_name=MODEL, weights_dir=self.cache / 'structure')
            mx.eval(model.parameters())
            self.model = SingleModelAdapter(model)
        if stems_dir is None and self.separator is None:
            from demucs_mlx.mlx_convert import load_mlx_model
            try:
                self.separator = load_mlx_model('htdemucs', cache_dir=str(self.cache / 'demucs'),
                                                auto_convert=False, verbose=False)
            except (FileNotFoundError, ValueError) as exc:
                raise AnalysisError(f'Native separation cache unavailable; run music-structure prepare: {exc}') from exc
            for member in getattr(self.separator, 'models', [self.separator]):
                member.eval()
                mx.eval(member.parameters())
        initialized = time.perf_counter()
        if stems_dir is not None:
            stems, rate, provenance = load_jammlab_stems(Path(stems_dir), path, audio)
        else:
            # Same decode/apply path and defaults as demucs_mlx.api.Separator.
            # Its constructor hardcodes a global cache, so use its public lower-level
            # loader/apply functions to make preparation explicit and inference offline.
            import mlx_audio_io
            from demucs_mlx.apply_mlx import apply_model
            from demucs_mlx.defaults import DEFAULT_BATCH_SIZE
            samples, rate = mlx_audio_io.load(str(path), sr=44100, dtype='float32')
            wav = mx.transpose(samples, (1, 0))
            if wav.shape[0] == 1:
                wav = mx.broadcast_to(wav, (2, wav.shape[1]))
            estimates = apply_model(self.separator, wav[None, ...], shifts=1, split=True,
                                    overlap=0.25, segment=None, progress=False,
                                    batch_size=DEFAULT_BATCH_SIZE, seed=1234)
            mx.eval(estimates)
            stems = {name: estimates[0, i] for i, name in enumerate(self.separator.sources)}
            provenance = {'mode': 'native', 'separator': 'demucs-mlx', 'version': importlib.metadata.version('demucs-mlx'),
                          'model': 'htdemucs', 'seed': 1234, 'shifts': 1, 'overlap': 0.25,
                          'sample_rate': rate, 'normalization': 'upstream apply_model behavior'}
        separated = time.perf_counter()
        spec = spectrogram_from_stems(stems, rate, backend='mlx', return_mx=True)
        mx.eval(spec)
        preprocessed = time.perf_counter()
        timing = {}
        result = run_inference_mlx_spec(path, spec, self.model, include_activations=activations,
                                        include_embeddings=embeddings, compile_forward=False, timings=timing)
        raw = {key: getattr(result, key) for key in ('bpm', 'beats', 'downbeats', 'beat_positions')}
        raw.update(path=str(result.path), segments=[asdict(s) for s in result.segments])
        metrics = {'model_initialization_seconds': initialized - started,
                   'source_separation_seconds': separated - initialized if stems_dir is None else 0.0,
                   'stems_loading_seconds': separated - initialized if stems_dir is not None else 0.0,
                   'preprocessing_seconds': preprocessed - separated,
                   'inference_seconds': timing['nn'][1] - timing['nn'][0],
                   'postprocessing_seconds': timing['postprocess'][1] - timing['postprocess'][0],
                   'mlx_peak_bytes': mx.get_peak_memory(), 'mlx_scope': 'reset before initialization; MLX allocator only',
                   'model_download_seconds': 0.0}
        return {'raw': raw, 'embeddings': result.embeddings, 'activations': result.activations,
                'provenance': provenance, 'metrics': metrics}
