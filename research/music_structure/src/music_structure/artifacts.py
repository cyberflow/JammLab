"""Array exports with explicit axes, timestamps and interpretation."""
from pathlib import Path

import numpy as np

from .audio import STEMS
from .contracts import AnalysisError, write_json

HEAD_LABELS = ['start', 'end', 'intro', 'outro', 'break', 'bridge', 'inst', 'solo', 'verse', 'chorus']


def export_artifacts(directory: Path, embeddings, activations, *, want_embeddings: bool,
                     want_activations: bool, duration: float, provenance: dict) -> dict:
    metadata = {'schema_version': 1, 'frame_rate_hz': 100, 'frame_origin_seconds': 0,
                'frame_to_seconds': 'frame_index / 100', 'audio_duration_seconds': duration,
                'frame_support': 'centered 2048-sample window at 44100 Hz; zero-padded edges',
                'section_selection': 'select frames with start <= frame_index / 100 < end',
                'stems': list(STEMS), 'provenance': provenance, 'embeddings': None, 'activations': None}
    expected_frames = int(np.ceil(duration * 100 - 1e-8))

    def describe(value, axes, time_axis):
        value = np.asarray(value)
        if value.ndim != len(axes) or value.dtype.kind != 'f' or not np.isfinite(value).all():
            raise AnalysisError('Backend artifact has invalid dimensions, dtype or non-finite values')
        if value.shape[time_axis] != expected_frames:
            raise AnalysisError(f'Artifact frame count {value.shape} does not match duration ({expected_frames})')
        return {'shape': list(value.shape), 'dtype': str(value.dtype), 'axes': axes, 'time_axis': time_axis}

    if want_embeddings:
        if embeddings is None:
            raise AnalysisError('Backend does not provide requested embeddings')
        description = describe(embeddings, ['stem', 'frame', 'feature'], 1)
        if embeddings.shape[0] != 4 or embeddings.shape[2] != 24:
            raise AnalysisError('Unexpected single-fold embedding shape; expected (4, frames, 24)')
        metadata['embeddings'] = dict(description, path='embeddings.npy', representation='final normalized hidden state; contextual across stems')
        np.save(directory / 'embeddings.npy', embeddings, allow_pickle=False)
    if want_activations:
        if activations is None or set(activations) != {'beat', 'downbeat', 'segment', 'label'}:
            raise AnalysisError('Backend does not provide all requested activation heads')
        heads = {}
        for name, value in activations.items():
            axes = ['label', 'frame'] if name == 'label' else ['frame']
            heads[name] = describe(value, axes, len(axes) - 1)
            if name == 'label' and value.shape[0] != len(HEAD_LABELS):
                raise AnalysisError('Unexpected functional activation label axis')
            heads[name]['representation'] = 'softmax output' if name == 'label' else 'sigmoid output'
        metadata['activations'] = {'path': 'activations.npz', 'heads': heads, 'label_order': HEAD_LABELS,
                                   'calibration': 'not established; not section confidence'}
        np.savez_compressed(directory / 'activations.npz', **activations)
    write_json(directory / 'artifacts.json', metadata)
    return metadata
