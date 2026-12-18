#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/dist"
OUT_DYLIB="${OUT_DIR}/BiliPurePlus.dylib"
MIN_IOS="${MIN_IOS:-15.0}"

mkdir -p "${OUT_DIR}"

if ! command -v xcrun >/dev/null 2>&1; then
    echo "Error: xcrun not found. Please run this script on macOS with Xcode Command Line Tools installed," >&2
    echo "or push this repository to GitHub to build automatically via .github/workflows/build-dylib.yml." >&2
    exit 1
fi

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos --find clang)"

echo "==> Using iOS SDK: ${SDK_PATH}"
echo "==> Compiling BiliPurePlus.dylib (arm64, iOS ${MIN_IOS}+, zero external deps)..."

"${CLANG}" \
    -arch arm64 \
    -isysroot "${SDK_PATH}" \
    -miphoneos-version-min="${MIN_IOS}" \
    -fobjc-arc \
    -fmodules \
    -O2 \
    -Wall -Wextra -Wno-unused-parameter \
    -dynamiclib \
    -install_name "@rpath/BiliPurePlus.dylib" \
    -framework Foundation \
    -framework UIKit \
    -framework AVFoundation \
    -framework CoreMedia \
    -framework QuartzCore \
    -framework Photos \
    -I "${ROOT_DIR}/src" \
    "${ROOT_DIR}/src/BSBCoreC.c" \
    "${ROOT_DIR}/src/BSBConfig.m" \
    "${ROOT_DIR}/src/BSBBvidConverter.m" \
    "${ROOT_DIR}/src/BSBSegment.m" \
    "${ROOT_DIR}/src/BSBAPIClient.m" \
    "${ROOT_DIR}/src/BSBToastHUD.m" \
    "${ROOT_DIR}/src/BPPPurifier.m" \
    "${ROOT_DIR}/src/BPPDanmakuMerger.m" \
    "${ROOT_DIR}/src/BPPVideoDownloader.m" \
    "${ROOT_DIR}/src/BPPVideoDownloadOverlay.m" \
    "${ROOT_DIR}/src/BSBPlayerBridge.m" \
    "${ROOT_DIR}/src/BSBSettingsViewController.m" \
    "${ROOT_DIR}/src/BSBMenuEntry.m" \
    "${ROOT_DIR}/src/BSBEntry.m" \
    -o "${OUT_DYLIB}"

echo "==> Ad-hoc signing ${OUT_DYLIB}..."
codesign -f -s - "${OUT_DYLIB}"

echo "==> Binary verification:"
file "${OUT_DYLIB}"
otool -L "${OUT_DYLIB}"

echo ""
echo "Build succeeded: ${OUT_DYLIB}"
