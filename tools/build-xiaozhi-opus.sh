#!/usr/bin/env bash
set -euo pipefail

out="${1:?build directory required}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
git clone --depth 1 --branch v1.5.2 https://github.com/xiph/opus.git "$out/source"
[[ "$(git -C "$out/source" rev-parse HEAD)" == ddbe48383984d56acd9e1ab6a090c54ca6b735a6 ]]

build_opus() {
    local sdk="$1" arch="$2" build="$out/$1"
    cmake -S "$out/source" -B "$build" \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES="$arch" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_BUILD_TYPE=Release \
        -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_SHARED_LIBRARY=OFF
    cmake --build "$build" --config Release --parallel 4
    test -f "$build/libopus.a"
}

build_opus iphoneos arm64
build_opus iphonesimulator "$(uname -m)"
{
    printf 'WX_OPUS_INCLUDE=%s\n' "$out/source/include"
    printf 'WX_OPUS_LIBRARY=%s\n' "$out/iphoneos/libopus.a"
    printf 'WX_OPUS_SIMULATOR_LIBRARY=%s\n' "$out/iphonesimulator/libopus.a"
    printf 'WX_OPUS_LICENSE=%s\n' "$out/source/COPYING"
} >> "${GITHUB_ENV:?GitHub Actions environment output is required}"
