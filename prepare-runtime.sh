#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ORT_LIB="${ORT_LIB:-$HOME/.nuget/packages/microsoft.ml.onnxruntime/1.32.0/runtimes/osx-arm64/native/libonnxruntime.dylib}"
ORT_INCLUDE_DIR="${ORT_INCLUDE_DIR:-$HOME/.nuget/packages/microsoft.ml.onnxruntime/1.32.0/build/native/include}"
[[ -f "$ORT_LIB" && -f "$ORT_INCLUDE_DIR/onnxruntime_c_api.h" ]] || { echo 'ONNX Runtime 1.32.0 library/headers missing; set ORT_LIB and ORT_INCLUDE_DIR to local files.' >&2; exit 1; }
[[ "$(uname -m)" == arm64 ]] || { echo 'Apple Silicon arm64 is required.' >&2; exit 1; }
mkdir -p .runtime
cp "$ORT_LIB" .runtime/libonnxruntime.dylib
chmod u+w .runtime/libonnxruntime.dylib
install_name_tool -id @rpath/libonnxruntime.dylib .runtime/libonnxruntime.dylib
codesign --force -s - .runtime/libonnxruntime.dylib
