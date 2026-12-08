import json
from pathlib import Path

import numpy as np
import pytest

from music_structure.contracts import AnalysisError, validate_result
from music_structure.grouping import cluster, group_sections


def inputs(count=3):
    x = np.zeros((4, count * 400, 24), dtype=np.float32)
    x[:, :400, 0] = 1
    if count > 1:
        x[:, 400:800, 1] = 1
    if count > 2:
        x[:, 800:1200, 0] = 1
    metadata = dict(schema_version=1, frame_rate_hz=100, frame_origin_seconds=0,
                    audio_duration_seconds=count * 4, stems=['bass', 'drums', 'other', 'vocals'],
                    embeddings=dict(axes=['stem', 'frame', 'feature'], time_axis=1, shape=list(x.shape), dtype='float32'))
    sections = [dict(start=i * 4, end=(i + 1) * 4) for i in range(count)]
    return x, metadata, sections, count * 4


def test_repeated_material_without_labels_and_determinism():
    args = inputs()
    result = group_sections(*args)
    assert result['assignments'] == [0, 1, 0]
    assert group_sections(*args) == result
    args[2][0]['label'] = 'chorus'
    args[2][2]['label'] = 'verse'
    assert group_sections(*args) == result


def test_temporal_order_is_preserved():
    x, m, sections, duration = inputs()
    for i in range(4):
        x[:, i * 100:(i + 1) * 100, :] = 0
        x[:, i * 100:(i + 1) * 100, i] = 1
    x[:, 800:1200, :] = x[:, :400, :][:, ::-1, :]
    result = group_sections(x, m, sections, duration)
    assert result['assignments'][0] != result['assignments'][2]


def test_chain_ties_and_duration_ratio():
    similarity = np.array([[1, .95, .8], [.95, 1, .95], [.8, .95, 1]])
    assert cluster(similarity, [4, 4, 4], [0, 1, 2]) == [0, 0, 1]
    assert cluster(np.ones((3, 3)), [4, 4, 10], [0, 1, 2]) == [0, 0, 1]
    assert cluster(np.ones((3, 3)), [4, 4, 4], [0, 1, 2]) == [0, 0, 0]


def test_short_and_degenerate_are_explicitly_unassigned():
    x, m, sections, duration = inputs()
    x[:, :400] = 1e-12
    sections[1]['end'] = 5
    result = group_sections(x, m, sections, duration)
    assert result['assignments'] == [None, None, 0]
    assert result['unassigned_reasons'] == ['degenerate_embedding', 'short_section', None]


@pytest.mark.parametrize('bad', ['nan', 'axes', 'rate', 'origin', 'shape', 'duration'])
def test_invalid_artifacts_rejected(bad):
    x, m, s, d = inputs()
    if bad == 'nan': x[0, 0, 0] = np.nan
    if bad == 'axes': m['embeddings']['axes'] = ['frame', 'stem', 'feature']
    if bad == 'rate': m['frame_rate_hz'] = 50
    if bad == 'origin': m['frame_origin_seconds'] = 1
    if bad == 'shape': m['embeddings']['shape'] = [4, 1, 24]
    if bad == 'duration': m['audio_duration_seconds'] = d + 1
    with pytest.raises(AnalysisError): group_sections(x, m, s, d)


def test_empty_and_bounded_work():
    x, m, _, d = inputs()
    assert group_sections(x, m, [], d)['assignments'] == []
    with pytest.raises(AnalysisError, match='512'):
        group_sections(x, m, [dict(start=i / 100, end=(i + 1) / 100) for i in range(513)], d)


def test_grouping_contract_rejects_bad_assignments():
    from copy import deepcopy
    fixture = Path(__file__).parents[3] / 'JammLabTests/Fixtures/MusicStructure/phase6-grouped-result-v1.json'
    result = json.loads(fixture.read_text())
    validate_result(result)
    for value in [[0], [1] * 11, [True] * 11, [0.5] * 11, [-1] * 11]:
        invalid = deepcopy(result)
        invalid['structural_grouping']['assignments'] = value
        with pytest.raises(AnalysisError): validate_result(invalid)
    invalid = deepcopy(result)
    invalid['structural_grouping']['algorithm'] = 'future'
    with pytest.raises(AnalysisError): validate_result(invalid)
