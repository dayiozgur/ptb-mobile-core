#!/usr/bin/env bash
# MASVS-STORAGE gate: the `.env` that every app bundles as a Flutter asset ends up readable inside
# the APK/IPA, so it may contain ONLY public client configuration.
#
#   tool/ci/env-asset-check.sh [--placeholder] [--summary FILE]
#
# For every app (example, example_*), for each of `.env` and `.env.example` (and any other `.env*`
# file listed as an asset in its pubspec.yaml):
#   * every KEY must be in ALLOWED_KEYS below (a new public key is added here, in review);
#   * a key whose NAME looks secret (SERVICE_ROLE, SECRET, PASSWORD, PRIVATE, TOKEN, JWT) fails;
#   * a value whose SHAPE is a secret (`sb_secret_...`, a JWT `eyJ...`) fails;
#   * values are NEVER printed - findings name the app, the file and the key only.
# `--placeholder`: when an app has no `.env` (CI checkout; the file is gitignored), create a
# placeholder from allow-listed keys so asset bundling works and so the same checks run on it.
#
# Exit 1 on any finding.
set -uo pipefail

# Public keys the apps legitimately bundle (see docs/security/MASVS-CHECKLIST.md, STORAGE).
#   SUPABASE_URL              project URL, public
#   SUPABASE_PUBLISHABLE_KEY  sb_publishable_... key, public by design
#   SUPABASE_ANON_KEY         legacy variable name that now carries the publishable key
#   API_BASE_URL              public API base URL
#   APP_NAME, DEBUG_MODE      display name / feature flag, not sensitive
ALLOWED_KEYS=" SUPABASE_URL SUPABASE_PUBLISHABLE_KEY SUPABASE_ANON_KEY API_BASE_URL APP_NAME DEBUG_MODE "
SECRET_NAME_RE='SERVICE_ROLE|SECRET|PASSWORD|PRIVATE|TOKEN|JWT'

PLACEHOLDER=0
SUMMARY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --placeholder) PLACEHOLDER=1 ;;
    --summary) shift; SUMMARY="${1:-}" ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 2

failures=0
checked=0
report() { # app file key reason
  echo "::error::[$1] $2: key '$3' $4"
  failures=$((failures + 1))
}

check_file() { # app file
  local app="$1" file="$2" line key val
  checked=$((checked + 1))
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    key="${line%%=*}"
    key="${key#export }"
    key="$(printf '%s' "$key" | tr -d '[:space:]')"
    val="${line#*=}"
    if printf '%s' "$key" | grep -Eiq "$SECRET_NAME_RE"; then
      report "$app" "$file" "$key" "has a secret-looking name (SERVICE_ROLE/SECRET/PASSWORD/PRIVATE/TOKEN/JWT)"
      continue
    fi
    case "$ALLOWED_KEYS" in
      *" $key "*) ;;
      *) report "$app" "$file" "$key" "is not in the allow-list (tool/ci/env-asset-check.sh ALLOWED_KEYS)"; continue ;;
    esac
    # Value shape only; never echo the value.
    val="${val#\"}"; val="${val#\'}"
    case "$val" in
      sb_secret_*) report "$app" "$file" "$key" "holds a value shaped like a Supabase secret key" ;;
      eyJ*)        report "$app" "$file" "$key" "holds a JWT-shaped value (legacy anon/service_role key?)" ;;
    esac
  done < "$file"
}

apps=(example example_pms example_phr example_crm example_ppm example_fixflow example_pem)
for app in "${apps[@]}"; do
  [ -d "$app" ] || continue
  if [ ! -f "$app/.env" ] && [ "$PLACEHOLDER" = 1 ]; then
    printf '%s\n' \
      'SUPABASE_URL=https://placeholder.supabase.co' \
      'SUPABASE_ANON_KEY=sb_publishable_ci_placeholder' \
      'API_BASE_URL=https://placeholder.example.com' \
      'APP_NAME=CI placeholder' \
      'DEBUG_MODE=false' > "$app/.env"
    echo "[$app] created placeholder .env (file was absent)"
  fi
  files=()
  [ -f "$app/.env" ] && files+=("$app/.env")
  [ -f "$app/.env.example" ] && files+=("$app/.env.example")
  # Other .env* files bundled through the pubspec asset list.
  if [ -f "$app/pubspec.yaml" ]; then
    while IFS= read -r a; do
      a="${a#*- }"; a="$(printf '%s' "$a" | tr -d '[:space:]')"
      case "$a" in .env|.env.example) continue ;; .env*) [ -f "$app/$a" ] && files+=("$app/$a") ;; esac
    done < <(grep -E '^[[:space:]]*-[[:space:]]+\.env' "$app/pubspec.yaml" || true)
  fi
  if [ "${#files[@]}" = 0 ]; then
    echo "[$app] no .env / .env.example found (nothing bundled)"
    continue
  fi
  for f in "${files[@]}"; do check_file "$app" "$f"; done
done

msg="env asset check: ${checked} file(s) scanned, ${failures} finding(s)."
echo "$msg"
if [ -n "$SUMMARY" ]; then
  {
    echo "### .env asset gate"
    echo "$msg Only public keys are allowed (${ALLOWED_KEYS}); values are never printed."
  } >> "$SUMMARY"
fi
[ "$failures" = 0 ]
