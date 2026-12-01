#!/usr/bin/env bash
# Evaluate an osv-scanner JSON report: fail on CRITICAL/HIGH, report the rest.
#   tool/ci/osv-gate.sh <osv.json> [summary.md]
# Severity buckets come from the CVSS base score OSV attaches to each vulnerability group
# (max_severity): >= 9.0 CRITICAL, >= 7.0 HIGH, >= 4.0 MEDIUM, > 0 LOW. A vulnerability
# without a score is reported as UNKNOWN and does not block (review it by hand).
set -euo pipefail

JSON="${1:?osv.json}"
MD="${2:-/dev/stdout}"

rows="$(jq -r '
  [ .results[]? | .source.path as $src | .packages[]? | .package as $p
    | .groups[]? | {src: $src, pkg: ($p.name + "@" + $p.version), ids: (.ids | join(", ")),
                    score: ((.max_severity // "") | tonumber? // null)} ]
  | map(. + {bucket: (if .score == null then "UNKNOWN"
                      elif .score >= 9 then "CRITICAL"
                      elif .score >= 7 then "HIGH"
                      elif .score >= 4 then "MEDIUM" else "LOW" end)})
  | .[] | [.bucket, .pkg, .ids, (.score // "n/a" | tostring), .src] | @tsv' "$JSON")"

count() { [ -z "$rows" ] && echo 0 || echo "$rows" | awk -F'\t' -v b="$1" '$1==b{n++}END{print n+0}'; }
crit=$(count CRITICAL); high=$(count HIGH); med=$(count MEDIUM); low=$(count LOW); unk=$(count UNKNOWN)

{
  echo "### Dependency vulnerabilities (osv-scanner over pubspec.lock files)"
  echo
  echo "| CRITICAL | HIGH | MEDIUM | LOW | UNKNOWN |"
  echo "|---|---|---|---|---|"
  echo "| ${crit} | ${high} | ${med} | ${low} | ${unk} |"
  if [ -n "$rows" ]; then
    echo
    echo "| Severity | Package | OSV ids | CVSS | Lock file |"
    echo "|---|---|---|---|---|"
    echo "$rows" | sort -t$'\t' -k1,1 | awk -F'\t' '{printf "| %s | %s | %s | %s | %s |\n",$1,$2,$3,$4,$5}'
  fi
} > "$MD"

if [ $((crit + high)) -gt 0 ]; then
  echo "::error::${crit} CRITICAL and ${high} HIGH dependency vulnerabilities (see the job summary)"
  exit 1
fi
