"""Build inputs from the verified Phase 1 model cache; no developer paths enter the bundle."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import importlib.metadata


def prepare(source, destination):
    from music_structure.backend import validate_weights, MODEL, COMMIT
    validate_weights(source)
    from demucs_mlx.mlx_convert import load_mlx_model
    load_mlx_model('htdemucs', cache_dir=str(source / 'demucs'), auto_convert=False, verbose=False)
    models = destination / 'model-cache'
    if models.exists():
        shutil.rmtree(models)  # Dedicated generated input, never the source cache.
    models.mkdir(parents=True)
    for name in ('structure', 'demucs'):
        shutil.copytree(source / name, models / name, dirs_exist_ok=True)
    notices = destination / 'ThirdPartyNotices'
    if notices.exists():
        shutil.rmtree(notices)
    notices.mkdir()
    inventory = []
    for distribution in importlib.metadata.distributions():
        name = distribution.metadata['Name']
        inventory.append(dict(name=name, version=distribution.version))
        for item in distribution.files or []:
            if any(word in str(item).lower() for word in ('license', 'licence', 'notice', 'copying')):
                file = Path(distribution.locate_file(item))
                if file.is_file() and file.suffix not in ('.py', '.pyc', '.so'):
                    target = notices / name / str(item).replace('../', '')
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(file, target)
    (notices / 'installed-packages.json').write_text(json.dumps(sorted(inventory, key=lambda v: v['name']), indent=2) + '\n')
    shutil.copyfile(Path(__file__).resolve().parent.parent / 'JammLabStructureHelper/NOTICE.txt', notices / 'NOTICE.txt')
    hashes = {}
    for file in sorted(models.rglob('*')):
        if file.is_file():
            with file.open('rb') as stream:
                hashes[str(file.relative_to(models))] = hashlib.file_digest(stream, 'sha256').hexdigest()
    manifest = dict(protocolVersion=2, helperVersion='2', model=MODEL, providerCommit=COMMIT, modelFiles=hashes)
    (destination / 'helper-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    prepare(args.source, args.destination)
