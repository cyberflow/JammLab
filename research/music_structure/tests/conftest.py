from pathlib import Path
import numpy as np
import pytest
import soundfile as sf

from music_structure.pipeline import analyze


class MockBackend:
    identity = {'provider': 'mock', 'provider_version': '1', 'provider_commit': 'test', 'model_version': 'fixture'}

    def run(self, path, audio, **options):
        duration = audio['duration']
        frames = int(np.ceil(duration * 100))
        return {'raw': {'bpm': 120, 'beats': [0.5], 'downbeats': [0.5],
                        'segments': [{'start': 0, 'end': duration / 2, 'label': 'intro'},
                                     {'start': duration / 2, 'end': frames / 100, 'label': 'verse'}]},
                'embeddings': np.zeros((4, frames, 24), dtype=np.float32),
                'activations': {key: np.zeros((10, frames) if key == 'label' else frames, dtype=np.float32)
                                for key in ('beat', 'downbeat', 'segment', 'label')}}


@pytest.fixture
def audio(tmp_path):
    path = tmp_path / 'fixture.wav'
    sf.write(path, np.sin(np.arange(88200)[:, None] * 0.1).repeat(2, axis=1) * 0.1, 44100)
    return path


@pytest.fixture
def result(audio, tmp_path):
    return analyze(audio, tmp_path / 'result', MockBackend())
