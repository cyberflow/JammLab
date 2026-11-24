"""Sequential fresh-process cold/warm pairs; no result cache or downloads in timing."""
from importlib import metadata
from pathlib import Path
import platform
import subprocess
import sys
import time

from .contracts import AnalysisError, read_json, write_json


def environment():
    def command(args):
        try:
            return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL).strip()
        except (OSError, subprocess.CalledProcessError):
            return None
    packages = {d.metadata['Name']: d.version for d in metadata.distributions() if d.metadata.get('Name')}
    return {'platform': platform.platform(), 'machine': platform.machine(), 'python': platform.python_version(),
            'mac_model': command(['sysctl', '-n', 'hw.model']), 'chip': command(['sysctl', '-n', 'machdep.cpu.brand_string']),
            'installed_memory_bytes': command(['sysctl', '-n', 'hw.memsize']),
            'macos': platform.mac_ver()[0], 'packages': dict(sorted(packages.items()))}


def run_pair(input_path, output_dir, cache_dir, stems_dir=None, artifacts=False):
    from .backend import MLXBackend
    from .pipeline import analyze
    backend = MLXBackend(cache_dir)
    rows = []
    for temperature in ('cold', 'warm'):
        started = time.perf_counter()
        destination = output_dir / temperature
        try:
            analyze(input_path, destination, backend, stems_dir=stems_dir,
                    embeddings=artifacts, activations=artifacts)
            row = read_json(destination / 'metrics.json')
            row['result'] = str(destination / 'result.json')
        except Exception as exc:
            row = {'status': 'failure', 'error': str(exc), 'error_type': type(exc).__name__,
                   'total_processing_seconds': time.perf_counter() - started}
        row.update(temperature=temperature, mode='existing_stems' if stems_dir else 'native', input=str(input_path))
        rows.append(row)
    write_json(output_dir / 'pair.json', {'schema_version': 1, 'runs': rows, 'environment': environment()})
    return rows


def benchmark(manifest_path: Path, output_dir: Path, cache_dir: Path, *, artifacts=False):
    manifest = read_json(manifest_path)
    if manifest.get('schema_version') != 1 or not isinstance(manifest.get('tracks'), list) or not manifest['tracks']:
        raise AnalysisError('Dataset must have schema_version=1 and a nonempty tracks list')
    if output_dir.exists():
        raise AnalysisError('Benchmark output exists; select a new directory')
    output_dir.mkdir(parents=True)
    rows = []
    for index, track in enumerate(manifest['tracks']):
        if not isinstance(track.get('audio'), str):
            raise AnalysisError('Every dataset track requires an audio path')
        audio = (manifest_path.parent / track['audio']).resolve()
        modes = [('native', None)]
        if track.get('stems_dir'):
            modes.append(('existing_stems', (manifest_path.parent / track['stems_dir']).resolve()))
        for mode, stems in modes:
            destination = (output_dir / f'{index:03d}-{mode}').resolve()
            destination.mkdir()
            args = [sys.executable, '-m', 'music_structure', '_benchmark-pair', '--input', str(audio),
                    '--output-dir', str(destination), '--cache-dir', str(cache_dir.resolve())]
            if stems:
                args += ['--stems-dir', str(stems)]
            if artifacts:
                args += ['--artifacts']
            started = time.perf_counter()
            with (destination / 'worker.log').open('w') as log:
                process = subprocess.run(args, stdout=log, stderr=subprocess.STDOUT)
            pair_path = destination / 'pair.json'
            if pair_path.exists() and process.returncode == 0:
                pair = read_json(pair_path)
                for row in pair['runs']:
                    row['track_id'] = track.get('id', str(index))
                    row['genre'] = track.get('genre')
                rows.extend(pair['runs'])
            else:
                rows.append({'status': 'failure', 'mode': mode, 'track_id': track.get('id', str(index)),
                             'error': f'Worker exited {process.returncode}; see {destination.name}/worker.log'})
            write_json(output_dir / 'benchmark.json', {'schema_version': 1, 'environment': environment(), 'runs': rows,
                       'semantics': 'cold=fresh worker, prefetched weights; warm=same worker/model; no cached results',
                       'last_worker_wall_seconds': time.perf_counter() - started})
    lines = ['Music structure benchmark', 'Cold: fresh process with prefetched weights. Warm: same process/model.',
             'RSS is process-lifetime high-water mark; MLX peak is reset per analysis. Downloads excluded.', '']
    for row in rows:
        if row['status'] == 'success':
            lines.append(f"{row['track_id']} {row['mode']} {row['temperature']}: {row['total_processing_seconds']:.3f}s, RTF {row['real_time_factor']:.4f}, {row['sections']} sections")
        else:
            lines.append(f"{row.get('track_id')} {row.get('mode')}: FAILED {row['error']}")
    (output_dir / 'summary.txt').write_text('\n'.join(lines) + '\n')
    return rows
