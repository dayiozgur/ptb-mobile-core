#!/usr/bin/env bash
#
# check-env-key.sh — refuse a release build whose bundled .env does not carry the
# Supabase publishable key.
#
# The legacy anon JWT key was disabled on 2026-11-17: an app built with it gets 401
# on every call. A secret key (sb_secret_…) must never be bundled into an app. This
# guard runs before `flutter build` in build-testflight.sh / build-release-android.sh.
# It prints only the key KIND, never the value.
#
# Usage: ./scripts/check-env-key.sh <app_dir>     (exit 0 = publishable key present)
#
set -euo pipefail

APP_DIR="${1:?usage: check-env-key.sh <app_dir>}"
ENV_FILE="$APP_DIR/.env"

[ -f "$ENV_FILE" ] || { echo "error: $ENV_FILE missing (bundled asset; copy .env.example and fill it)" >&2; exit 1; }

# Last assignment wins (same as flutter_dotenv); strip quotes, CR and surrounding spaces.
value="$(grep -E '^[[:space:]]*SUPABASE_ANON_KEY[[:space:]]*=' "$ENV_FILE" | tail -1 \
  | sed -E 's/^[^=]*=//; s/\r$//; s/^[[:space:]]+//; s/[[:space:]]+$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/' || true)"

case "$value" in
  sb_publishable_?*) echo "▸ $ENV_FILE: SUPABASE_ANON_KEY = publishable key ✔"; exit 0 ;;
  sb_secret_*)  kind="a SECRET key (server-only — must never ship in an app)" ;;
  eyJ*)         kind="a legacy JWT key (disabled on the project since 2026-11-17)" ;;
  "")           kind="empty / missing" ;;
  *)            kind="not a publishable key" ;;
esac

echo "error: $ENV_FILE: SUPABASE_ANON_KEY is $kind." >&2
echo "       Put the publishable key (sb_publishable_…, Supabase dashboard → Project Settings → API Keys)" >&2
echo "       into $ENV_FILE and run the build again. See docs/RELEASE-PUBLISHABLE-KEY.md." >&2
exit 1
