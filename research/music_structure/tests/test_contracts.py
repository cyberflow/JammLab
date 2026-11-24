from copy import deepcopy
import json
import math
import pytest
from music_structure.contracts import AnalysisError, normalize_label, normalize_sections, validate_result, validate_schema


@pytest.mark.parametrize('label, expected', [('Inst', 'instrumental'), (' SOLO ', 'solo'), ('end', 'unknown'), ('novel-label', 'unknown')])
def test_labels(label, expected):
    assert normalize_label(label) == expected


@pytest.mark.parametrize('start,end', [(float('nan'), 1), (0, float('inf')), (1, 1), (-1, 1), (0, 2.1)])
def test_invalid_boundaries(start, end):
    with pytest.raises(AnalysisError):
        normalize_sections([{'start': start, 'end': end, 'label': 'intro'}], 2)


def test_rounding_only_final_endpoint():
    sections, corrections = normalize_sections([{'start': 0, 'end': 2.01, 'label': 'novel'}], 2.001)
    assert sections[0]['end'] == 2.001
    assert sections[0]['raw_label'] == 'novel'
    assert sections[0]['confidence'] is None
    assert len(corrections) == 1
    with pytest.raises(AnalysisError):
        normalize_sections([{'start': 0, 'end': 2.02, 'label': 'intro'}], 2.001)


def test_overlap_and_sort_rejected():
    for sections in ([{'start': 0, 'end': 1.1, 'label': 'intro'}, {'start': 1, 'end': 2, 'label': 'verse'}],
                     [{'start': 1, 'end': 2, 'label': 'intro'}, {'start': 0, 'end': 1, 'label': 'verse'}]):
        with pytest.raises(AnalysisError):
            normalize_sections(sections, 2)


def test_contract_and_missing_optional_artifacts(result):
    validate_result(result)
    assert result['artifacts']['embeddings'] is None
    assert result['artifacts']['activations'] is None
    for mutate in (lambda r: r.update(schema_version=2),
                   lambda r: r['sections'][0].update(confidence=0.9),
                   lambda r: r['rhythm'].update(beats=[1.0, 0.5]),
                   lambda r: r['rhythm'].update(bpm=float('nan')),
                   lambda r: r['sections'][0].update(end=3)):
        changed = deepcopy(result)
        mutate(changed)
        with pytest.raises(AnalysisError):
            validate_result(changed)
