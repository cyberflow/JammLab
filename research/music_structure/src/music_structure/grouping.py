"""Deterministic, uncalibrated section similarity baseline; no function labels used."""
import time
from pathlib import Path

import numpy as np

from .contracts import AnalysisError, read_json, validate_result, validate_sections, write_json

ALGORITHM = 'temporal-cosine-complete-link-v1'
THRESHOLD = 0.90
BINS = 4
MIN_SECONDS = 2.0
MAX_RATIO = 2.0
MAX_SECTIONS = 512


def cluster(similarity, durations, eligible):
    """Complete-link avoids joining an A~B~C chain when A and C are dissimilar."""
    clusters = [[i] for i in eligible]
    scores = similarity[np.ix_(eligible, eligible)].copy()
    lengths = np.asarray(durations)[eligible]
    if len(eligible):
        ratio = np.maximum(lengths[:, None], lengths[None, :]) / np.minimum(lengths[:, None], lengths[None, :])
        scores[ratio > MAX_RATIO] = -np.inf
        scores[np.tril_indices(len(eligible))] = -np.inf
    while scores.size:
        a, b = np.unravel_index(np.argmax(scores), scores.shape)
        if scores[a, b] < THRESHOLD:
            break
        clusters[a] = sorted(clusters[a] + clusters[b])
        # Full symmetric scores for complete-link min update, then restore upper triangle.
        full = np.maximum(scores, scores.T)
        merged = np.minimum(full[a], full[b])
        full[a, :] = merged
        full[:, a] = merged
        scores = np.delete(np.delete(full, b, axis=0), b, axis=1)
        scores[np.tril_indices(len(scores))] = -np.inf
        del clusters[b]
    assignments = [None] * len(durations)
    for group, members in enumerate(sorted(clusters, key=lambda members: members[0])):
        for i in members:
            assignments[i] = group
    return assignments


def group_sections(embeddings, metadata, sections, duration):
    validate_sections(sections, duration)
    if len(sections) > MAX_SECTIONS:
        raise AnalysisError('Grouping supports at most 512 sections per track')
    expected_frames = int(np.ceil(duration * 100 - 1e-8))
    description = metadata.get('embeddings') or {}
    if (metadata.get('schema_version') != 1 or metadata.get('frame_rate_hz') != 100
            or metadata.get('frame_origin_seconds') != 0
            or metadata.get('audio_duration_seconds') != duration
            or metadata.get('stems') != ['bass', 'drums', 'other', 'vocals']
            or description.get('axes') != ['stem', 'frame', 'feature']
            or description.get('time_axis') != 1
            or description.get('shape') != [4, expected_frames, 24]
            or embeddings.shape != (4, expected_frames, 24)
            or embeddings.dtype.kind != 'f' or str(embeddings.dtype) != description.get('dtype')
            or not np.isfinite(embeddings).all()):
        raise AnalysisError('Incompatible grouping embeddings or temporal metadata; rerun analysis')
    vectors = np.zeros((len(sections), 4 * BINS * 24), dtype=np.float64)
    durations = [s['end'] - s['start'] for s in sections]
    eligible, reasons = [], []
    for i, section in enumerate(sections):
        if durations[i] < MIN_SECONDS:
            reasons.append('short_section')
            continue
        edges = np.ceil(np.linspace(section['start'], section['end'], BINS + 1) * 100).astype(int)
        pieces = [embeddings[:, a:b, :].mean(axis=1, dtype=np.float64) for a, b in zip(edges[:-1], edges[1:])]
        vector = np.stack(pieces, axis=1).reshape(-1)
        norm = np.linalg.norm(vector)
        if not np.isfinite(norm) or norm <= 1e-8:
            reasons.append('degenerate_embedding')
            continue
        vectors[i] = vector / norm
        eligible.append(i)
        reasons.append(None)
    assignments = cluster(vectors @ vectors.T, durations, eligible)
    return dict(schema_version=1, algorithm=ALGORITHM, threshold=THRESHOLD, temporal_bins=BINS,
                minimum_section_seconds=MIN_SECONDS, maximum_duration_ratio=MAX_RATIO,
                assignments=assignments, unassigned_reasons=reasons)


def enrich_analysis(directory: Path):
    """Only a fresh, job-owned bundle. Never mutate a published project artifact."""
    started = time.perf_counter()
    result = read_json(directory / 'result.json')
    validate_result(result)
    metadata = read_json(directory / 'artifacts.json')
    # Fixed paths, no pickle, and no caller-provided arbitrary array location.
    if result['artifacts']['embeddings'] != 'embeddings.npy' or (metadata.get('embeddings') or {}).get('path') != 'embeddings.npy':
        raise AnalysisError('Grouping requires exported embeddings.npy')
    embeddings = np.load(directory / 'embeddings.npy', allow_pickle=False, mmap_mode='r')
    result['structural_grouping'] = group_sections(embeddings, metadata, result['sections'], result['audio']['duration'])
    seconds = time.perf_counter() - started
    metrics = read_json(directory / 'metrics.json')
    metrics['grouping_seconds'] = seconds
    metrics['total_processing_seconds'] += seconds
    metrics['real_time_factor'] = metrics['total_processing_seconds'] / result['audio']['duration']
    result['analysis']['processing_time_seconds'] += seconds
    validate_result(result)
    write_json(directory / 'result.json', result)
    write_json(directory / 'metrics.json', metrics)
