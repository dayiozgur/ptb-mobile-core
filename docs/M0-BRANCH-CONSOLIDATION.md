# M0 — Branch consolidation (2026-12-01)

Base: `release/mobile-2026-11-18` (`128755a`). `origin/main` is frozen at 2026-02-20 / remote tip 2026-08-31.
Consolidation branch: `lane/mobile-m0-1201`.

Result: every branch with real work is **already an ancestor** of the release line
(`git merge-base --is-ancestor <branch> release/mobile-2026-11-18` is true for all of them).
No merge commits were needed; the release branch already carries the merged history of the
wave3, store-prep, storage, publishable-key, store-release, password-change, wp-*, followups,
pms-parity and cloud-alignment lines (including the security items: password re-check,
publishable key, MFA gate, CRA F-items).

| Branch | Last commit | Ahead of origin/main | In release line |
|---|---|---|---|
| origin/feat/mobile-phr-windowsos, feat/mobile-phr-windowsos, main, origin/main | 2026-08-22 / 02-20 / 08-31 | 0 | yes |
| origin/cloud/mobile-alignment-2026-10 | 2026-10-25 | 37 | yes |
| origin/feat/mobile-pms-parity | 2026-10-26 | 45 | yes |
| mobile/wp-a-entitlement | 2026-11-08 | 50 | yes |
| mobile/wp-b-fixflow | 2026-11-08 | 51 | yes |
| mobile/wp-d-shell | 2026-11-08 | 52 | yes |
| mobile/wp-e-cleanup | 2026-11-08 | 54 | yes |
| mobile/wp-c-crm | 2026-11-08 | 55 | yes |
| mobile/wp-f-pilot-polish | 2026-11-08 | 57 | yes |
| mobile/app-fixflow | 2026-11-08 | 58 | yes |
| mobile/app-pem | 2026-11-08 | 59 | yes |
| mobile/core-update | 2026-11-08 | 67 | yes |
| feat/mobile-crm-ppm (local) | 2026-11-12 | 72 | yes |
| fix/mobile-password-change | 2026-11-12 | 72 | yes |
| origin/feat/mobile-crm-ppm | 2026-11-16 | 74 | yes |
| lane/mobile-store-release | 2026-11-16 | 74 | yes |
| lane/store-prep, origin/lane/store-prep | 2026-11-13 | 93 | yes |
| lane/mobile-followups, origin/lane/mobile-followups | 2026-11-13 | 102 | yes |
| lane/mobile-wave3, origin/lane/mobile-wave3 | 2026-11-13 | 108 | yes |
| lane/mobile-storage, lane/mobile-wave4 | 2026-11-13 | 114 | yes |
| lane/mobile-publishable-key | 2026-11-18 | 116 | yes |
| release/mobile-2026-11-18 | 2026-11-18 | 119 | (base) |
| claude/analyze-docs-structure-7QwfG (local + origin) | — | 0 | yes |
| origin/claude/claude-md-mkw58lyag6lgxpoq-0xTfg | — | 1 | **skipped**: one doc-only commit (CLAUDE.md, 290 lines), no code |

## Conflicts
None (nothing to merge).

## Why the last CI runs on feat/mobile-crm-ppm failed (2026-11-12 / 2026-11-16)
`analyze-test` was green; the failing job was **Build check (Android)**:
`GeneratedPluginRegistrant.java: cannot find symbol class FilePickerPlugin`.
Cause: `file_picker` 11.x skips applying the Kotlin plugin when AGP >= 9 (it relies on AGP's
built-in Kotlin), but the app's `android/gradle.properties` carries the Flutter-template flag
`android.builtInKotlin=false`, so the plugin's Kotlin sources were never compiled.
Fix: in every app's `android/build.gradle.kts`, apply `org.jetbrains.kotlin.android` to the
`file_picker` subproject (jvmTarget 17). Verified locally: `flutter build apk --debug` on
example_phr succeeds. (`file_picker` 13.x cannot be used: it needs win32 ^6, conflicting with
`package_info_plus` 9.) Also found while running the tests: `flutter_map` 8.4.0 breaks
`flutter_map_marker_cluster` 8.2.2 at compile time (`Marker.useDimensionsInMeters`), which makes
every core test fail to load; `flutter_map` is now constrained to `>=8.3.2 <8.4.0`.
`pubspec.lock` is not tracked, so CI resolves the newest versions each run.

## Results (Flutter 3.47.5)
- `flutter analyze` as in the workflow: no issues (0 errors, 0 warnings).
- Core `flutter test`: 1200 passed. pms 26, phr 27, crm 83, ppm 12, fixflow 17, pem 37, all passed.
- Android debug APK for example_phr built locally; iOS build not run locally.

## CI changes (`.github/workflows/mobile-ci.yml`)
- Triggers: push on `main`, `lane/**`, `release/**` (plus existing `feat/**`, `cloud/**`); PRs to main; concurrency cancels superseded runs.
- Flutter pinned to stable `3.47.5` with SDK/pub cache enabled.
- One analyze+test job (blocking tests unchanged); Android and iOS build checks only on `main` and `release/**`.
- No signing, secrets or store upload.
