import json
from types import SimpleNamespace
from music_structure import benchmark
from music_structure.contracts import read_json, write_json


def test_benchmark_serialization_and_process_failure(tmp_path, monkeypatch):
    manifest = tmp_path / 'dataset.json'
    write_json(manifest, {'schema_version': 1, 'tracks': [{'id': 'one', 'audio': 'missing.wav', 'stems_dir': 'stems'}]})
    calls = []
    def failed(args, **kwargs):
        calls.append(args)
        return SimpleNamespace(returncode=3)
    monkeypatch.setattr(benchmark.subprocess, 'run', failed)
    monkeypatch.setattr(benchmark, 'environment', lambda: {'python': 'test'})
    rows = benchmark.benchmark(manifest, tmp_path / 'out', tmp_path / 'cache')
    assert len(calls) == 2
    assert all(r['status'] == 'failure' for r in rows)
    saved = read_json(tmp_path / 'out' / 'benchmark.json')
    assert saved['schema_version'] == 1 and len(saved['runs']) == 2
    assert 'FAILED' in (tmp_path / 'out' / 'summary.txt').read_text()


def test_pair_reuses_one_backend_and_serializes_success(audio, tmp_path, monkeypatch):
    from conftest import MockBackend
    from music_structure import backend
    instances = []
    class CountingBackend(MockBackend):
        def __init__(self, cache):
            self.calls = 0
            instances.append(self)
        def run(self, *args, **kwargs):
            self.calls += 1
            return super().run(*args, **kwargs)
    monkeypatch.setattr(backend, 'MLXBackend', CountingBackend)
    monkeypatch.setattr(benchmark, 'environment', lambda: {'python': 'test'})
    output = tmp_path / 'pair'
    output.mkdir()
    rows = benchmark.run_pair(audio, output, tmp_path / 'cache')
    assert len(instances) == 1 and instances[0].calls == 2
    assert [r['temperature'] for r in rows] == ['cold', 'warm']
    assert all(r['status'] == 'success' and r['cached_result'] is False for r in rows)
    assert read_json(output / 'pair.json')['runs'] == rows


def test_successful_summary_aggregation(tmp_path, monkeypatch):
    from pathlib import Path
    manifest = tmp_path / 'dataset.json'
    write_json(manifest, {'schema_version': 1, 'tracks': [{'id': 'one', 'audio': 'song.wav'}]})
    def worker(args, **kwargs):
        destination = Path(args[args.index('--output-dir') + 1])
        write_json(destination / 'pair.json', {'runs': [dict(status='success', temperature=t,
                   mode='native', total_processing_seconds=1, real_time_factor=0.1, sections=2)
                   for t in ('cold', 'warm')]})
        return SimpleNamespace(returncode=0)
    monkeypatch.setattr(benchmark.subprocess, 'run', worker)
    monkeypatch.setattr(benchmark, 'environment', lambda: {})
    rows = benchmark.benchmark(manifest, tmp_path / 'out', tmp_path / 'cache')
    assert [r['track_id'] for r in rows] == ['one', 'one']
    assert 'one native warm: 1.000s' in (tmp_path / 'out' / 'summary.txt').read_text()
