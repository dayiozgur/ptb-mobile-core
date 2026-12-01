#!/usr/bin/env bash
# Mobile quality score + ratchets.
#   tool/ci/quality-score.sh <analyze.log> <lcov.info> [--md out.md]
#
# - Analyzer warning count (lines matching " warning • ") must not grow past
#   tool/ci/analyze-baseline.txt; any " error • " fails.
# - Line coverage (LH/LF over the lcov file) must not drop more than 0.5 points below
#   tool/ci/coverage-baseline.txt.
# - Score 0-100 = 40 analyzer + 40 coverage + 20 tests (tests are a blocking step in the same
#   job, so reaching this script means they passed).
#     analyzer : 40 - 2*warnings, floor 0 (errors -> 0)
#     coverage : 40 * min(coverage / 60, 1)   (60 % line coverage = full marks)
# Lowering a baseline is a reviewed decision; raise it whenever the numbers improve.
set -euo pipefail

LOG="${1:?analyze.log}"
LCOV="${2:?lcov.info}"
MD=""
if [ "${3:-}" = "--md" ]; then MD="${4:?out.md}"; fi
DIR="$(cd "$(dirname "$0")" && pwd)"

warnings=$(grep -c " warning • " "$LOG" || true)
errors=$(grep -c " error • " "$LOG" || true)
infos=$(grep -c " info • " "$LOG" || true)
base_warn=$(tr -d '[:space:]' < "$DIR/analyze-baseline.txt")
base_cov=$(tr -d '[:space:]' < "$DIR/coverage-baseline.txt")

read -r lh lf < <(awk -F: '/^LH:/{h+=$2}/^LF:/{l+=$2}END{print h+0, l+0}' "$LCOV")
cov=$(awk -v h="$lh" -v l="$lf" 'BEGIN{ if (l==0) print "0.00"; else printf "%.2f", 100*h/l }')

score=$(awk -v w="$warnings" -v e="$errors" -v c="$cov" 'BEGIN{
  a = (e > 0) ? 0 : 40 - 2*w; if (a < 0) a = 0;
  k = c/60; if (k > 1) k = 1; k *= 40;
  printf "%.1f", a + k + 20 }')

fail=0
status_warn="ok"
status_cov="ok"
if [ "$errors" -gt 0 ]; then fail=1; status_warn="FAIL (errors)"; fi
if [ "$warnings" -gt "$base_warn" ]; then fail=1; status_warn="FAIL (grew)"; fi
if awk -v c="$cov" -v b="$base_cov" 'BEGIN{exit !(c < b - 0.5)}'; then fail=1; status_cov="FAIL (dropped)"; fi

out="### Mobile quality score: ${score} / 100

| Metric | Value | Baseline | Status |
|---|---|---|---|
| Analyzer warnings | ${warnings} | ${base_warn} (max) | ${status_warn} |
| Analyzer errors | ${errors} | 0 | $([ "$errors" -eq 0 ] && echo ok || echo FAIL) |
| Analyzer infos (informational) | ${infos} | - | - |
| Line coverage, core (${lh}/${lf} lines) | ${cov} % | ${base_cov} % (min, 0.5 pt tolerance) | ${status_cov} |

Score = 40 analyzer + 40 coverage (60 % = full) + 20 tests. Baselines: tool/ci/analyze-baseline.txt, tool/ci/coverage-baseline.txt."
echo "$out"
if [ -n "$MD" ]; then echo "$out" > "$MD"; fi
if [ "$warnings" -lt "$base_warn" ]; then echo "::notice::Analyzer warnings dropped to ${warnings}; lower tool/ci/analyze-baseline.txt"; fi
if awk -v c="$cov" -v b="$base_cov" 'BEGIN{exit !(c > b + 1)}'; then echo "::notice::Coverage ${cov} % is > 1 pt above the baseline; raise tool/ci/coverage-baseline.txt"; fi
exit $fail
