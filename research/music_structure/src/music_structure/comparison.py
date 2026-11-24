"""Compare two modes on identical audio. Agreement is not ground-truth quality."""
from pathlib import Path
import numpy as np
from .contracts import AnalysisError, read_json, validate_result
from .evaluation import evaluate


def compare(native_dir: Path, reused_dir: Path):
    a, b = (read_json(p / 'result.json') for p in (native_dir, reused_dir))
    validate_result(a)
    validate_result(b)
    if a['audio']['fingerprint'] != b['audio']['fingerprint']:
        raise AnalysisError('Comparison requires the same audio fingerprint')
    identity_keys = ('provider', 'provider_version', 'provider_commit', 'model_version', 'pipeline_version')
    if any(a['analysis'][key] != b['analysis'][key] for key in identity_keys):
        raise AnalysisError('Comparison requires matching provider, model and pipeline versions')
    am, bm = (read_json(p / 'artifacts.json') for p in (native_dir, reused_dir))
    temporal_keys = ('schema_version', 'frame_rate_hz', 'frame_origin_seconds', 'frame_to_seconds',
                     'audio_duration_seconds', 'frame_support', 'stems')
    if any(am.get(key) != bm.get(key) for key in temporal_keys):
        raise AnalysisError('Comparison requires matching artifact temporal metadata and stem ordering')
    reference = {'schema_version': 1, 'audio': a['audio']['filename'], 'fingerprint': a['audio']['fingerprint'],
                 'duration': a['audio']['duration'],
                 'sections': [{k: s[k] for k in ('start', 'end', 'label')} for s in a['sections']]}
    report = {'schema_version': 1, 'meaning': 'mode agreement only; native predictions are not ground truth',
              'agreement': evaluate(b, reference),
              'native_metrics': read_json(native_dir / 'metrics.json'),
              'reused_metrics': read_json(reused_dir / 'metrics.json'),
              'embeddings': None, 'activations': None}
    for key, filename in [('embeddings', 'embeddings.npy'), ('activations', 'activations.npz')]:
        if not all((p / filename).exists() for p in (native_dir, reused_dir)):
            continue
        if am.get(key) != bm.get(key):
            raise AnalysisError(f'Incompatible {key} metadata: check axes, dtype, labels and representation')
        first, second = (np.load(p / filename, allow_pickle=False) for p in (native_dir, reused_dir))
        def difference(x, y):
            if x.shape != y.shape:
                return {'compatible_shape': False, 'native_shape': list(x.shape), 'reused_shape': list(y.shape)}
            return {'compatible_shape': True, 'shape': list(x.shape),
                    'mean_absolute_difference': float(np.mean(np.abs(x - y))),
                    'max_absolute_difference': float(np.max(np.abs(x - y)))}
        if key == 'embeddings':
            report[key] = difference(first, second)
        else:
            with first, second:
                report[key] = {name: difference(first[name], second[name]) for name in first.files}
    return report
