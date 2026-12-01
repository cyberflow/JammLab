from pathlib import Path
from PyInstaller.utils.hooks import collect_all, copy_metadata

root = Path(SPECPATH).parent
model_cache = root / 'build' / 'JammLabStructureHelper' / 'model-cache'
datas = [(str(model_cache), 'models'), (str(root / 'build/JammLabStructureHelper/helper-manifest.json'), '.')]
datas += [(str(root / 'build/JammLabStructureHelper/ThirdPartyNotices'), 'ThirdPartyNotices')]
binaries, hiddenimports = [], []
for package in ('music_structure', 'allin1_mlx', 'demucs_mlx', 'mlx', 'mlx_audio_io', 'mlx_spectro',
                'natten_mlx', 'librosa', 'numba', 'soundfile'):
    d, b, h = collect_all(package)
    datas += d
    binaries += b
    hiddenimports += h
for distribution in ('all-in-one-mlx', 'demucs-mlx', 'mlx', 'mlx-audio-io', 'natten-mlx', 'mlx-spectro'):
    datas += copy_metadata(distribution)
a = Analysis([str(Path(SPECPATH) / 'runner.py')], pathex=[], datas=datas, binaries=binaries,
             hiddenimports=hiddenimports, excludes=['torch', 'torchaudio', 'tensorflow', 'pytest', 'music_structure.evaluation', 'music_structure.benchmark'],
             noarchive=False, optimize=0)
pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name='JammLabStructureHelper',
          debug=False, strip=False, upx=False, console=True, target_arch='arm64')
coll = COLLECT(exe, a.binaries, a.datas, strip=False, upx=False, name='JammLabStructureHelper')
