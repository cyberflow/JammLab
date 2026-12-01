#!/usr/bin/env bash
set -euo pipefail
if [[ "${SKIP_BUNDLED_STRUCTURE_HELPER:-}" == "1" ]]; then
  echo "warning: skipping bundled structure helper for lightweight tests"
  exit 0
fi
SOURCE_DIR="$SRCROOT/build/JammLabStructureHelper/dist/JammLabStructureHelper"
DEST_DIR="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Resources/JammLabStructureHelper"
PYTHON="$SRCROOT/build/JammLabStructureHelper/venv/bin/python"
if [[ ! -x "$SOURCE_DIR/JammLabStructureHelper" || ! -x "$PYTHON" ]]; then
  echo "error: Run scripts/build_structure_helper.sh before building JammLab." >&2
  exit 1
fi
"$SOURCE_DIR/JammLabStructureHelper" --capabilities >/dev/null
# This is the dedicated generated bundle destination, never a user-selected directory.
rm -rf "$DEST_DIR"
mkdir -p "$(dirname "$DEST_DIR")"
cp -R "$SOURCE_DIR" "$DEST_DIR"
SIGN_IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
while IFS= read -r file; do
  if /usr/bin/file "$file" | /usr/bin/grep -q 'Mach-O'; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$file"
  fi
done < <(find "$DEST_DIR" -type f \( -perm -111 -o -name '*.so' -o -name '*.dylib' \))
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
  --entitlements "$SRCROOT/JammLabStructureHelper/Helper.entitlements" "$DEST_DIR/JammLabStructureHelper"
"$PYTHON" "$SRCROOT/scripts/finalize_structure_bundle.py" "$DEST_DIR"
