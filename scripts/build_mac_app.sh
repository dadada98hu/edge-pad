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
    *)
      echo "ERROR: Unknown argument: $arg" >&2
      exit 2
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
  if [[ -n "${CODE_SIGN_IDENTITY:-}" ]]; then
    SIGN_ARGS+=(
      CODE_SIGN_STYLE=Manual
      "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}"
      "CODE_SIGN_IDENTITY=${CODE_SIGN_IDENTITY}"
    )
  else
    SIGN_ARGS+=(
      CODE_SIGN_STYLE=Automatic
      "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}"
      CODE_SIGN_IDENTITY=
    )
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
  OTHER_SWIFT_FLAGS='$(inherited) -file-prefix-map '"${REPO_ROOT}"'=. -debug-prefix-map '"${REPO_ROOT}"'=.' \
  OTHER_CFLAGS='$(inherited) -ffile-prefix-map='"${REPO_ROOT}"'=. -fdebug-prefix-map='"${REPO_ROOT}"'=.' \
  "${SIGN_ARGS[@]}" \
  build

BUILT_APP="${DERIVED_DATA}/Build/Products/${CONFIG}/${APP_NAME}"
if [[ ! -d "$BUILT_APP" ]]; then
  echo "ERROR: Built app not found at ${BUILT_APP}" >&2
  exit 1
fi

echo "[3/3] Verifying binary linkage, Hardened Runtime, privacy manifest & code signature..."
EXEC_BIN="${BUILT_APP}/Contents/MacOS/EdgePad"
if otool -L "$EXEC_BIN" | grep -q "debug\.dylib"; then
  echo "ERROR: Found unexpected debug.dylib linkage!" >&2
  exit 1
fi
codesign --verify --deep --strict "$BUILT_APP"
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  if ! codesign -dv "$BUILT_APP" 2>&1 | grep -q "runtime"; then
    echo "ERROR: Hardened Runtime flag missing on team-signed app!" >&2
    exit 1
  fi
fi
SIGNED_ENTITLEMENTS="$(codesign -d --entitlements :- "$BUILT_APP" 2>/dev/null || true)"
if echo "$SIGNED_ENTITLEMENTS" | grep -A1 -E "allow-jit|disable-library-validation" | grep -q "<true/>"; then
  echo "ERROR: Forbidden Hardened Runtime exception enabled in signed entitlements!" >&2
  exit 1
fi
PRIVACY_PLIST="${BUILT_APP}/Contents/Resources/PrivacyInfo.xcprivacy"
if [[ ! -f "$PRIVACY_PLIST" ]]; then
  echo "ERROR: Missing PrivacyInfo.xcprivacy in built app bundle!" >&2
  exit 1
fi
plutil -lint "$PRIVACY_PLIST" >/dev/null
echo "Built & verified: ${BUILT_APP}"

if [[ "$PACKAGE_ZIP" -eq 1 ]]; then
  mkdir -p "$DIST_DIR"
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${BUILT_APP}/Contents/Info.plist")"
  ZIP_NAME="EdgePad-v${VERSION}-macOS.zip"
  ZIP_PATH="${DIST_DIR}/${ZIP_NAME}"
  rm -f "$ZIP_PATH" "${ZIP_PATH}.sha256"
  xattr -cr "$BUILT_APP"
  if [[ -z "${DEVELOPMENT_TEAM:-}" ]]; then
    codesign --force --deep --sign - --entitlements "${REPO_ROOT}/Sources/Resources/EdgePad-macOS.entitlements" "$BUILT_APP"
  fi
  codesign --verify --deep --strict "$BUILT_APP"
  COPYFILE_DISABLE=1 ditto -c -k --norsrc --keepParent "$BUILT_APP" "$ZIP_PATH"
  (cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256")
  echo "Packaged release archive: ${ZIP_PATH}"
fi

if [[ "$INSTALL" -eq 1 ]]; then
  echo "Installing to ${INSTALL_PATH}..."
  pkill -x EdgePad 2>/dev/null || true
  sleep 0.4
  STAGE="${INSTALL_PATH}.new.$$"
  rm -rf "$STAGE"
  COPYFILE_DISABLE=1 ditto --norsrc "$BUILT_APP" "$STAGE"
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
