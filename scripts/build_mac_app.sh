#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="EdgePad.app"
INSTALL_PATH="/Applications/${APP_NAME}"
DERIVED_DATA="${REPO_ROOT}/.build/DerivedData"
DIST_DIR="${REPO_ROOT}/dist"
CONFIG="Release"
INSTALL=0
LAUNCH=0
PACKAGE_ZIP=0

for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG="Debug" ;;
    --install) INSTALL=1 ;;
    --launch) LAUNCH=1 ;;
    --zip) PACKAGE_ZIP=1 ;;
    -h|--help)
      echo "Usage: $0 [--debug] [--install] [--launch] [--zip]"
      echo "Optional env vars: DEVELOPMENT_TEAM, CODE_SIGN_IDENTITY (defaults to ad-hoc '-')"
      exit 0
      ;;
  esac
done

unset SDKROOT || true
if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

XCODEGEN_BIN="$(command -v xcodegen || true)"
if [[ -z "$XCODEGEN_BIN" && -x "/opt/homebrew/bin/xcodegen" ]]; then
  XCODEGEN_BIN="/opt/homebrew/bin/xcodegen"
fi

if [[ -n "$XCODEGEN_BIN" ]]; then
  echo "[1/3] Regenerating Xcode project via xcodegen..."
  (cd "$REPO_ROOT" && "$XCODEGEN_BIN" generate)
elif [[ -d "${REPO_ROOT}/EdgePad.xcodeproj" ]]; then
  echo "[1/3] Using existing EdgePad.xcodeproj (install xcodegen to regenerate from project.yml)..."
else
  echo "ERROR: xcodegen is required to generate EdgePad.xcodeproj (brew install xcodegen)." >&2
  exit 1
fi

SIGN_ARGS=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  SIGN_ARGS+=(
    CODE_SIGN_STYLE=Automatic
    "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}"
  )
  if [[ -n "${CODE_SIGN_IDENTITY:-}" ]]; then
    SIGN_ARGS+=("CODE_SIGN_IDENTITY=${CODE_SIGN_IDENTITY}")
  fi
else
  SIGN_ARGS+=(
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY=-
    DEVELOPMENT_TEAM=
  )
fi

echo "[2/3] Building EdgePad-macOS (${CONFIG})..."
xcodebuild \
  -project "${REPO_ROOT}/EdgePad.xcodeproj" \
  -scheme EdgePad-macOS \
  -configuration "$CONFIG" \
  -destination "platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  ENABLE_DEBUG_DYLIB=NO \
  "${SIGN_ARGS[@]}" \
  build

BUILT_APP="${DERIVED_DATA}/Build/Products/${CONFIG}/${APP_NAME}"
if [[ ! -d "$BUILT_APP" ]]; then
  echo "ERROR: Built app not found at ${BUILT_APP}" >&2
  exit 1
fi

echo "[3/3] Verifying binary linkage (no debug.dylib) & code signature..."
EXEC_BIN="${BUILT_APP}/Contents/MacOS/EdgePad"
if otool -L "$EXEC_BIN" | grep -q "debug\.dylib"; then
  echo "ERROR: Found unexpected debug.dylib linkage!" >&2
  exit 1
fi
codesign --verify --deep --strict "$BUILT_APP"
echo "Built & verified: ${BUILT_APP}"

if [[ "$PACKAGE_ZIP" -eq 1 ]]; then
  mkdir -p "$DIST_DIR"
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${BUILT_APP}/Contents/Info.plist")"
  ZIP_PATH="${DIST_DIR}/EdgePad-v${VERSION}-macOS.zip"
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$BUILT_APP" "$ZIP_PATH"
  shasum -a 256 "$ZIP_PATH" > "${ZIP_PATH}.sha256"
  echo "Packaged release archive: ${ZIP_PATH}"
fi

if [[ "$INSTALL" -eq 1 ]]; then
  echo "Installing to ${INSTALL_PATH}..."
  pkill -x EdgePad 2>/dev/null || true
  sleep 0.4
  STAGE="${INSTALL_PATH}.new.$$"
  rm -rf "$STAGE"
  ditto "$BUILT_APP" "$STAGE"
  if [[ -d "$INSTALL_PATH" ]]; then
    BACKUP="${INSTALL_PATH}.bak.$$"
    mv "$INSTALL_PATH" "$BACKUP"
    if mv "$STAGE" "$INSTALL_PATH"; then
      rm -rf "$BACKUP"
    else
      mv "$BACKUP" "$INSTALL_PATH"
      exit 1
    fi
  else
    mv "$STAGE" "$INSTALL_PATH"
  fi
  echo "Installed: ${INSTALL_PATH}"
  if [[ "$LAUNCH" -eq 1 ]]; then
    open -a "$INSTALL_PATH"
  fi
fi
