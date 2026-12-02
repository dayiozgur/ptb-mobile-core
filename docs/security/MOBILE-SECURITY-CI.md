# Mobile security and quality CI

This repo carries the same security and quality gates as the web platform
(`protoolbag-platform/.github/workflows/security-*.yml`, `sbom.yml`, `quality-score.yml`),
adapted to Flutter / pub. GitHub Advanced Security is not available, so **nothing is ever
uploaded to code scanning**: results live in job summaries and artifacts (90 days).

| Workflow | File | Triggers |
|---|---|---|
| Mobile CI (analyze, test, Android/iOS build check) | `.github/workflows/mobile-ci.yml` | push, PR to main, manual |
| Mobile Security | `.github/workflows/mobile-security.yml` | push, PR to main, weekly (Mon 03:41 UTC), manual |
| Mobile Quality | `.github/workflows/mobile-quality.yml` | push, PR to main, manual |

All actions are pinned to a commit SHA with the exact tag in a comment; docker images are
pinned to a version tag. Bump them deliberately, never to `latest`.

## Lock files are tracked

`pubspec.lock` was removed from `.gitignore`. The root lock (`protoolbag_core`) and the lock
of every `example_*` app are committed so that CI builds, `osv-scanner`, the SBOMs and the
licence scan all see exactly the resolved dependency graph. The root lock exists **for CI
reproducibility only**: a package's lock file is ignored by projects that depend on it, so
consumers of `protoolbag_core` are not constrained by it. Refresh the locks with
`flutter pub upgrade` (or `pub get` after editing a pubspec) and commit them together with
the pubspec change.

## Jobs of `mobile-security.yml`

| Job | What it does | Blocks? | Where to read it |
|---|---|---|---|
| `secrets` | gitleaks 8.24.3 (checksum-verified binary). Push: commits not on `origin/main`; PR: the PR range; weekly/manual: **full history**. `--redact` keeps values out of logs. Config: `.gitleaks.toml` (structural allowlist), reviewed fingerprints in `.gitleaksignore`. | Yes, any finding | Step summary table + artifact `mobile-security-gitleaks` (SARIF) |
| `envassets` | `tool/ci/env-asset-check.sh --placeholder`: every app's bundled `.env` / `.env.example` may contain only allow-listed public keys; secret-looking key names or secret-shaped values fail; values are never printed. The real `.env` is gitignored, CI creates a placeholder. | Yes | Job log + step summary |
| `deps` | osv-scanner (docker, pinned) over **every** `pubspec.lock`; `tool/ci/osv-gate.sh` buckets by CVSS: >= 9.0 CRITICAL, >= 7.0 HIGH, >= 4.0 MEDIUM, else LOW; no score = UNKNOWN. | Yes on CRITICAL/HIGH; the rest is listed | Step summary + artifact `mobile-security-osv` |
| `sast` | semgrep (docker, pinned) with `p/secrets` and `.semgrep/mobile-rules.yml` (Dart has no maintained registry ruleset, so the repo rules cover bad-certificate callbacks, cleartext in manifests / ATS, credentials in SharedPreferences, `http://` literals, printing credentials). | Yes on ERROR; WARNING listed | Step summary + artifact `mobile-security-semgrep` (SARIF) |
| `sbom` | CycloneDX JSON per app (core + 6 apps) from `pubspec.lock` via syft (`anchore/sbom-action`). | No (fails only if an SBOM is empty) | Artifacts `mobile-sbom-<app>` |
| `licenses` | `tool/ci/licenses.dart` reads each hosted package's LICENSE from the pub cache and classifies it. GPL / AGPL / SSPL fail unless the package name is in `docs/security/license-allowlist.txt` (empty by default; every entry needs a dated reason). LGPL and unclassifiable licences are only reported. Note: MPL-2.0 text mentions the AGPL as a "secondary license"; the script checks MPL first, so `dbus`, `geoclue`, `gsettings`, `nm` (transitive of `geolocator_linux`) are correctly MPL-2.0. | Yes | Step summary + artifact `mobile-security-licenses` (md + csv) |
| `mobsf` | Only on `main`, `release/**` and the weekly schedule: builds the `example_phr` debug APK and runs a MobSF static scan through the docker image `opensecurity/mobile-security-framework-mobsf` (REST API, per-run random API key, nothing leaves the runner). | **No** (`continue-on-error`, TODO below) | Step summary (score + high findings) + artifact `mobile-security-mobsf` (full JSON) |

### How to read a failure

* **secrets**: open the summary, the table lists rule, file and line (values redacted). Treat
  every hit as real: rotate the secret first, then (only for a reviewed false positive) add the
  fingerprint to `.gitleaksignore` with a dated comment. Do not add test fixtures shaped like
  keys; scanners flag them too.
* **deps**: find the package in the summary table, bump it in the pubspec (or the app that pulls
  it), `flutter pub get`, commit the lock. If no fix exists, document the risk and decide
  about an `osv-scanner.toml` ignore with an expiry date.
* **sast**: the summary names rule and file; fix the code. The rules are in
  `.semgrep/mobile-rules.yml` and run locally with
  `docker run --rm -v "$PWD:/src" -w /src semgrep/semgrep:1.179.0 semgrep scan --config p/secrets --config .semgrep/mobile-rules.yml`.
* **licenses**: the summary lists the denied package and the apps using it. Replace the
  dependency, or get an owner decision and add the package name to the allowlist.

### Making MobSF blocking (TODO)

MobSF on a debug APK is noisy (debug flags, Flutter engine findings). Plan: let it run for a
few weeks, triage the first `mobile-security-mobsf` artifacts, record accepted rule ids in an
allowlist file, then remove `continue-on-error: true` from the `mobsf` job and make
`tool/ci/mobsf-scan.sh` exit 1 on any HIGH finding that is not allowlisted. Ideally scan a
**release** build once release signing exists (see the MASVS checklist, RESILIENCE).

## Quality (`mobile-quality.yml`)

* `flutter analyze` over the same scope as `mobile-ci.yml`; the warning count must not exceed
  `tool/ci/analyze-baseline.txt` (currently 0) and any error fails.
* `flutter test --coverage` (core package, tests are blocking); line coverage (`LH/LF` of
  `coverage/lcov.info`) must not fall more than 0.5 points below
  `tool/ci/coverage-baseline.txt` (currently 24.7 %). Note that Flutter only counts files
  that tests import, so the figure is "coverage of loaded files".
* Score, 0-100 in the step summary: 40 analyzer (40 - 2 per warning) + 40 coverage (60 % line
  coverage = full marks) + 20 tests (passed). Baseline on 2026-12-02: 76.5.
* Ratchet policy: when the numbers improve the job prints a notice; lower the warning
  baseline / raise the coverage baseline in a reviewed commit. Never raise the warning
  baseline or lower the coverage baseline to make a run green without owner review.
* The example apps' tests keep running in `mobile-ci.yml`.

## Runners

Every Linux job uses the same switch as the platform:

```yaml
runs-on: ${{ fromJSON(vars.PTB_RUNNER || '"ubuntu-latest"') }}
```

The repository variable `PTB_RUNNER` holds a **JSON value**: `"app-core"` (a string label) or
`["self-hosted","linux"]`. Unset means GitHub-hosted `ubuntu-latest`. Set it under
Settings > Secrets and variables > Actions > Variables, or
`gh variable set PTB_RUNNER --body '"app-core"' -R <owner>/ptb-mobile-core`. The runner must
have docker (gitleaks does not; osv-scanner, semgrep and MobSF do) and `jq`. A self-hosted Linux
runner for this repo must be registered to **this repository** (or an org runner group that
includes it) - the platform runner is not shared automatically.

### iOS build check on a self-hosted macOS runner

The `build-ios` job in `mobile-ci.yml` uses
`runs-on: ${{ vars.PTB_MAC_RUNNER || 'macos-latest' }}` and runs only if the repo variable
`PTB_MAC_RUNNER` is non-empty (on `main` / `release/**`), or on a manual dispatch (which falls
back to GitHub-hosted `macos-latest`). With the variable unset the job is skipped instead of
sitting queued/cancelled.

Owner steps (nothing here is automated, and no runner is registered by the repo or by an
agent):

1. On the Mac: Xcode with the iOS SDK, CocoaPods, and a user account that will run the runner.
2. GitHub repo > Settings > Actions > Runners > New self-hosted runner > macOS. GitHub shows a
   **registration token** that expires after about an hour. **The owner types it into
   `./config.sh` on the Mac**; it is never stored in the repo, a variable, a secret or a chat.
3. Give the runner a distinctive label (e.g. `ptb-mac`) and run it as a service
   (`./svc.sh install && ./svc.sh start`).
4. Set the variable: `gh variable set PTB_MAC_RUNNER --body 'ptb-mac' -R <owner>/ptb-mobile-core`
   (a plain label, not JSON). Remove the variable to switch the job off again.
5. First run: `gh workflow run mobile-ci.yml --ref main`, watch the `build-ios` job.

Signed iOS builds (TestFlight) are a separate, owner-driven process: see
`docs/testflight-release.md`.

## Not covered yet

* No dynamic analysis, no signed-release-build scan, no iOS binary scan (MobSF runs on the
  Android debug APK only).
* The weekly schedule only runs on the default branch (GitHub limitation).
* Dependabot / automated pub upgrades are not configured here.
* Provenance attestation of release artifacts (the platform has
  `supply-chain-provenance.yml`) has no mobile equivalent yet.
