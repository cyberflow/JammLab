from copy import deepcopy
import pytest
from music_structure.contracts import AnalysisError
from music_structure.evaluation import evaluate, boundary_metrics


def annotation(result):
    return {'schema_version': 1, 'audio': result['audio']['filename'], 'duration': 2,
            'sections': [{'start': 0, 'end': 1, 'label': 'intro', 'group': 'A'},
                         {'start': 1, 'end': 2, 'label': 'verse'}]}


def test_perfect_and_endpoints_excluded(result):
    report = evaluate(result, annotation(result))
    assert report['boundary']['0.5']['f1'] == 1
    assert report['boundary']['0.5']['reference_count'] == 1
    assert report['time_weighted_label_accuracy'] == 1
    assert report['scored_seconds'] == 2


def test_matching_is_one_to_one_and_tolerance():
    assert boundary_metrics([10], [9.8, 10.1], 0.5)['precision'] == 0.5
    assert boundary_metrics([10], [11], 0.5)['f1'] == 0
    assert boundary_metrics([10], [11], 3)['f1'] == 1
    assert boundary_metrics([], [], 0.5)['f1'] == 0


def test_weighting_unknown_and_unlabeled(result):
    ref = annotation(result)
    result['sections'][1]['label'] = 'unknown'
    report = evaluate(result, ref)
    assert report['time_weighted_label_accuracy'] == 0.5
    assert report['per_label']['verse']['recall'] == 0
    ref['sections'][1]['label'] = None
    report = evaluate(result, ref)
    assert report['time_weighted_label_accuracy'] == 1
    assert report['excluded_seconds'] == 1
    ref['sections'][0]['label'] = 'unknown'
    assert evaluate(result, ref)['time_weighted_label_accuracy'] is None


def test_reference_identity_and_validation(result):
    for key, value in [('duration', 3), ('audio', 'wrong.wav'), ('fingerprint', 'sha256:' + '0' * 64), ('schema_version', 2)]:
        ref = annotation(result)
        ref[key] = value
        with pytest.raises(AnalysisError):
            evaluate(result, ref)


def test_fractional_intervals_and_gaps(result):
    ref = annotation(result)
    ref['sections'] = [{'start': 0.25, 'end': 1.5, 'label': 'intro'}]
    report = evaluate(result, ref)
    assert report['scored_seconds'] == 1.25
    assert report['time_weighted_label_accuracy'] == pytest.approx(0.6)


def test_near_equal_durations_do_not_create_end_boundary(result):
    ref = annotation(result)
    ref['duration'] = 2.005
    ref['sections'][-1]['end'] = 2.005
    report = evaluate(result, ref)
    assert report['boundary']['0.5']['prediction_count'] == 1
    assert report['boundary']['0.5']['f1'] == 1
    ref['duration'] = 1.995
    ref['sections'][-1]['end'] = 1.995
    report = evaluate(result, ref)
    assert report['boundary']['0.5']['prediction_count'] == 1
    assert report['scored_seconds'] == pytest.approx(1.995)
