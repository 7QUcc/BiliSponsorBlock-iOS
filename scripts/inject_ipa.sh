#!/usr/bin/env bash
set -euo pipefail

# Helper script for injecting BiliSponsorBlock.dylib into a decrypted Bilibili .ipa on macOS/Linux
# Usage: ./scripts/inject_ipa.sh <input.ipa> <BiliSponsorBlock.dylib> <output.ipa>

if [[ $# -lt 3 ]]; then
    echo "Usage: $0 <input.ipa> <BiliSponsorBlock.dylib> <output.ipa>"
    echo "Requires: unzip, zip, and insert_dylib (https://github.com/tyilo/insert_dylib)"
    exit 1
fi

INPUT_IPA="$1"
DYLIB_PATH="$2"
OUTPUT_IPA="$3"

if ! command -v insert_dylib >/dev/null 2>&1; then
    echo "Error: insert_dylib not found in PATH." >&2
    echo "Tip: If you use ESign (轻松签), Feather, Sideloadly, or TrollFools, you can inject BiliSponsorBlock.dylib directly in their UI without this script." >&2
    exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

echo "==> Extracting ${INPUT_IPA}..."
unzip -q "${INPUT_IPA}" -d "${WORK_DIR}"

APP_DIR="$(find "${WORK_DIR}/Payload" -maxdepth 1 -name '*.app' -type d | head -n 1)"
if [[ -z "${APP_DIR}" ]]; then
    echo "Error: No .app bundle found inside Payload/" >&2
    exit 1
fi

EXEC_NAME="$(python3 -c "import plistlib, sys; print(plistlib.load(open(sys.argv[1], 'rb'))['CFBundleExecutable'])" "${APP_DIR}/Info.plist")"
MAIN_BIN="${APP_DIR}/${EXEC_NAME}"
FW_DIR="${APP_DIR}/Frameworks"
DYLIB_NAME="$(basename "${DYLIB_PATH}")"

mkdir -p "${FW_DIR}"
cp "${DYLIB_PATH}" "${FW_DIR}/${DYLIB_NAME}"

echo "==> Injecting @executable_path/Frameworks/${DYLIB_NAME} into ${EXEC_NAME}..."
insert_dylib --strip-codesig --inplace "@executable_path/Frameworks/${DYLIB_NAME}" "${MAIN_BIN}"

echo "==> Repacking into ${OUTPUT_IPA}..."
(cd "${WORK_DIR}" && zip -qry "${OUTPUT_IPA}" Payload)

echo "Done! You can now sign and install ${OUTPUT_IPA} with your signing tool."
