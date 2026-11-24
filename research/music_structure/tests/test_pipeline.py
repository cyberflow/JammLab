import json
import subprocess
import sys
from pathlib import Path
import numpy as np
import pytest
import soundfile as sf
from conftest import MockBackend
from music_structure.audio import inspect_audio, load_audio, load_jammlab_stems, STEMS
from music_structure.artifacts import export_artifacts
from music_structure.backend import SingleModelAdapter, validate_weights
from music_structure.contracts import AnalysisError, read_json, write_json
from music_structure.pipeline import analyze


def test_input_validation(tmp_path):
    with pytest.raises(AnalysisError, match='does not exist'):
        inspect_audio(tmp_path / 'missing.wav')
    bad = tmp_path / 'bad.wav'
    bad.write_text('not audio')
    with pytest.raises(AnalysisError, match='Cannot decode'):
        inspect_audio(bad)
    bad = tmp_path / 'bad.txt'
    bad.write_text('x')
    with pytest.raises(AnalysisError, match='Unsupported'):
        inspect_audio(bad)
    sf.write(tmp_path / 'empty.wav', np.zeros((0, 2)), 44100)
    with pytest.raises(AnalysisError, match='nonempty'):
        inspect_audio(tmp_path / 'empty.wav')
    sf.write(tmp_path / 'nan.wav', np.array([np.nan]), 44100, subtype='FLOAT')
    with pytest.raises(AnalysisError, match='NaN'):
        inspect_audio(tmp_path / 'nan.wav')


def test_export_and_force_transaction(audio, tmp_path):
    output = tmp_path / 'out'
    analyze(audio, output, MockBackend(), embeddings=True, activations=True)
    meta = read_json(output / 'artifacts.json')
    assert meta['embeddings']['shape'] == [4, 200, 24]
    assert meta['activations']['heads']['label']['shape'] == [10, 200]
    assert np.load(output / 'embeddings.npy', allow_pickle=False).dtype == np.float32
    original = (output / 'result.json').read_bytes()
    class Missing(MockBackend):
        def run(self, *args, **kwargs):
            result = super().run(*args, **kwargs)
            result['embeddings'] = None
            return result
    with pytest.raises(AnalysisError, match='embeddings'):
        analyze(audio, output, Missing(), embeddings=True, force=True)
    assert (output / 'result.json').read_bytes() == original
    assert not list(tmp_path.glob('.music-structure-*'))
    with pytest.raises(AnalysisError, match='already exists'):
        analyze(audio, output, MockBackend())
    analyze(audio, output, MockBackend(), force=True)
    assert not (output / 'embeddings.npy').exists()
    with pytest.raises(AnalysisError, match='contain the input'):
        analyze(audio, tmp_path, MockBackend(), force=True)


def test_invalid_optional_artifacts(tmp_path):
    with pytest.raises(AnalysisError, match='activation heads'):
        export_artifacts(tmp_path, None, {}, want_embeddings=False, want_activations=True, duration=1, provenance={})
    with pytest.raises(AnalysisError, match='frame count'):
        export_artifacts(tmp_path, np.zeros((4, 99, 24), np.float32), None,
                         want_embeddings=True, want_activations=False, duration=1, provenance={})


def test_single_model_adapter_does_not_forward_unsupported_keyword():
    class Single:
        cfg = 'configuration'
        def __call__(self, inputs):
            return inputs + 1
    adapter = SingleModelAdapter(Single())
    assert adapter.cfg == 'configuration'
    assert adapter(3, return_embeddings=True) == 4
    assert adapter(3, return_embeddings=False) == 4


def test_missing_weights_never_download(tmp_path):
    with pytest.raises(AnalysisError, match='prepare'):
        validate_weights(tmp_path)


def test_stems_compatibility(audio, tmp_path):
    stems = tmp_path / 'stems'
    stems.mkdir()
    meta = {'modelName': 'htdemucs.yaml', 'stems': [{'type': name} for name in STEMS],
            'sourceFingerprint': {'fileSize': audio.stat().st_size}}
    write_json(stems / 'metadata.json', meta)
    data, rate = load_audio(audio)
    for name in STEMS:
        sf.write(stems / f'{name}.wav', data / 4, rate)
    loaded, rate, provenance = load_jammlab_stems(stems, audio, inspect_audio(audio))
    assert tuple(loaded) == STEMS and rate == 44100
    assert 'does not prove' in provenance['alignment']
    sf.write(stems / 'bass.wav', data[:-2], rate)
    with pytest.raises(AnalysisError, match='duration'):
        load_jammlab_stems(stems, audio, inspect_audio(audio))
    meta['modelName'] = 'htdemucs_6s.yaml'
    write_json(stems / 'metadata.json', meta)
    with pytest.raises(AnalysisError, match='two/six'):
        load_jammlab_stems(stems, audio, inspect_audio(audio))


@pytest.mark.integration
def test_cli_missing_input_exit_and_help(tmp_path):
    help_result = subprocess.run([sys.executable, '-m', 'music_structure', 'analyze', '--help'], capture_output=True, text=True)
    assert help_result.returncode == 0 and '--embeddings' in help_result.stdout
    failed = subprocess.run([sys.executable, '-m', 'music_structure', 'analyze', '--input', str(tmp_path / 'absent.wav'),
                             '--output-dir', str(tmp_path / 'out'), '--cache-dir', str(tmp_path / 'cache')], capture_output=True, text=True)
    assert failed.returncode == 2 and 'does not exist' in failed.stderr
    assert not (tmp_path / 'out').exists()


def test_force_preserves_foreign_files_and_parent_symlink(audio, tmp_path):
    output = tmp_path / 'out'
    analyze(audio, output, MockBackend())
    sentinel = output / 'manual-annotation.json'
    sentinel.write_text('keep me')
    with pytest.raises(AnalysisError, match='foreign'):
        analyze(audio, output, MockBackend(), force=True)
    assert sentinel.read_text() == 'keep me'
    alias = tmp_path / 'alias'
    alias.symlink_to(tmp_path, target_is_directory=True)
    with pytest.raises(AnalysisError, match='contain the input'):
        analyze(audio, alias / 'out' / '..', MockBackend(), force=True)


@pytest.mark.parametrize('fault, message', [('metadata', 'metadata.json'), ('file', 'does not exist'),
    ('rate', '44.1'), ('channels', 'stereo'), ('source', 'file size'), ('later_length', 'identical frame')])
def test_stem_rejections(audio, tmp_path, fault, message):
    directory = tmp_path / 'stems'
    directory.mkdir()
    data, rate = load_audio(audio)
    metadata = {'modelName': 'htdemucs.yaml', 'stems': [{'type': s} for s in STEMS],
                'sourceFingerprint': {'fileSize': audio.stat().st_size + (1 if fault == 'source' else 0)}}
    if fault != 'metadata':
        write_json(directory / 'metadata.json', metadata)
    for name in STEMS:
        if fault == 'file' and name == 'bass':
            continue
        samples = data[:, :1] if fault == 'channels' else data
        if fault == 'later_length' and name == 'vocals':
            samples = samples[:-1]
        sf.write(directory / f'{name}.wav', samples, 48000 if fault == 'rate' else rate)
    with pytest.raises(AnalysisError, match=message):
        load_jammlab_stems(directory, audio, inspect_audio(audio))
