#!/usr/bin/env bash
# Xcode Cloud post-clone bootstrap: installs XcodeGen & generates `EdgePad.xcodeproj` (TN3129).
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1
cd "${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES || true
if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi
xcodegen generate
