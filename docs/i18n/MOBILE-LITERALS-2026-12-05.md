---
title: Mobile hard-coded literals - measurement and progress
date: 2026-12-05
lane: mobile-i18n-1205
status: in progress (core, shared screens and example apps converted; showcase app `example` and non-diacritic Turkish remain)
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


## Continuation lane mobile-i18n2-1205 (2026-12-05)

Remaining bare Turkish literals (same scan: Turkish-letter literals outside comments and log calls, tests excluded):

| Package / app | After lane 1 (bare) | After lane 2 |
|---|---:|---:|
| lib/src/core (shared core) | 360 | 50 |
| lib/src/presentation (shared screens) | 104 | 7 |
| example (demo/showcase app, skipped) | 758 | 758 |
| example_phr | 77 | 14 |
| example_crm | 23 | 1 |
| example_pem | 11 | 1 |
| example_ppm | 6 | 1 |
| example_pms | 10 | 1 |
| example_fixflow | 4 | 1 |
| **Total** | **1 353** | **834** (76 outside the skipped showcase app) |

What is left outside the showcase app on purpose: developer-facing text kept in the code (regexes and keyword matchers in
`card_scanner` / `receipt_parser` / `modules_screen`, `@Deprecated` notes, `StateError`/log messages, DB-field descriptions in
`db_field_helpers`), native language names, the default city `Istanbul`, the brand slogans in `environment.dart` (`static const`)
and the PHR expense-scan seed/notice texts (they feed Turkish receipt records; covered by `scan_expense_seed_test`).
Turkish text without a Turkish letter (for example 'Tekrar dene', 'Taslak' as a bare literal) is still not counted by this scan.

How it was converted:

- Enums with a label (`label` / `displayName` / `symbol`, 40 enums in `lib/src/core`): the constructor argument is now the English
  fallback in a private field and the public getter resolves `tOr('mobile.enum.<enum_snake>.$name', fallback)`.
- Month / weekday names: new `DateNames` (`lib/src/core/localization/date_names.dart`, keys `mobile.date.month_long|month_short.<1-12>`,
  `weekday_long|weekday_short.<1-7>`) replaces the hard-coded Turkish arrays in `date_extensions`, `app_clock`, dashboard HR
  widgets, CRM forecast, PEM load profile and PHR attendance screens.
- Service/auth/api/biometric/weather/invitation/permission messages and shared-screen texts: `tOr('mobile.<area>.<slug>', English)`.
- The 10 interpolated keyed sites: `tOr(..., params:)` / `crmTp` with `{{name}}` placeholders (min/max validation uses new keys
  `mobile.validation.min_value|max_value|min_items_count|max_items_count` because the live `validation.min|max` have no number;
  `entity.edit_title` and `payroll.runs.adjustments_applied` keep the single-brace form their callers replace).
- `failures.dart` / `exceptions.dart` default messages stay English developer constants from lane 1 (the stable `code` field drives
  behaviour); a localized message path was not added.
- Dev-only messages (cache manager, secure storage, replay dispatcher) were rewritten in English without keys.

Keyword proposal: `mobile-i18n2-1205-keywords.sql` (509 keys x 4 languages, insert-only).

Verification: `flutter analyze` (lib and the six example apps; only the pre-existing missing `.env` asset warning and 3 old CRM
infos), `flutter test` root 1 749 passed; example_phr 33, example_crm 100, example_pms 34, example_pem 43, example_ppm 18,
example_fixflow 16 passed (the `.env` asset line was removed from pubspec temporarily to run them, then restored). Tests that
asserted Turkish fallbacks now assert the English ones; 3 CRM and 6 PEM widget tests that were already red after lane 1 were fixed the same way.


## Lane mobile-lapse-1205 (2026-12-05): Turkish without Turkish letters

The earlier scans counted only literals with a Turkish letter. A word-list heuristic (about 260 Turkish words written without
diacritics: "Tekrar dene", "Kaydet", "Onayla", "Yenile", "Firma", "Bu alan zorunludur" ...) over `lib/` and the six product apps
(not `example`, not tests, not log calls) found 196 + 52 literals in two passes.

- 211 of them were converted (`tOr('mobile.<area>.<slug>', English)` for bare literals; for literals that were already the
  fallback of a keyed lookup the Turkish text was replaced by English and the key is in the proposal).
- Interpolated ones use `{{name}}` params: `mobile.scan.total_mismatch`, `mobile.common.error_with_detail`,
  `mobile.ui.unsupported_chart`, `mobile.validation.min_length_chars|max_length_chars`.
- Left on purpose (not Turkish, or record data): 25 English hits of the heuristic ("Normal", "Not found", "Sprint" ...), and the PHR
  expense-scan seed labels and the CRM `Firma: ...` record text (they feed Turkish receipt / contact records).
- Remaining count with the same word-list scan: 0 Turkish user-visible literals outside the list above.
- Keyword proposal: `mobile-lapse-1205-keywords.sql` (165 keys x 4 languages, insert-only; includes the `mobile.license.*` keys).

Verification: `flutter analyze` (lib clean; example apps only the pre-existing `.env` asset warning and 3 old CRM infos),
`flutter test` root 1 756 passed; example_phr 33, example_crm 100, example_pms 34, example_pem 43, example_ppm 18, example_fixflow 16
passed (the `.env` asset line removed temporarily and restored). Tests that asserted the Turkish fallbacks ("Kaydet",
"Bu alan zorunludur", "Zorunlu") now assert the English ones.
