#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/JammLabStructureHelper"
MODEL_CACHE="${STRUCTURE_MODEL_CACHE:-$ROOT_DIR/build/music-structure/cache}"
mkdir -p "$BUILD_DIR/reports"
export UV_PROJECT_ENVIRONMENT="$BUILD_DIR/venv"
export PYINSTALLER_CONFIG_DIR="$BUILD_DIR/pyinstaller-config"
uv sync --project "$ROOT_DIR/research/music_structure" --locked --extra inference --no-dev --group bundle
PYTHON="$BUILD_DIR/venv/bin/python"
if [[ ! -f "$MODEL_CACHE/demucs/htdemucs.safetensors" || ! -f "$MODEL_CACHE/structure/harmonix-fold0_mlx.npz" ]]; then
  uv sync --project "$ROOT_DIR/research/music_structure" --locked --extra inference --extra prepare --no-dev --group bundle
  "$PYTHON" -m music_structure prepare --cache-dir "$MODEL_CACHE"
  uv sync --project "$ROOT_DIR/research/music_structure" --locked --extra inference --no-dev --group bundle
fi
"$PYTHON" "$ROOT_DIR/scripts/prepare_structure_bundle.py" "$MODEL_CACHE" "$BUILD_DIR"
uv pip freeze --python "$PYTHON" > "$BUILD_DIR/reports/installed-packages.txt"
"$PYTHON" -m PyInstaller --noconfirm --clean --distpath "$BUILD_DIR/dist" --workpath "$BUILD_DIR/work" \
  "$ROOT_DIR/JammLabStructureHelper/JammLabStructureHelper.spec"
"$PYTHON" "$ROOT_DIR/scripts/finalize_structure_bundle.py" "$BUILD_DIR/dist/JammLabStructureHelper"
"$BUILD_DIR/dist/JammLabStructureHelper/JammLabStructureHelper" --self-test
