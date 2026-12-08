"""Refresh RECORD after relocation/native signing; do not disable mlx-audio-io integrity checks."""
import argparse
import base64
import csv
import hashlib
from pathlib import Path


def finalize(bundle):
    root = Path(bundle) / '_internal'
    records = list(root.glob('mlx_audio_io-*.dist-info/RECORD'))
    if len(records) != 1:
        raise ValueError('Expected exactly one mlx-audio-io RECORD in bundled helper')
    record = records[0]
    with record.open(newline='') as stream:
        rows = list(csv.reader(stream))
    native_count = 0
    for row in rows:
        path = (root / row[0]).resolve()
        if not path.is_relative_to(root.resolve()) or not path.is_file():
            continue
        if path.suffix in ('.so', '.dylib'):
            with path.open('rb') as stream:
                digest = hashlib.file_digest(stream, 'sha256').digest()
            row[1] = 'sha256=' + base64.urlsafe_b64encode(digest).decode().rstrip('=')
            row[2] = str(path.stat().st_size)
            native_count += 1
    if not native_count:
        raise ValueError('No native binary RECORD entries found')
    with record.open('w', newline='') as stream:
        csv.writer(stream).writerows(rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    finalize(parser.parse_args().bundle)
