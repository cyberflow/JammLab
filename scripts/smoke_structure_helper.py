"""Run a packaged helper with network denied and no developer Python environment."""
import argparse
import array
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import uuid
import wave


def smoke(executable, report_dir, audio=None):
    report_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='jammlab-structure-smoke-') as temporary:
        job = Path(temporary) / str(uuid.uuid4())
        job.mkdir()
        target = job / ('audio' + (audio.suffix if audio else '.wav'))
        if audio:
            shutil.copyfile(audio, target)
        else:
            samples = array.array('h', (int(4000 * math.sin(2 * math.pi * 220 * i / 44100)) for i in range(44100 * 20)))
            with wave.open(str(target), 'wb') as stream:
                stream.setparams((1, 2, 44100, 0, 'NONE', 'not compressed'))
                stream.writeframes(samples.tobytes())
        request = dict(protocolVersion=2, jobID=job.name, audioRelativePath=target.name)
        (job / 'request.json').write_text(json.dumps(request))
        env = dict(PATH='/usr/bin:/bin', HOME=str(job), TMPDIR=str(job), PYTHONNOUSERSITE='1')
        started = time.monotonic()
        command = ['/usr/bin/sandbox-exec', '-p', '(version 1)(allow default)(deny network*)', str(executable.resolve()), '--job', str(job)]
        result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=600)
        (report_dir / 'worker.log').write_text(result.stdout + result.stderr)
        if result.returncode:
            raise RuntimeError(f'Worker failed ({result.returncode}); see {report_dir / "worker.log"}')
        status = json.loads((job / 'status.json').read_text())
        completion = json.loads((job / 'result.json').read_text())
        normalized = json.loads((job / 'output/result.json').read_text())
        assert status['phase'] == 'completed' and completion['jobID'] == job.name
        assert normalized['schema_version'] == 1 and normalized['sections']
        assert normalized['structural_grouping']['schema_version'] == 1
        assert len(normalized['structural_grouping']['assignments']) == len(normalized['sections'])
        assert (job / 'output/embeddings.npy').stat().st_size > 0
        duration = normalized['audio']['duration']
        previous = 0
        for section in normalized['sections']:
            assert previous <= section['start'] < section['end'] <= duration
            previous = section['end']
        for name in ('result.json', 'raw_result.json', 'artifacts.json', 'metrics.json'):
            shutil.copyfile(job / 'output' / name, report_dir / name)
        report = dict(status='passed', network='denied', seconds=time.monotonic() - started,
                      duration=duration, sections=len(normalized['sections']), grouping=normalized['structural_grouping']['assignments'])
        (report_dir / 'smoke.json').write_text(json.dumps(report, indent=2))
        print(json.dumps(report))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('executable', type=Path)
    parser.add_argument('--report-dir', required=True, type=Path)
    parser.add_argument('--input', type=Path)
    args = parser.parse_args()
    smoke(args.executable, args.report_dir, args.input)
