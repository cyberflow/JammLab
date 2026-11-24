"""Audio validation and a conservative adapter for existing JammLab four-stem caches."""
from pathlib import Path

import numpy as np
import soundfile as sf

from .contracts import AnalysisError, fingerprint, read_json

STEMS = ('bass', 'drums', 'other', 'vocals')
SUFFIXES = {'.wav', '.flac', '.mp3', '.m4a', '.aac', '.ogg'}


def load_audio(path: Path):
    if not path.is_file():
        raise AnalysisError(f'Audio file does not exist: {path}')
    if path.suffix.lower() not in SUFFIXES:
        raise AnalysisError(f'Unsupported audio extension {path.suffix}; use WAV, FLAC, MP3, M4A, AAC or OGG')
    try:
        if path.suffix.lower() in {'.m4a', '.aac'}:
            import mlx_audio_io
            data, rate = mlx_audio_io.load(str(path), mono=False)
            data = np.asarray(data)
            if data.ndim == 1:
                data = data[:, None]
            elif data.shape[0] <= 2:
                data = data.T
        else:
            data, rate = sf.read(path, dtype='float32', always_2d=True)
    except Exception as exc:
        raise AnalysisError(f'Cannot decode {path.name}: {exc}. Try a PCM WAV export.') from exc
    if data.ndim != 2 or data.shape[1] not in (1, 2) or len(data) == 0 or rate <= 0:
        raise AnalysisError('Audio must contain nonempty mono or stereo samples')
    if not np.isfinite(data).all():
        raise AnalysisError('Audio contains NaN or infinity')
    return data, int(rate)


def inspect_audio(path: Path) -> dict:
    data, rate = load_audio(path)
    return {'fingerprint': fingerprint(path), 'duration': len(data) / rate,
            'sample_rate': rate, 'channels': data.shape[1], 'frames': len(data), 'filename': path.name}


def load_jammlab_stems(directory: Path, audio_path: Path, audio: dict):
    metadata_path = directory / 'metadata.json'
    if not metadata_path.is_file():
        raise AnalysisError('Expected JammLab stems/metadata.json; export/save a four-stem JammLab project first')
    metadata = read_json(metadata_path)
    if metadata.get('modelName') != 'htdemucs.yaml':
        raise AnalysisError('Only JammLab htdemucs.yaml four-stem caches are supported; two/six-stem models are not equivalent')
    declared = {item.get('type') for item in metadata.get('stems', [])}
    if declared != set(STEMS):
        raise AnalysisError('Stem metadata must declare exactly bass, drums, other and vocals')
    source = metadata.get('sourceFingerprint', {})
    if source.get('fileSize') != audio_path.stat().st_size:
        raise AnalysisError('Stem source file size differs from the input; use stems from this audio')
    # Legacy fingerprints are path/size/mtime, not content hashes. A saved-project
    # copy may have a new path/mtime. Never claim these prove sample alignment.
    loaded, records = {}, {}
    layout = None
    for name in STEMS:
        path = directory / f'{name}.wav'
        data, rate = load_audio(path)
        current = (len(data), rate, data.shape[1])
        if rate != 44100 or data.shape[1] != 2:
            raise AnalysisError(f'{name}: expected 44.1 kHz stereo JammLab Demucs stems')
        if layout is not None and current != layout:
            raise AnalysisError('Stems must have identical frame counts, sample rates and channels')
        if abs(len(data) / rate - audio['duration']) > 1 / rate + 1e-9:
            raise AnalysisError(f'{name}: duration does not match decoded original audio within one sample')
        layout = current
        loaded[name] = data.T
        records[name] = {'fingerprint': fingerprint(path), 'frames': len(data), 'sample_rate': rate,
                         'channels': data.shape[1], 'peak_absolute': float(np.max(np.abs(data)))}
    return loaded, 44100, {'mode': 'jammlab_four_stem', 'metadata': metadata, 'files': records,
                          'alignment': 'duration_checked; legacy provenance does not prove sample alignment',
                          'normalization': 'none applied by adapter'}
