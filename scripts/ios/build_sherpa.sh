#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
frameworks="$root/ios/Frameworks"
package="$root/ios/Packages/VoiceKit/Artifacts"

prepare_package() {
  mkdir -p "$package"
  for name in sherpa-onnx onnxruntime; do
    test -f "$frameworks/$name.xcframework/Info.plist"
    ditto "$frameworks/$name.xcframework" "$package/$name.xcframework"
  done
}

if [[ ${1:-} == --prepare-package ]]; then
  prepare_package
  exit
fi

version=v2.0.4
commit=4d40f91e0ddedf4bc7937aee5a2ca5862785a745
source_sha=471fe179fc14b19e7b37361c0b6db219fc3e9b739bb07d90b04c4ef7d52f0587
ort_version=1.32.0
ort_sha=2fd99488c8033955795fd5b8785cd7308486fdbff7ec304685e8fe2b83137172
jobs="$(sysctl -n hw.logicalcpu)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

download() {
  local url="$1" file="$2" sha="$3"
  curl --fail --location --silent --show-error "$url" --output "$file"
  printf '%s  %s\n' "$sha" "$file" | shasum -a 256 -c -
}

download "https://codeload.github.com/k2-fsa/sherpa-onnx/tar.gz/$commit" "$work/source.tar.gz" "$source_sha"
mkdir -p "$work/source"
tar -xzf "$work/source.tar.gz" --strip-components=1 -C "$work/source"
grep -F "set(SHERPA_ONNX_VERSION \"${version#v}\")" "$work/source/CMakeLists.txt"

download "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v$ort_version/onnxruntime-ios-static-xcframework-$ort_version.xcframework.zip" \
  "$work/ort.zip" "$ort_sha"
ditto -x -k "$work/ort.zip" "$work"
ort="$work/onnxruntime.xcframework"

# Archive list from v2.0.4 build-ios-no-tts.sh. Diarization's hclust target
# is header-only and supplies no archive.
archives=(
  libkaldi-native-fbank-core.a libkissfft-float.a libsherpa-onnx-c-api.a
  libsherpa-onnx-core.a libsherpa-onnx-fstfar.a libsherpa-onnx-fst.a
  libsherpa-onnx-fstlookahead.a libsherpa-onnx-fstngram.a
  libsherpa-onnx-kaldifst-core.a libkaldi-decoder-core.a
  libkaldi-hmm-gmm-core.a libkaldi-native-io-core.a
  libssentencepiece_core.a libutf8proc.a
)

build_slice() {
  local platform="$1" ort_slice="$2" sdk="$3"
  local build="$work/$platform" archive
  local framework="$build/SherpaOnnxC.framework"
  export SHERPA_ONNXRUNTIME_LIB_DIR="$ort/$ort_slice"
  export SHERPA_ONNXRUNTIME_INCLUDE_DIR="$SHERPA_ONNXRUNTIME_LIB_DIR/onnxruntime.framework/Headers"
  test -f "$SHERPA_ONNXRUNTIME_INCLUDE_DIR/onnxruntime_cxx_api.h"

  cmake -S "$work/source" -B "$build" \
    -DCMAKE_TOOLCHAIN_FILE="$work/source/toolchains/ios.toolchain.cmake" \
    -DPLATFORM="$platform" -DDEPLOYMENT_TARGET=15.0 -DENABLE_BITCODE=0 \
    -DENABLE_ARC=1 -DENABLE_VISIBILITY=0 -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DSHERPA_ONNX_ENABLE_BINARY=OFF \
    -DSHERPA_ONNX_USE_PRE_INSTALLED_ONNXRUNTIME_IF_AVAILABLE=ON \
    -DSHERPA_ONNX_ENABLE_GPU=OFF \
    -DSHERPA_ONNX_ENABLE_PYTHON=OFF -DSHERPA_ONNX_ENABLE_TESTS=OFF \
    -DSHERPA_ONNX_ENABLE_CHECK=OFF -DSHERPA_ONNX_ENABLE_PORTAUDIO=OFF \
    -DSHERPA_ONNX_ENABLE_JNI=OFF -DSHERPA_ONNX_ENABLE_C_API=ON \
    -DSHERPA_ONNX_ENABLE_WEBSOCKET=OFF -DSHERPA_ONNX_BUILD_C_API_EXAMPLES=OFF \
    -DSHERPA_ONNX_ENABLE_TTS=OFF -DSHERPA_ONNX_ENABLE_SPEAKER_DIARIZATION=OFF
  cmake --build "$build" --parallel "$jobs"

  mkdir -p "$framework/Headers" "$framework/Modules"
  cp "$work/source/sherpa-onnx/c-api/c-api.h" "$framework/Headers/"
  cat > "$framework/Modules/module.modulemap" <<'EOF'
framework module SherpaOnnxC {
  header "c-api.h"
  export *
}
EOF
  local inputs=()
  for archive in "${archives[@]}"; do
    inputs+=("$build/lib/$archive")
  done
  xcrun libtool -static -o "$framework/SherpaOnnxC" "${inputs[@]}"
  xcrun lipo "$framework/SherpaOnnxC" -verify_arch arm64
  python3 - "$framework" "$sdk" "${version#v}" <<'PY'
from pathlib import Path
import plistlib
import sys

framework, sdk, version = sys.argv[1:]
info = {
    "CFBundleIdentifier": "com.k2-fsa.sherpa-onnx",
    "CFBundleName": "SherpaOnnxC",
    "CFBundleExecutable": "SherpaOnnxC",
    "CFBundlePackageType": "FMWK",
    "CFBundleVersion": version,
    "CFBundleShortVersionString": version,
    "CFBundleSupportedPlatforms": [sdk],
    "MinimumOSVersion": "15.0",
}
(Path(framework) / "Info.plist").write_bytes(plistlib.dumps(info))
PY
}

build_slice OS64 ios-arm64 iPhoneOS
build_slice SIMULATORARM64 ios-arm64_x86_64-simulator iPhoneSimulator
xcodebuild -create-xcframework \
  -framework "$work/OS64/SherpaOnnxC.framework" \
  -framework "$work/SIMULATORARM64/SherpaOnnxC.framework" \
  -output "$work/sherpa-onnx.xcframework"

mkdir -p "$frameworks"
ditto "$work/sherpa-onnx.xcframework" "$frameworks/sherpa-onnx.xcframework"
ditto "$ort" "$frameworks/onnxruntime.xcframework"
prepare_package
