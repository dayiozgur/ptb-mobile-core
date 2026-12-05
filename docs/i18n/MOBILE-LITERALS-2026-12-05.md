---
title: Mobile hard-coded literals - measurement and progress
date: 2026-12-05
lane: mobile-i18n-1205
status: in progress (shared core partly done)
---

# Mobile hard-coded literals (2026-12-05)

## Method

A heuristic scan of every `.dart` file (excluding tests, generated files, `ios/`, `android/`, `tool/`, `scripts/` and the
static map `app_localizations.dart`). Counted: string literals that contain a Turkish letter (`çğıöşüÇĞİÖŞÜ`), outside
comments and log/print calls. Turkish text without a Turkish letter (for example "Email adresi gerekli") is NOT counted, so
the real number is somewhat higher. English literals are counted only as user-visible hints (`Text(`, `title:`, `label:`,
`hintText:` ...) and are indicative only.

Each Turkish literal is classified as:

- **keyed**: already the fallback argument of a key lookup (`_t('key', 'Turkish')`). The key usually exists in the `keywords`
  table; the Turkish text was only the offline/unseeded fallback.
- **bare**: a literal with no key at all (really hard-coded).

## Resolution path (the only one used)

`LocalizationService.translate(key)` resolves: DB keyword (cache/network) -> static map `AppLocalizations` -> the key.
Screens wrap it as `_t(key, fallback)`; new shared helper `tOr(key, fallback, {params})`
(`lib/src/core/localization/translate_or.dart`, exported from `protoolbag_core.dart`) does the same with a neutral English
fallback and fills `{{name}}` / `{name}` placeholders. Fallbacks are English; tr-TR / de / it values live in `keywords`.

## Table (Turkish literals)

| Package / app | Before: keyed | Before: bare | After: keyed | After: bare |
|---|---:|---:|---:|---:|
| lib/src/core (shared core) | 0 | 423 | 0 | 360 |
| lib/src/presentation (shared screens) | 146 | 112 | 7 | 104 |
| example (demo/showcase app) | 0 | 758 | 0 | 758 |
| example_phr | 337 | 81 | 1 | 77 |
| example_crm | 193 | 24 | 2 | 23 |
| example_pem | 57 | 13 | 0 | 11 |
| example_ppm | 48 | 6 | 0 | 6 |
| example_pms | 0 | 10 | 0 | 10 |
| example_fixflow | 0 | 4 | 0 | 4 |
| **Total** | **781** | **1 431** | **10** | **1 353** |

Total Turkish literals: 2 212 before, 1 363 after (849 removed). The 10 keyed ones left use Dart interpolation or
`{n}`-style template arguments and need a per-site change of the caller (min/max validation messages in
`dynamic_form_widget.dart`, two CRM confirm dialogs, `entity.edit_title`, `payroll.runs.adjustments_applied`).

## What was converted

1. All "keyed" Turkish fallbacks (771 literals in ~95 files): the Turkish fallback was replaced by a neutral English one.
   444 keys already exist in `keywords` (the English text was copied from the en-US row); 161 keys were missing in the DB and
   are in the keyword proposal with tr-TR / en-US / de / it values.
2. `lib/src/core/utils/validators.dart` (27 literals) -> `tOr('mobile.validation.*')`.
3. `lib/src/core/auth/auth_result.dart` (13) -> `tOr('mobile.auth.*')`.
4. `lib/src/core/errors/failures.dart` and `exceptions.dart` (24): default messages are now English (they are developer
   constants; the stable `code` field is what code branches on).

## Remaining (not converted)

- `lib/src/core`: model label maps (workflow, permission, calendar, activity, reporting, controller, work request,
  notification, search ...) and services (api_client, ai_assistant, weather, storage, offline sync, biometric).
- `lib/src/presentation`: dashboard HR widgets, report viewer, modules screen, personal dashboard, dynamic-form fields.
- example_phr / example_crm / example_pem / example_ppm bare literals; `example` showcase app (758).
- Interpolated messages listed above.

## Verification

`flutter analyze` (lib and all example apps: only the pre-existing missing `.env` asset warning), `flutter test` in the
root package: 1 749 passed. Tests that asserted the old Turkish fallbacks now assert the English ones.
