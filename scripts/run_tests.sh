#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
unset SDKROOT || true
if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

echo "[1/2] Running EdgePadCore SwiftPM tests..."
(cd "${REPO_ROOT}/Packages/EdgePadCore" && swift test)

XCODEGEN_BIN="$(command -v xcodegen || true)"
if [[ -z "$XCODEGEN_BIN" && -x "/opt/homebrew/bin/xcodegen" ]]; then
  XCODEGEN_BIN="/opt/homebrew/bin/xcodegen"
fi
if [[ -n "$XCODEGEN_BIN" ]]; then
  (cd "$REPO_ROOT" && "$XCODEGEN_BIN" generate)
fi

echo "[2/2] Running EdgePadMacTests via xcodebuild..."
xcodebuild \
  -project "${REPO_ROOT}/EdgePad.xcodeproj" \
  -scheme EdgePad-macOS \
  -configuration Debug \
  -destination "platform=macOS" \
  -derivedDataPath "${REPO_ROOT}/.build/DerivedDataTests" \
  ENABLE_DEBUG_DYLIB=NO \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  test
