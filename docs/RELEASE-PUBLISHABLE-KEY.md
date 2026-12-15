# Owner checklist — mobile builds on the publishable Supabase key

> 2026-11-18 · branch `lane/mobile-publishable-key` · applies to the six product apps
> (CRM, FixFlow, PEM, PHR, PMS, PPM; `example/` is a demo and is not released).

## Why

The Supabase legacy `anon` JWT key was **disabled on 2026-11-17 23:33 TSİ**. Every mobile build
that bundles it gets **401 on every request**: sign-in, lists, writes, push registration — all of
it. That includes every build already installed on a device and every TestFlight / internal build
made before this branch. **Old installed builds stay broken until the user installs a new build;
nothing on the server can fix them** (they cannot even read the minimum-version setting).

The fix is a rebuild with the **publishable key** (`sb_publishable_…`) in each app's bundled `.env`.
The publishable key is public by design (it is in every web bundle) and has the same low privilege
as the old anon key: RLS decides, a signed-in user becomes `authenticated`.

## What changed in code (this branch)

- `.env` variable name is unchanged: `SUPABASE_ANON_KEY` — its **value** is now the publishable key.
- The app refuses to start with a legacy JWT, a secret key (`sb_secret_…`) or an empty key, with a
  clear message (`ensureUsableSupabaseClientKey`, called in `setupServiceLocator`).
- `scripts/check-env-key.sh <app_dir>` runs inside `build-testflight.sh` and
  `build-release-android.sh` and **stops the build** unless `.env` holds a publishable key. It
  prints only the key kind, never the value.
- Every app requires `supabase_flutter ^2.18.3` (from that version Edge Function calls send the key
  only as `apikey`, never as `Authorization: Bearer`). `pubspec.lock` is git-ignored, so the build
  scripts' `flutter pub get` resolves it — a stale local lock (2.12.0 / 2.17.2 in the main checkout)
  is upgraded automatically.
- Error reports (`log-client-error`) are sent only with a user session; before sign-in they wait in
  the (capped) buffer.

## One-time: put the key into each app's `.env`

`.env` is git-ignored and bundled into the app as an asset. For each of
`example_crm`, `example_fixflow`, `example_pem`, `example_phr`, `example_pms`, `example_ppm`:

1. If the app has no `.env` yet, copy `.env.example` to `.env`.
2. Set:
   ```
   SUPABASE_URL=https://gzdhnonhjnxjpqcnrohu.supabase.co
   SUPABASE_ANON_KEY=sb_publishable_…   # Supabase dashboard → Project Settings → API Keys → Publishable key
   API_BASE_URL=https://gzdhnonhjnxjpqcnrohu.supabase.co
   ```
3. Check: `./scripts/check-env-key.sh example_<app>` → `publishable key ✔`.

State on 2026-11-18: in the main checkout (`ptb-mobile-core/`), `example/`, `example_crm`,
`example_phr`, `example_pms`, `example_ppm` `.env` still hold the **legacy JWT** and `example_fixflow`,
`example_pem` have no `.env`. The lane worktree (`wt/mobile-key/`) already has all seven `.env`
files with the publishable key (untracked).

## Per app: version, build number, commands

All six apps are at `1.0.0+1` in `pubspec.yaml`. **Build number: mandatory bump** for any app that
already has an upload for its bundle id (TestFlight rejects a reused build number); use a date-based
number, e.g. `2026111801`, passed as the last argument (no pubspec edit needed). **Marketing version**
can stay `1.0.0` — no app is public in a store yet. Run builds **one at a time** (parallel iOS builds
fill disk and memory).

| App | iOS bundle id | iOS (TestFlight) | Android (App Bundle) |
|---|---|---|---|
| CRM | `com.protoolbag.crm` | `./scripts/build-testflight.sh crm <ISSUER_ID> 2026111801` | `./scripts/build-release-android.sh crm 2026111801` |
| FixFlow | `com.protoolbag.fixflow` | `./scripts/build-testflight.sh fixflow <ISSUER_ID> 2026111801` | `./scripts/build-release-android.sh fixflow 2026111801` |
| PHR | `com.protoolbag.phr` | `./scripts/build-testflight.sh phr <ISSUER_ID> 2026111801` | `./scripts/build-release-android.sh phr 2026111801` |
| PMS | `com.protoolbag.pms` | `./scripts/build-testflight.sh pms <ISSUER_ID> 2026111801` | `./scripts/build-release-android.sh pms 2026111801` |
| PPM | `com.protoolbag.ppm` | `./scripts/build-testflight.sh ppm <ISSUER_ID> 2026111801` | `./scripts/build-release-android.sh ppm 2026111801` |
| PEM | `com.protoolbag.pem` | not accepted by the script on this branch (PEM iOS project not ready); branch `lane/mobile-store-release` adds it | `./scripts/build-release-android.sh pem 2026111801` |

Prerequisites are unchanged — see `docs/testflight-release.md` (Xcode signed in on team
`283AHKB4WM`, App Store Connect record per bundle id, `.secrets/AuthKey_<id>.p8`, issuer id) and
`docs/store/STORE-READINESS-2026-11.md`. Android release signing still uses the debug key until a
real upload key is configured; Android application ids are still the template names (owner
decision pending, see store readiness §1).

## On a device after installing the new build

Do this for each app (TestFlight internal build or a sideloaded release build):

1. **Sign in** with a test user of that product. Expected: home / shell loads, no "unauthorized" or
   endless spinner. (A legacy-key build fails right here.)
2. **A list**: open the app's main list (CRM leads or deals, FixFlow tickets, PEM sites / meters,
   PHR staff or leave requests, PMS sites or active alarms, PPM projects / tasks). Expected: rows,
   not an empty state with an error.
3. **A form submit / write**: CRM — create a lead or run lead → deal convert (Edge Function
   `form-submit`); FixFlow — change a ticket status (`status-transition`); PHR — clock in / out
   (`capture-weather` runs in the background); PMS — acknowledge an alarm; PPM — update a task;
   PEM is read-only (open a chart instead). Expected: success toast, the change visible after
   refresh.
4. **Push registration (iOS)**: allow notifications when asked. Expected: a row for the device in
   `user_devices` for that user (PM can check read-only). Android push: code ready, Firebase config pending (`docs/push/ANDROID-FCM.md`), so no Android row yet.
5. **Sign out and back in** once (checks the auth endpoints with the new key).

## After the new builds are out

- Optional: set `platform_app_configs.min_mobile_app_version` per platform only when a **higher
  marketing version** than every old build ships (the gate compares `x.y.z`, not the build number).
  It cannot help builds that carry the legacy key — they cannot read it.
- PM: the legacy-key monitor query (runbook `SUPABASE-API-KEY-MIGRATION.md` §10.10) should show no
  `Dart` / `okhttp` user agent once the old builds are replaced.
- Tell testers: the previous build will not sign in any more; install the update.
