#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="Quaderno Manager"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"

echo "Building QuadernoManager (${CONFIG})..."
cd "${ROOT_DIR}"
swift build -c "${CONFIG}" --product QuadernoManager

BIN_PATH="$(swift build -c "${CONFIG}" --show-bin-path)/QuadernoManager"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Error: executable not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/QuadernoManager"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

# Ad-hoc sign so macOS Local Network (Bonjour) and Keychain prompts work smoothly
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "Done! Launch with:"
echo "  open \"${APP_BUNDLE}\""
