#!/usr/bin/env bash
# Shared Xcode Cloud post-clone logic. Called by <app>/ios/ci_scripts/ci_post_clone.sh:
#   tool/ci/xcode-cloud-post-clone.sh <app-dir>      (e.g. example_phr)
# Installs Flutter (pinned), fetches deps, writes the public-config .env from Xcode Cloud
# environment variables (read by NAME only, values are never printed), installs Pods.
set -euo pipefail

APP="${1:?usage: xcode-cloud-post-clone.sh <app-dir>}"
FLUTTER_VERSION="3.47.5"

# CI_PRIMARY_REPOSITORY_PATH is set by Xcode Cloud; fall back to the script's own repo root.
REPO="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/../.." && pwd)}"
cd "$REPO"
[ -d "$APP/ios" ] || { echo "app dir not found: $APP" >&2; exit 2; }

# 1. Flutter, pinned
if [ ! -x "$HOME/flutter/bin/flutter" ]; then
  git clone https://github.com/flutter/flutter.git --depth 1 -b "$FLUTTER_VERSION" "$HOME/flutter"
fi
export PATH="$HOME/flutter/bin:$PATH"
flutter --version
flutter config --no-enable-swift-package-manager   # same as mobile-ci.yml: force CocoaPods
flutter precache --ios

# 2. Public client config as .env (asset bundled by every app; gitignored).
#    Xcode Cloud environment variables (the owner defines them; mark them Secret):
#    SUPABASE_URL, SUPABASE_ANON_KEY (publishable key), API_BASE_URL, APP_NAME, DEBUG_MODE.
ENV_FILE="$APP/.env"
if [ ! -f "$ENV_FILE" ]; then
  : > "$ENV_FILE"
  for name in SUPABASE_URL SUPABASE_ANON_KEY API_BASE_URL APP_NAME DEBUG_MODE; do
    if [ -n "${!name:-}" ]; then
      printf '%s=%s\n' "$name" "${!name}" >> "$ENV_FILE"
    fi
  done
  for name in SUPABASE_URL SUPABASE_ANON_KEY; do
    grep -q "^${name}=" "$ENV_FILE" || { echo "missing Xcode Cloud environment variable: $name" >&2; exit 3; }
  done
fi
# Same MASVS gate the GitHub job runs: only allow-listed public keys may be bundled.
bash tool/ci/env-asset-check.sh

# 3. Dart deps (path deps such as `path: ../` resolve from the app's pubspec)
(cd "$APP" && flutter pub get)

# 4. CocoaPods only if absent
if ! command -v pod >/dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 brew install cocoapods
fi
# ML Kit's pods ship no arm64 simulator slice. The Test action builds for the simulator
# (build-for-testing), so only there the Podfile helper relabels the slice
# (tool/ios/ptb_mlkit_simulator.rb). Archive / device builds leave it off and stay untouched.
if [ "${CI_XCODEBUILD_ACTION:-}" = "build-for-testing" ]; then
  export PTB_MLKIT_SIM_ARM64=1
fi
echo "CI_XCODEBUILD_ACTION=${CI_XCODEBUILD_ACTION:-<unset>} PTB_MLKIT_SIM_ARM64=${PTB_MLKIT_SIM_ARM64:-0}"
(cd "$APP/ios" && pod install)
