import os
from pathlib import Path
import pytest
from music_structure.backend import MLXBackend
from music_structure.pipeline import analyze
from music_structure.contracts import validate_result


@pytest.mark.inference
@pytest.mark.skipif(not os.environ.get('MUSIC_STRUCTURE_AUDIO'), reason='Set MUSIC_STRUCTURE_AUDIO and MUSIC_STRUCTURE_CACHE for opt-in real inference')
def test_real_inference(tmp_path):
    backend = MLXBackend(Path(os.environ['MUSIC_STRUCTURE_CACHE']))
    result = analyze(Path(os.environ['MUSIC_STRUCTURE_AUDIO']), tmp_path / 'smoke', backend,
                     embeddings=True, activations=True)
    validate_result(result)
    assert (tmp_path / 'smoke' / 'embeddings.npy').exists()
