"""Backend-independent schema and temporal invariants (seconds, original timeline)."""
from __future__ import annotations

import hashlib
import json
import math
from importlib.resources import files
from pathlib import Path

import jsonschema

LABELS = ('intro', 'outro', 'break', 'bridge', 'instrumental', 'solo', 'verse', 'chorus', 'unknown')


class AnalysisError(ValueError):
    """Actionable input, capability, or contract error."""


def normalize_label(label: str) -> str:
    value = label.strip().lower()
    value = {'inst': 'instrumental', 'start': 'unknown', 'end': 'unknown'}.get(value, value)
    return value if value in LABELS else 'unknown'


def read_json(path: Path) -> dict:
    def reject(value):
        raise AnalysisError(f'Non-finite JSON number: {value}')
    return json.loads(path.read_text(), parse_constant=reject)


def write_json(path: Path, value) -> None:
    path.write_text(json.dumps(value, indent=2, allow_nan=False) + '\n')


def fingerprint(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return 'sha256:' + digest.hexdigest()


def finite(value, name: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (float, int)) or not math.isfinite(value):
        raise AnalysisError(f'{name} must be a finite number')
    return float(value)


def validate_sections(sections: list, duration: float) -> None:
    if finite(duration, 'duration') <= 0:
        raise AnalysisError('Audio duration must be positive')
    previous = 0.0
    for section in sections:
        start, end = (finite(section[k], k) for k in ('start', 'end'))
        if not 0 <= start < end <= duration or start < previous:
            raise AnalysisError(f'Invalid, unsorted or overlapping section: {start}–{end}; duration={duration}')
        previous = end


def validate_schema(value: dict, name: str) -> None:
    schema = json.loads(files('music_structure').joinpath('schemas', name + '.json').read_text())
    try:
        jsonschema.Draft202012Validator(schema).validate(value)
        json.dumps(value, allow_nan=False)
    except (jsonschema.ValidationError, ValueError) as exc:
        raise AnalysisError(f'{name} contract: {exc}') from exc


def validate_result(result: dict) -> None:
    validate_schema(result, 'result')
    grouping = result.get('structural_grouping')
    if grouping is not None:
        assignments, reasons = grouping['assignments'], grouping['unassigned_reasons']
        if len(assignments) != len(result['sections']) or len(reasons) != len(assignments):
            raise AnalysisError('Grouping must cover every source section')
        seen = set()
        for group, reason, section in zip(assignments, reasons, result['sections']):
            if (group is None) != (reason is not None):
                raise AnalysisError('Unassigned grouping requires an explicit reason')
            if group is not None:
                if section['end'] - section['start'] < grouping['minimum_section_seconds']:
                    raise AnalysisError('Short section cannot have a structural group')
                if group not in seen and group != len(seen):
                    raise AnalysisError('Groups must be numbered by first occurrence')
                seen.add(group)
    duration = result['audio']['duration']
    validate_sections(result['sections'], duration)
    for key in ('beats', 'downbeats'):
        events = result['rhythm'][key]
        if events is None:
            continue
        previous = -1.0
        for event in events:
            event = finite(event, key)
            if not 0 <= event <= duration or event <= previous:
                raise AnalysisError(f'{key} must be increasing and within the audio duration')
            previous = event
    bpm = result['rhythm']['bpm']
    if bpm is not None and finite(bpm, 'bpm') <= 0:
        raise AnalysisError('BPM must be positive or null')


def normalize_sections(raw: list, duration: float) -> tuple[list, list]:
    """Only correct upstream ceil(frame_count)/100 endpoint overshoot; never repair overlaps."""
    sections, corrections = [], []
    for index, item in enumerate(raw):
        start, end = finite(item['start'], 'start'), finite(item['end'], 'end')
        if index == len(raw) - 1 and duration < end <= duration + 0.010001:
            corrections.append({'field': f'sections[{index}].end', 'from': end, 'to': duration,
                                'reason': '100 Hz frame rounding'})
            end = duration
        label = item['label']
        if not isinstance(label, str):
            raise AnalysisError('Model labels must be strings')
        sections.append({'start': start, 'end': end, 'label': normalize_label(label),
                         'raw_label': label, 'confidence': None})
    if not sections:
        raise AnalysisError('Backend returned no sections')
    validate_sections(sections, duration)
    return sections, corrections
