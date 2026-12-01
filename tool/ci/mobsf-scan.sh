#!/usr/bin/env bash
# MobSF static scan of one APK through the MobSF docker image (REST API, no UI).
#   tool/ci/mobsf-scan.sh <app.apk> <out-dir>
# Writes <out-dir>/mobsf-report.json and <out-dir>/mobsf-summary.md. Exit 0 always when the
# scan itself ran (the workflow decides about blocking); exit 2 when MobSF could not scan.
# MOBSF_IMAGE is provided by the workflow (pinned tag). The API key is generated per run
# and only lives inside this job's container - it protects nothing outside the job.
set -euo pipefail

APK="${1:?apk}"
OUT="${2:?out dir}"
IMAGE="${MOBSF_IMAGE:?MOBSF_IMAGE}"
mkdir -p "$OUT"

KEY="$(openssl rand -hex 24)"
echo "::add-mask::$KEY"
NAME="mobsf-ci-$$"
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker run -d --name "$NAME" -p 127.0.0.1:8000:8000 -e MOBSF_API_KEY="$KEY" "$IMAGE" >/dev/null

echo "Waiting for MobSF..."
ready=0
for _ in $(seq 1 60); do
  if curl -fsS -o /dev/null http://127.0.0.1:8000/ 2>/dev/null; then ready=1; break; fi
  sleep 5
done
if [ "$ready" != 1 ]; then
  echo "MobSF did not become ready in 5 minutes" | tee "$OUT/mobsf-summary.md"
  docker logs "$NAME" 2>&1 | tail -30 || true
  exit 2
fi

up="$(curl -fsS -H "Authorization: $KEY" -F "file=@${APK}" http://127.0.0.1:8000/api/v1/upload)"
hash="$(echo "$up" | jq -r '.hash')"
[ -n "$hash" ] && [ "$hash" != null ] || { echo "upload failed: $up"; exit 2; }

curl -fsS -H "Authorization: $KEY" --data-urlencode "hash=${hash}" \
  http://127.0.0.1:8000/api/v1/scan -o /dev/null --max-time 1500
curl -fsS -H "Authorization: $KEY" --data-urlencode "hash=${hash}" \
  http://127.0.0.1:8000/api/v1/report_json -o "$OUT/mobsf-report.json"

# Best-effort severity tally (MobSF 4.x report layout; missing keys count as 0).
high_manifest="$(jq '[.manifest_analysis.manifest_findings[]? | select(.severity=="high")] | length' "$OUT/mobsf-report.json")"
high_code="$(jq '[.code_analysis.findings? // {} | to_entries[] | select(.value.metadata.severity=="high")] | length' "$OUT/mobsf-report.json")"
score="$(jq -r '.security_score // "n/a"' "$OUT/mobsf-report.json")"

{
  echo "### MobSF static scan ($(basename "$APK"))"
  echo
  echo "| Item | Value |"
  echo "|---|---|"
  echo "| Security score (0-100, higher is better) | ${score} |"
  echo "| High - manifest findings | ${high_manifest} |"
  echo "| High - code findings | ${high_code} |"
  echo
  echo "High-severity rule titles:"
  jq -r '(.manifest_analysis.manifest_findings[]? | select(.severity=="high") | "- manifest: " + (.title // .name // "?")),
         (.code_analysis.findings? // {} | to_entries[] | select(.value.metadata.severity=="high") | "- code: " + .key)' \
    "$OUT/mobsf-report.json" | sort -u | head -40
} | tee "$OUT/mobsf-summary.md"
