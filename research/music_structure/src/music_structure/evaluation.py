"""Independent manual annotations only; no structural-group metrics."""
import numpy as np
from mir_eval.util import match_events

from .contracts import AnalysisError, normalize_label, validate_result, validate_schema, validate_sections


def boundary_metrics(reference, predicted, tolerance):
    matches = len(match_events(np.asarray(reference, dtype=float), np.asarray(predicted, dtype=float), tolerance))
    # Follow mir_eval's zero convention when either event set is empty.
    precision = matches / len(predicted) if len(predicted) else 0.0
    recall = matches / len(reference) if len(reference) else 0.0
    return {'precision': precision, 'recall': recall,
            'f1': 2 * precision * recall / (precision + recall) if precision + recall else 0.0,
            'matches': matches, 'reference_count': len(reference), 'prediction_count': len(predicted)}


def evaluate(prediction: dict, reference: dict) -> dict:
    validate_result(prediction)
    validate_schema(reference, 'annotation')
    duration = reference['duration']
    validate_sections(reference['sections'], duration)
    if abs(prediction['audio']['duration'] - duration) > 0.01:
        raise AnalysisError('Reference duration does not match prediction (tolerance 10 ms)')
    if reference.get('fingerprint'):
        if reference['fingerprint'] != prediction['audio']['fingerprint']:
            raise AnalysisError('Reference and prediction audio fingerprints differ')
        identity = 'sha256'
    else:
        if reference['audio'] != prediction['audio']['filename']:
            raise AnalysisError('Reference audio filename differs; provide matching filename or fingerprint')
        identity = 'filename_and_duration_only'
    ref, pred = reference['sections'], prediction['sections']

    def boundaries(sections, own_duration):
        return sorted({item[k] for item in sections for k in ('start', 'end') if 0 < item[k] < own_duration})

    boundary = {str(t): boundary_metrics(boundaries(ref, duration),
                boundaries(pred, prediction['audio']['duration']), t) for t in (0.5, 3.0)}
    # Sweep all interval endpoints; gaps and null reference labels are unscored.
    endpoints = sorted({0, duration, *(min(duration, s[k]) for s in ref + pred for k in ('start', 'end'))})
    confusion, scored, correct = {}, 0.0, 0.0
    ri = pi = 0
    for start, end in zip(endpoints, endpoints[1:]):
        midpoint = (start + end) / 2
        while ri < len(ref) and ref[ri]['end'] <= midpoint:
            ri += 1
        while pi < len(pred) and pred[pi]['end'] <= midpoint:
            pi += 1
        r = ref[ri] if ri < len(ref) and ref[ri]['start'] <= midpoint < ref[ri]['end'] else None
        p = pred[pi] if pi < len(pred) and pred[pi]['start'] <= midpoint < pred[pi]['end'] else None
        if r is None or r['label'] is None or normalize_label(r['label']) == 'unknown':
            continue
        rlabel = normalize_label(r['label'])
        plabel = p['label'] if p else 'unknown'
        seconds = end - start
        scored += seconds
        correct += seconds if rlabel == plabel else 0
        row = confusion.setdefault(rlabel, {})
        row[plabel] = row.get(plabel, 0.0) + seconds
    labels = sorted(set(confusion) | {p for row in confusion.values() for p in row})
    per_label = {}
    for label in labels:
        tp = confusion.get(label, {}).get(label, 0.0)
        actual = sum(confusion.get(label, {}).values())
        estimated = sum(row.get(label, 0.0) for row in confusion.values())
        per_label[label] = {'precision': tp / estimated if estimated else None,
                            'recall': tp / actual if actual else None, 'reference_seconds': actual}
    return {'schema_version': 1, 'identity_check': identity, 'boundary': boundary,
            'time_weighted_label_accuracy': correct / scored if scored else None,
            'scored_seconds': scored, 'excluded_seconds': duration - scored,
            'per_label': per_label, 'confusion_seconds': confusion,
            'policy': 'endpoints excluded; unknown/null reference excluded for labels; unknown predictions count as errors; groups ignored'}
