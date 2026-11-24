import pytest
from conftest import MockBackend
from music_structure.comparison import compare
from music_structure.contracts import AnalysisError, read_json, write_json
from music_structure.pipeline import analyze


def test_comparison_requires_semantic_compatibility(audio, tmp_path):
    a, b = tmp_path / 'a', tmp_path / 'b'
    for directory in (a, b):
        analyze(audio, directory, MockBackend(), embeddings=True, activations=True)
    report = compare(a, b)
    assert report['embeddings']['compatible_shape'] is True
    assert report['embeddings']['mean_absolute_difference'] == 0
    meta = read_json(b / 'artifacts.json')
    meta['activations']['label_order'].reverse()
    write_json(b / 'artifacts.json', meta)
    with pytest.raises(AnalysisError, match='metadata'):
        compare(a, b)
    result = read_json(b / 'result.json')
    result['analysis']['model_version'] = 'another-model'
    write_json(b / 'result.json', result)
    with pytest.raises(AnalysisError, match='versions'):
        compare(a, b)
