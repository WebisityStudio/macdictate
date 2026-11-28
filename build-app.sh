#!/bin/bash
# Fully local build: no package dependencies, downloads, or remote signing services.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd -P)"
MODEL_DIR="${MACDICTATE_MODELS:-$ROOT/.model-cache/parakeet-tdt-0.6b-v2}"
DIST_DIR="${MACDICTATE_DIST_DIR:-$ROOT/dist}"
INSTALL=false
for option in "$@"; do
  case "$option" in --install) INSTALL=true;; *) echo "Usage: $0 [--install]" >&2; exit 2;; esac
done
# If MACDICTATE_DIST_DIR points to a mounted volume under /Volumes/, verify the volume exists and is writable.
TARGET_DIST="$DIST_DIR"
if [[ -L "$DIST_DIR" ]]; then TARGET_DIST="$(readlink "$DIST_DIR")"; fi
if [[ "$TARGET_DIST" == /Volumes/*/* ]]; then
  VOL="/Volumes/$(printf '%s' "${TARGET_DIST#/Volumes/}" | cut -d/ -f1)"
  [[ -d "$VOL" && -w "$VOL" ]] || { echo "Volume $VOL must be mounted and writable." >&2; exit 1; }
fi
./prepare-runtime.sh
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
"$BIN_DIR/MacDictate" --verify-model --models "$MODEL_DIR"
mkdir -p "$DIST_DIR"
STAGE="$(mktemp -d "$DIST_DIR/.MacDictate-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/MacDictate.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources/models"
cp "$BIN_DIR/MacDictate" "$APP/Contents/MacOS/MacDictate"
cp .runtime/libonnxruntime.dylib "$APP/Contents/Frameworks/libonnxruntime.dylib"
install_name_tool -id @rpath/libonnxruntime.dylib "$APP/Contents/Frameworks/libonnxruntime.dylib"
install_name_tool -change @rpath/libonnxruntime.dylib @executable_path/../Frameworks/libonnxruntime.dylib "$APP/Contents/MacOS/MacDictate"
install_name_tool -delete_rpath "$ROOT/.runtime" "$APP/Contents/MacOS/MacDictate"
for file in nemo128.onnx encoder-model.int8.onnx decoder_joint-model.int8.onnx vocab.txt; do
  cp "$MODEL_DIR/$file" "$APP/Contents/Resources/models/$file"
done
cp Resources/LICENSE.txt Resources/THIRD-PARTY-NOTICES.txt "$APP/Contents/Resources/"
COMMIT="$(git rev-parse HEAD)"
if [[ -n "$(git status --porcelain -- Sources Package.swift Resources model.json build-app.sh prepare-runtime.sh)" ]]; then COMMIT="$COMMIT (working tree)"; fi
BUILD_DATE="$(date -u '+%Y-%m-%d %H:%M UTC')"
export MACDICTATE_BUNDLE_PATH="$APP" MACDICTATE_BUILD_COMMIT="$COMMIT" MACDICTATE_BUILD_DATE="$BUILD_DATE"
python3 - <<'PY'
import os, plistlib
from pathlib import Path
info = {
 'CFBundleName':'MacDictate', 'CFBundleDisplayName':'MacDictate',
 'CFBundleIdentifier':'com.macdictate.MacDictate', 'CFBundleExecutable':'MacDictate',
 'CFBundlePackageType':'APPL', 'CFBundleShortVersionString':'0.3.1', 'CFBundleVersion':'0.3.1',
 'LSMinimumSystemVersion':'14.0', 'LSUIElement':True, 'NSHighResolutionCapable':True,
 'NSMicrophoneUsageDescription':'MacDictate listens only while you hold its shortcut or test your microphone. Speech is processed offline on this Mac; audio is never saved.',
 'NSPrincipalClass':'NSApplication', 'MacDictateCommit':os.environ['MACDICTATE_BUILD_COMMIT'],
 'MacDictateBuildDate':os.environ['MACDICTATE_BUILD_DATE'],
}
with (Path(os.environ['MACDICTATE_BUNDLE_PATH'])/'Contents/Info.plist').open('wb') as file: plistlib.dump(info, file)
PY
codesign --force --sign - "$APP/Contents/Frameworks/libonnxruntime.dylib"
codesign --force --sign - "$APP/Contents/MacOS/MacDictate"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
"$APP/Contents/MacOS/MacDictate" --verify-model
# Only system libraries/frameworks and the bundled inference library may be linked.
otool -L "$APP/Contents/MacOS/MacDictate"
if otool -L "$APP/Contents/MacOS/MacDictate" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/System/Library/|/usr/lib/|@rpath/libswift|@executable_path/../Frameworks/libonnxruntime.dylib)' ; then
  echo 'Unexpected non-system dependency.' >&2; exit 1
fi
if [[ -e "$DIST_DIR/MacDictate.app" ]]; then rm -rf "$DIST_DIR/MacDictate.app"; fi
mv "$APP" "$DIST_DIR/MacDictate.app"
echo "Built: $DIST_DIR/MacDictate.app"
if $INSTALL; then
  INSTALL_DIR="${MACDICTATE_INSTALL_DIR:-$HOME/Applications}"
  [[ ! -e "$INSTALL_DIR/MacDictate.app" ]] || { echo "Already exists: $INSTALL_DIR/MacDictate.app — move the old app aside before installing." >&2; exit 1; }
  mkdir -p "$INSTALL_DIR"
  ditto "$DIST_DIR/MacDictate.app" "$INSTALL_DIR/MacDictate.app"
  codesign --verify --deep --strict "$INSTALL_DIR/MacDictate.app"
  echo "Installed: $INSTALL_DIR/MacDictate.app"
fi
