# Store readiness — six mobile apps (2026-11-13)

Scope: `example_pms`, `example_crm`, `example_phr`, `example_ppm`, `example_fixflow`, `example_pem`
on branch `lane/store-prep`. Everything here was read from the repository and from the live
database (SELECT only). **Nothing was built, signed, uploaded or submitted in this lane**; whatever
needs a build or a device is marked **to verify**. Store rules are quoted only where they are
certain; the rest is marked **to verify** and must be checked in the consoles on the day of
submission.

Related files

- Per-app submission packs (listing tr / en, privacy answers, review notes, screenshot plan): [`listings/<app>/`](listings/) — `listing.md`, `privacy.md`, `review-notes.md`, `screenshots.md` (2026-12-02)
- Deep-link association files (templates with placeholders): FixFlow and CRM in
  [`../release/app-links/`](../release/app-links/) (2026-12-03), the other four hosts in [`well-known/`](well-known/)
- Launch readiness of FixFlow and CRM (2026-12-03): [section 15](#15-launch-readiness--fixflow-and-crm-2026-12-03-lane-mobile-launch-1203)
- New UI keywords (not applied): [`../proposed-sql/20261113_mobile_store_prep_keywords.sql`](../proposed-sql/20261113_mobile_store_prep_keywords.sql)
- TestFlight upload procedure (existing): [`../testflight-release.md`](../testflight-release.md)

---

> **Newest state: [section 16](#16-state-on-2026-12-26) (2026-12-26).** Where it and an earlier section disagree, it is the newer one.

## 1. Verdict

**None of the six apps can be submitted today.** Three blockers apply to all of them, and they are
not repository work:

| # | Blocker (all apps) | Why it blocks | Who |
|---|---|---|---|
| B1 | **No account-deletion path yet.** *Update 2026-11-14 (lane `mobile-followups`):* all six apps now have Settings → **Delete my account**, which explains what happens and opens `https://app.<code>.protoolbag.com/legal/account-deletion`. The requirement is met **once that public web page is live** (the web side is building the request flow, design `docs/compliance/ACCOUNT-DELETION-DESIGN.md`). Until then the link leads nowhere useful. | Apple 5.1.1(v) and Google Play's account-deletion policy require a way to delete the account for apps with accounts; Play also asks for a deletion **web URL** in the Data safety form. Accounts here are provisioned by the customer's administrator, but the app also completes sign-up (invite → set password) and has an access-request form, so neither store can be assumed to waive it. | Owner: product decision + a server-side request flow + an in-app entry and a public web page |
| B2 | **Android release signing uses the debug key** (`signingConfig = signingConfigs.getByName("debug")` in all six `build.gradle.kts`). | Play rejects debug-signed bundles. | Owner: upload keystore + `key.properties` (git-ignored) + Play App Signing |
| B3 | **No reviewer access.** Sign-in is invite-only; a reviewer cannot get in without credentials and a tenant with data. | Both stores reject apps they cannot sign in to. | Owner: demo tenant + accounts (see §9) |

App-specific blockers and open risks are in §2 and §10. What was fixed in the repository is in §11.

---

## 2. Readiness table

Legend: ✅ in place · 🔧 fixed in this lane (commit in §11) · ⚠️ gap, not a hard blocker · ⛔ blocker ·
❓ to verify (needs a build, a device or a console).

### 2.1 Identity and versions

| | PMS | CRM | PHR | PPM | FixFlow | PEM |
|---|---|---|---|---|---|---|
| iOS bundle id | `com.protoolbag.pms` | `com.protoolbag.crm` | `com.protoolbag.phr` | `com.protoolbag.ppm` | `com.protoolbag.fixflow` | `com.protoolbag.pem` |
| Android applicationId | `com.protoolbag.pms.protoolbag_pms` ⚠️ | `com.protoolbag.protoolbag_crm` ⚠️ | `com.protoolbag.example_phr` ⚠️ | `com.protoolbag.protoolbag_ppm` ⚠️ | `com.protoolbag.protoolbag_fixflow` ⚠️ | `com.protoolbag.protoolbag_pem` ⚠️ |
| Display name (both stores) | Protoolbag PMS 🔧 | Protoolbag CRM 🔧 (Android) | Protoolbag HR 🔧 (Android) | Protoolbag PM 🔧 (Android) | Protoolbag FixFlow ✅ | Protoolbag PEM ✅ |
| Version / build | `1.0.0+1` | `1.0.0+1` | `1.0.0+1` | `1.0.0+1` | `1.0.0+1` | `1.0.0+1` |
| iOS development team in project | `283AHKB4WM` | `283AHKB4WM` | `283AHKB4WM` | `283AHKB4WM` | `283AHKB4WM` | `5F37BRKPX9` ⚠️ different |
| `ios/ExportOptions.plist` | ✅ | ✅ | ✅ | ✅ | ✅ | ⛔ missing |
| `ios/Podfile.lock` committed | ✅ | ✅ | ✅ | ✅ | ⚠️ none | ⚠️ none |

- **Android application ids are the project template names** and differ from the iOS bundle ids
  (`example_phr` in particular). An applicationId is permanent once an app is published. Recommended
  before the first upload: `com.protoolbag.<code>` like iOS. Not changed here: it is an identity
  decision, and the Play listing, `assetlinks.json` and any future push configuration all hang on it.
- **Version scheme** (already implemented): the marketing version comes from each app's
  `pubspec.yaml` (`version: X.Y.Z+N` → iOS `CFBundleShortVersionString` / `CFBundleVersion`, Android
  `versionName` / `versionCode`). The build number must increase with every upload of the same
  version; both release scripts take it as an argument. Proposal: first submission `1.0.0`, build
  numbers counted per app from 1 (TestFlight) and never reused; a shared-core change that ships in
  all apps bumps the patch version of all six together.
- The Settings screen showed a hardcoded "1.0.0 (Build 1)"; it now shows the installed version 🔧.

### 2.2 SDK levels

| | PMS | CRM | PHR | PPM | FixFlow | PEM |
|---|---|---|---|---|---|---|
| Android minSdk / targetSdk / compileSdk | 24 / 36 / 36 | 24 / 36 / 36 | 24 / 36 / 36 | 24 / 36 / 36 | 24 / 36 / 36 | 24 / 36 / 36 |
| iOS deployment target (Xcode project) | 15.5 | 15.5 | 15.5 | 15.5 | 15.5 | 15.5 |
| Device families (iOS) | iPhone + iPad | iPhone + iPad | iPhone + iPad | iPhone + iPad | iPhone + iPad | iPhone + iPad |

- Android values are the toolchain defaults of the installed SDK (`flutter.minSdkVersion` = 24,
  `targetSdkVersion` = 36, `compileSdkVersion` = 36; Java 17). Google Play requires new apps and
  updates to target a recent API level (API 35 since 31 Aug 2025); 36 satisfies that. The exact level
  required on the submission date: **to verify** in Play Console.
- **iOS deployment target: resolved 2026-12-03.** All projects and Podfiles are at 15.5, the
  minimum of the ML Kit 9.0.0 pods (`google_mlkit_text_recognition` 0.17.1,
  `google_mlkit_barcode_scanning` 0.16.1, `google_mlkit_commons` 0.13.0); an unsigned PMS Release
  device build links with `minos 15.5` (see `docs/release/XCODE-CLOUD.md`, "Test eylemi"). The
  text below is the earlier finding, kept for history: four projects said 13.0. The ML Kit pods in the committed
  `Podfile.lock` (GoogleMLKit 6.0.0, pulled in by the text-recognition and barcode plugins of the
  shared core) state a higher minimum iOS version than 13.0. The lock files exist, so `pod install`
  succeeded at some point, but no iOS build was run here. If the archive fails on the deployment
  target, raise it to the pods' minimum in the four projects (PPM and PEM already use 15.0).
- **16 KB memory pages (Android 15+), to verify:** Play requires it for apps targeting Android 15+.
  The toolchain's NDK (28.2) aligns the app's own libraries; the bundled ML Kit native libraries must
  be checked with the first AAB (Play Console flags it at upload).
- **iPad:** all six projects target iPhone and iPad and allow every iPad orientation. Apple will
  test on iPad and requires 13-inch iPad screenshots. Either run an iPad layout pass, or set the
  device family to iPhone only before the first submission (an owner decision; removing iPad
  support later is not allowed once published).
- Apple requires uploads to be built with a current Xcode / SDK; the machine has Xcode 26.6. The
  minimum accepted on the submission date: **to verify** in App Store Connect.

### 2.3 Icons and splash

| | PMS | CRM | PHR | PPM | FixFlow | PEM |
|---|---|---|---|---|---|---|
| iOS AppIcon set (16 files incl. 1024 px, no alpha) | ✅ | ✅ | ✅ | ✅ | ⚠️ identical to CRM | ✅ |
| Android launcher icons (5 densities) | 🔧 | 🔧 | 🔧 | 🔧 | 🔧 ⚠️ CRM artwork | 🔧 |
| Android adaptive icon (foreground / background) | ⏳ code ready, Firebase config pending | ⏳ | ⏳ | ⏳ | ⏳ | ⏳ |
| Play listing icon 512 px, feature graphic 1024×500 | ⛔ to produce | ⛔ | ⛔ | ⛔ | ⛔ | ⛔ |
| Launch screen | blank (template) ⚠️ | blank ⚠️ | blank ⚠️ | blank ⚠️ | blank ⚠️ | blank ⚠️ |

- All six Android apps shipped the **toolchain's default launcher icon**. They now use each app's
  own iOS brand icon, downscaled (no redraw) 🔧.
- **FixFlow has no icon of its own**: its iOS AppIcon set is byte-identical to CRM's. Design item.
- Launch screens are the empty template (white, 1×1 image on iOS; `launch_background.xml` on
  Android). Not a rejection reason; a branded launch screen is a design item.
- Store screenshots do not exist: iPhone 6.9-inch set (and 13-inch iPad if iPad stays), at least two
  phone screenshots for Play. They need a signed-in demo tenant (§9).

### 2.4 Permissions — declared vs. used

What the code really does (same shared core in every app):

| Capability | Used by | iOS | Android |
|---|---|---|---|
| Camera | profile photo; photo / document / barcode capture in forms (all apps); business-card scan (CRM); receipt scan (PHR); fault photos (FixFlow) | `NSCameraUsageDescription` ✅ (PEM 🔧 added) | none needed — the system camera is opened through an intent, the apps hold no `CAMERA` permission ✅ |
| Photo library | choose profile photo; attach pictures (all apps) | `NSPhotoLibraryUsageDescription` ✅ (PEM 🔧 added) | none needed (system picker) ✅ |
| Location, **while in use only** | Site map and nearby Sites (PMS); workplace clock-in / out (PHR); field-work start / end position and map (FixFlow); location field of forms and dashboard weather widget (all apps) | `NSLocationWhenInUseUsageDescription` ✅ (CRM, PPM, PEM 🔧 added) | `ACCESS_COARSE_LOCATION` + `ACCESS_FINE_LOCATION` 🔧 added in all six — none was declared, so every location request failed |
| Location in the background | **not used** — geofence attendance reads the position only while the app is open | no "Always" key, no `location` background mode ✅ | no `ACCESS_BACKGROUND_LOCATION` ✅ |
| Notifications | remote push on iOS (APNs); local notifications (clock-in / out) | runtime prompt; `remote-notification` background mode ✅ | `POST_NOTIFICATIONS` + `VIBRATE` (merged from the notifications plugin) ✅ |
| Biometrics | optional biometric sign-in | `NSFaceIDUsageDescription` ✅ | `USE_BIOMETRIC` (merged) ✅; `MainActivity` 🔧 now a `FlutterFragmentActivity` (required by the plugin — it could not work before) |
| Network | all traffic HTTPS | ATS on, no exceptions ✅ | `INTERNET`, `ACCESS_NETWORK_STATE`; cleartext disabled ✅ |
| Microphone, Bluetooth, contacts, calendar, tracking (IDFA) | **not used** | no keys ✅ | no permissions ✅ |

To verify on first upload: App Store Connect sometimes asks for `NSMicrophoneUsageDescription`
(the image-picker binary contains video capture) and `NSLocationAlwaysAndWhenInUseUsageDescription`
(the location plugin contains the "Always" request). Neither is used by the apps. If the upload
e-mail asks for them: for "Always", set the plugin's compile flag `BYPASS_PERMISSION_LOCATION_ALWAYS=1`
in the `Podfile` `post_install` block rather than adding a key for a permission the apps never
request.

#### Purpose strings (exact texts — now in `Info.plist` (en) and `Runner/{en,tr}.lproj/InfoPlist.strings`) 🔧

Face ID — all apps
- en: Face ID is used to sign you in quickly and securely.
- tr: Uygulamaya hızlı ve güvenli giriş için Face ID kullanılır.

| App | Key | English | Türkçe |
|---|---|---|---|
| PMS | Camera | The camera is used to scan barcodes and QR codes and to add photos to forms and to your profile. | Kamera; barkod ve QR kod okutmak, formlara ve profilinize fotoğraf eklemek için kullanılır. |
| PMS | Photos | Your photo library is used to choose a barcode or QR image and to attach pictures to forms and to your profile. | Fotoğraf arşiviniz; barkod veya QR görseli seçmek, formlara ve profilinize görsel eklemek için kullanılır. |
| PMS | Location | Your location is used to show where you are on the Site map, to find nearby Sites and to fill location fields in forms. | Konumunuz; Site haritasında bulunduğunuz yeri ve yakındaki Siteleri göstermek, formlardaki konum alanlarını doldurmak için kullanılır. |
| CRM | Camera | The camera is used to scan business cards and to add photos to records and to your profile. | Kamera; kartvizit taramak, kayıtlara ve profilinize fotoğraf eklemek için kullanılır. |
| CRM | Photos | Your photo library is used to choose a business card image and to attach pictures to records and to your profile. | Fotoğraf arşiviniz; kartvizit görseli seçmek, kayıtlara ve profilinize görsel eklemek için kullanılır. |
| CRM | Location | Your location is used to fill location fields in forms and to show local weather on your dashboard. | Konumunuz; formlardaki konum alanlarını doldurmak ve panonuzda yerel hava durumunu göstermek için kullanılır. |
| PHR | Camera | The camera is used to scan expense receipts and to add photos to forms and to your profile. | Kamera; masraf fişlerini taramak, formlara ve profilinize fotoğraf eklemek için kullanılır. |
| PHR | Photos | Your photo library is used to choose a receipt image and to attach pictures to forms and to your profile. | Fotoğraf arşiviniz; fiş görseli seçmek, formlara ve profilinize görsel eklemek için kullanılır. |
| PHR | Location | Your location is used while the app is open to confirm that you are at your workplace when you clock in or out, and to fill location fields in forms. | Konumunuz, uygulama açıkken giriş ve çıkış kaydınızda iş yerinde olduğunuzu doğrulamak ve formlardaki konum alanlarını doldurmak için kullanılır. |
| PPM | Camera | The camera is used to scan barcodes and QR codes and to add photos to tasks, forms and your profile. | Kamera; barkod ve QR kod okutmak, görevlere, formlara ve profilinize fotoğraf eklemek için kullanılır. |
| PPM | Photos | Your photo library is used to attach pictures to tasks and forms and to choose your profile photo. | Fotoğraf arşiviniz; görevlere ve formlara görsel eklemek, profil fotoğrafınızı seçmek için kullanılır. |
| PPM | Location | Your location is used to fill location fields in forms and to show local weather on your dashboard. | Konumunuz; formlardaki konum alanlarını doldurmak ve panonuzda yerel hava durumunu göstermek için kullanılır. |
| FixFlow | Camera | The camera is used to take photos of the fault and of the work done, and to scan barcodes and QR codes. | Kamera; arızanın ve yapılan işin fotoğrafını çekmek, barkod ve QR kod okutmak için kullanılır. |
| FixFlow | Photos | Your photo library is used to attach pictures to a request and to choose your profile photo. | Fotoğraf arşiviniz; talebe görsel eklemek ve profil fotoğrafınızı seçmek için kullanılır. |
| FixFlow | Location | Your location is used while the app is open to record where field work starts and ends, to show your position on the map and to fill location fields in forms. | Konumunuz, uygulama açıkken saha işinin başladığı ve bittiği yeri kaydetmek, haritada konumunuzu göstermek ve formlardaki konum alanlarını doldurmak için kullanılır. |
| PEM | Camera | The camera is used to add photos to forms and to your profile. | Kamera; formlara ve profilinize fotoğraf eklemek için kullanılır. |
| PEM | Photos | Your photo library is used to attach pictures to forms and to choose your profile photo. | Fotoğraf arşiviniz; formlara görsel eklemek ve profil fotoğrafınızı seçmek için kullanılır. |
| PEM | Location | Your location is used to fill location fields in forms and to show local weather on your dashboard. | Konumunuz; formlardaki konum alanlarını doldurmak ve panonuzda yerel hava durumunu göstermek için kullanılır. |

German and Italian users see the English prompt (`CFBundleLocalizations` lists en, tr, de, it; only
en and tr have an `InfoPlist.strings`). Adding `de.lproj` / `it.lproj` is a translation task.

### 2.5 Privacy, encryption, deep links, push

| | PMS | CRM | PHR | PPM | FixFlow | PEM |
|---|---|---|---|---|---|---|
| iOS privacy manifest (`PrivacyInfo.xcprivacy`) | ✅ | ✅ 🔧 location | ✅ | ✅ 🔧 location | ✅ 🔧 location | 🔧 added |
| `ITSAppUsesNonExemptEncryption = false` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Custom URL scheme (Microsoft connect return) | `ptbpms` 🔧 | `ptbcrm` ✅ | `ptbphr` 🔧 | `ptbppm` 🔧 | `ptbfixflow` ⏳ server allow-list updated on the web branch, not deployed | — |
| App / universal links declared in the app | — | `app.crm.protoolbag.com` | — | — | `app.fixflow.protoolbag.com` | `app.pem.protoolbag.com` |
| Association files served by the web host | n/a | ❓ to verify | n/a | n/a | ❓ | ❓ |
| iOS push (APNs, `aps-environment = production`) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Android remote push | ⚠️ none | ⚠️ none | ⚠️ none | ⚠️ none | ⚠️ none | ⚠️ none |
| Privacy policy reachable in the app | 🔧 | 🔧 | 🔧 | 🔧 | 🔧 | 🔧 |
| Account deletion (in-app entry → public web page) | 🔧 ⏳ page | 🔧 ⏳ page | 🔧 ⏳ page | 🔧 ⏳ page | 🔧 ⏳ page | 🔧 ⏳ page |

Details in §3–§8.

---

## 3. iOS privacy manifest and required-reason APIs

The app-level manifest of each app declares: **no tracking, no tracking domains**; collected data
(all linked to the user, purpose "app functionality" only): name, e-mail address, phone number, user
id, device id (APNs token), photos or videos, other user content, crash data, precise location;
PHR additionally "other financial info" (payslips). Required-reason API of the app's own code:
`UserDefaults` — `CA92.1` (the app reads and writes only its own preferences).
*Update 2026-12-03:* all six manifests also declare file timestamp, system boot time and disk space
and ML Kit's six data types (not linked), because ML Kit is in the app binary — §15.2, §15.6.

Third-party code in the binary (identical in all six apps; resolved versions from `pubspec.lock`):

| Plugin (iOS) | Ships its own privacy manifest | Note |
|---|---|---|
| app_links 6.4.1, connectivity_plus 7.3.1, file_picker 11.0.3, flutter_secure_storage 9.2.4, geocoding_ios 3.1.0, geolocator_apple 2.4.3, image_picker_ios 0.8.13+15, local_auth_darwin 1.6.1, package_info_plus 9.0.1, sqflite_darwin 2.4.6, url_launcher_ios 6.4.2 | yes | — |
| flutter_local_notifications 18.0.1, shared_preferences_foundation 2.6.2 | yes — `UserDefaults` | merged into the app's privacy report by Xcode |
| google_mlkit_commons 0.8.1, google_mlkit_text_recognition 0.13.1, google_mlkit_barcode_scanning 0.12.1 | **no** (the wrapper plugins) | the underlying Google ML Kit pods carry Google's own manifests — **to verify** in the archive's privacy report (Xcode → Organizer → Generate Privacy Report) |
| image_cropper 12.2.1, path_provider_foundation 2.6.0 | **no** | to verify in the same report; path_provider reads no required-reason API in the app's use |

What to do with the first archive: generate the privacy report, confirm that every required-reason
API listed has a reason, and that no SDK from Apple's "commonly used SDKs" list is present without a
manifest and signature. This cannot be checked without a build.

No analytics SDK, no advertising SDK, no crash-reporting SDK is linked. Client errors go to the
product's own back end (`log-client-error`), release builds only.

---

## 4. Privacy answers for the two store forms

Derived from what the code collects and sends. The answers are the same for all six apps except
where a row names an app. "Shared" means sent to a party other than the product's own back end.

Where data goes

| Destination | What | When |
|---|---|---|
| Product back end (same Supabase project as the web app, EU region) | everything in the table below | signed-in use |
| Apple Push Notification service | device push token (iOS) | after the user allows notifications |
| Open-Meteo (weather API, no account, no key) | latitude / longitude of the dashboard weather widget — the configured place, or the device position if the user allowed location | when a dashboard with the weather widget is shown |
| Map tile servers (CARTO basemaps; Esri World Imagery for satellite view) | the map tiles requested, i.e. the area being viewed, and the device's IP address | when a map is shown (PMS, PHR clock-in map, FixFlow) |
| Microsoft Graph, through the product's server-side proxy | the user's own Microsoft 365 mail / files / calendar / Teams / Planner calls | only after the user connects a Microsoft account |
| Language-model providers, through the product's server | the text the user sends to the AI assistant and the record context the server adds | when the user uses the AI assistant |
| On-device only | text recognition and barcode reading (ML Kit runs on the device; images are not uploaded for recognition) | scanning |

Collected data

| Data | Collected | Purpose | Linked to user | Optional | App Store label | Play Data safety type |
|---|---|---|---|---|---|---|
| Name | yes | app functionality, account management | yes | no | Contact Info → Name | Personal info → Name |
| E-mail address | yes (sign-in) | app functionality, account management | yes | no | Contact Info → Email Address | Personal info → Email address |
| Phone number | yes, if entered in the profile | app functionality | yes | yes | Contact Info → Phone Number | Personal info → Phone number |
| User id | yes | app functionality | yes | no | Identifiers → User ID | Personal info → User IDs |
| Device push token | iOS only | app functionality (notifications) | yes | yes (permission) | Identifiers → Device ID | Device or other IDs (Android: collected once Firebase config is live — code ready, config pending; declare it at that release) |
| Precise location | yes, while in use | app functionality | yes | yes (permission) | Location → Precise Location | Location → Precise location |
| Photos | yes (profile photo, attachments, scanned documents) | app functionality | yes | yes | User Content → Photos or Videos | Photos and videos → Photos |
| Files and documents | yes (attachments) | app functionality | yes | yes | User Content → Other User Content | Files and docs |
| Records, comments, form entries, AI assistant messages | yes | app functionality | yes | — | User Content → Other User Content | App activity → Other user-generated content |
| Customer / contact records entered by the user (CRM) | yes | app functionality | yes | — | Contacts (business contacts typed or scanned by the user — the device address book is **not** read) → **to verify** whether Apple's "Contacts" type applies; declare it if in doubt | Personal info → Other info |
| Employment and payroll data (PHR: payslips, leave, attendance; national id / IBAN only shown, never typed in the app) | yes (displayed and stored by the employer's HR) | app functionality | yes | no | Financial Info → Other Financial Info; Sensitive Info **to verify** | Financial info → Other financial info |
| Health data (PHR: blood type field on the personal profile, shown to the person and to authorised HR) | displayed, not entered in the app | app functionality | yes | — | Health & Fitness → Health **to verify with the DPO** | Health info **to verify** |
| Crash / error diagnostics (message, stack trace, app version, platform code) | yes, release builds | app functionality (diagnostics) | yes | no | Diagnostics → Crash Data | App info and performance → Crash logs, Diagnostics |
| Usage analytics, advertising data, tracking, purchases, browsing / search history, audio, device contacts, calendar | **no** | — | — | — | not collected | not collected |

Form-level answers

- **Tracking (Apple):** No. No data is used to track the user across apps or websites of other
  companies; no advertising identifier is read.
- **Is data encrypted in transit (Play)?** Yes — HTTPS only (ATS without exceptions; Android cleartext
  disabled).
- **Can users request deletion (Play)?** Today: **no self-service path** → blocker B1. The form
  cannot be completed truthfully until a deletion URL exists.
- **Is data shared with third parties (Play)?** Location coordinates with the weather provider and
  viewed-area requests with the map tile providers are transfers to third parties; whether Play's
  "service provider" exemption covers them, and how the AI assistant's language-model providers are
  to be declared, is a legal classification: **to verify with the DPO**. Apple (guideline 5.1.2)
  expects the user to be told, and to agree, before personal data is sent to a third-party AI
  service: the AI assistant needs a disclosure / consent step, or must be switched off in the store
  builds — **owner decision**.
- **Independent security review (Play):** no.
- **Children / target audience:** business users only; not directed at children. Age rating
  questionnaire: no objectionable content, no user-generated content shown to the public.

---

## 5. Export compliance

`ITSAppUsesNonExemptEncryption = false` in all six `Info.plist` files. That is correct as long as
the apps use only the operating system's cryptography and standard protocols: HTTPS / TLS through
the system stack, Keychain / Keystore storage, the system's biometric API. No proprietary or
non-standard cryptographic algorithm is implemented or bundled. Review the answer if a custom
cryptographic library is ever added.

---

## 6. Deep links

### 6.1 What is configured

| Kind | Apps | Configuration |
|---|---|---|
| Custom scheme `<scheme>://oauth-callback` (return of the Microsoft connect flow) | CRM `ptbcrm`, FixFlow `ptbfixflow`, PMS `ptbpms` 🔧, PHR `ptbphr` 🔧, PPM `ptbppm` 🔧 | Android intent filter, iOS `CFBundleURLTypes`, `CoreConfig.appUrlScheme`; PMS / PHR / PPM: an OAuth-only link listener (2026-11-14) |
| https links `https://app.<code>.protoolbag.com/<path>` | CRM, FixFlow, PEM | Android `autoVerify` intent filter for the whole host; iOS `applinks:` entitlement |
| none | PEM (scheme) | PEM has no Microsoft connect flow in the app |

### 6.2 Files the web hosts must serve

Templates with placeholders are in [`well-known/`](well-known/) (FixFlow and CRM: moved to
[`../release/app-links/`](../release/app-links/) on 2026-12-03) — one folder per host, see its
README for the placeholders (Play app-signing SHA-256 fingerprint, Apple team id) and the serving
rules. Whether the hosts already serve them: **to verify** (`curl -I
https://app.crm.protoolbag.com/.well-known/assetlinks.json` must return 200 and JSON, not the web
app's `index.html`).

### 6.3 Findings

- *Update 2026-11-14:* `ptbfixflow:` is in `MOBILE_SCHEMES` on the web branch (not deployed yet);
  the app side is unchanged and covered by a test (`oauth_complete` and `admin_consent_required`
  returns). PHR, PMS and PPM now register their schemes (`ptbphr`, `ptbpms`, `ptbppm`) — custom
  schemes need no entitlement or signing identity — so Microsoft can be connected from them; to
  verify on a device.
- *(2026-11-13)* **The server does not accept FixFlow's scheme.** `oauth-start` / `oauth-callback` only return to
  `ptbcrm:`, `ptbphr:`, `ptbpms:`, `ptbppm:`, `ptbmobile:` (`MOBILE_SCHEMES` in
  `supabase/functions/_shared/oauth-flow.ts`). FixFlow sends `ptbfixflow://oauth-callback`, which is
  replaced by the web fallback page: the Microsoft connect flow started in the FixFlow app ends on
  the PMS web site and never returns to the app. **Web-side change:** add `ptbfixflow:` to the list
  (and `ptbpem:` if PEM is to offer the flow).
- **PHR, PMS and PPM have a server-side scheme but none in the app**, and do not start the link
  listener; Microsoft cannot be connected from these apps (the screens now say "connect on the web"
  instead of a generic failure). The connection made on the web is used by the app.
- **A verified https association claims the whole host.** Every link to the web app then opens the
  mobile app — including invitation and password-reset e-mails (`/auth/…`) and pages that only exist
  on the web. Before this lane such a link did nothing at all inside the app. It now opens a screen
  that says the page is in the web app, with **Open on the web** 🔧. The iOS template excludes the
  web-only paths so those links stay in the browser; on Android the equivalent is to narrow the
  intent filter to the paths the app handles (not done — it needs the list of paths per app and a
  device test).

---

## 7. Push

- **iOS:** direct APNs, no intermediary SDK. `AppDelegate` registers on request from the shell,
  the token is stored in `user_devices`, the server sends. Entitlement `aps-environment =
  production`, background mode `remote-notification`. Owner side: an APNs auth key (`.p8`) in the
  server's secrets and the Push Notifications capability on each App ID. End-to-end delivery:
  **to verify on a device**.
- **Android:** FCM registration is implemented (`FcmRegistrar`, see `docs/push/ANDROID-FCM.md`): code
  ready, **Firebase project / `google-services.json` pending on the owner side**. Without the config the
  app builds and runs and Android push stays off (no token produced). Once configured, the Android
  Data safety form must declare the push token (Device or other IDs) and the server lane must send via
  FCM v1. Sign-out deactivates the device row on both platforms.
- A notification tap while the app is not running does not route to the target screen yet (known
  gap in the roadmap).

---

## 8. Account deletion (blocker B1)

- **In the apps (2026-11-14):** Settings → Data management → **Delete my account** (all six apps,
  shared core Settings screen). A dialog explains in two sentences what happens and **Continue on
  the web** opens `https://app.<code>.protoolbag.com/legal/account-deletion` (same per-app host as
  the privacy-policy / terms links). It does not call any endpoint, so it works whatever the server
  flow becomes. **The store requirement is met once that web page is live** — check the six URLs
  return the page (not the web app's login) before submission, and give the same URL in Play's
  Data safety form. iOS keeps `/legal/*` in the browser (excluded in the association template);
  on Android the page opens in a Custom Tab — **to verify on a device** that a verified app link
  does not pull it back into the app.
- *(2026-11-13)* In the apps: none. Settings has sign-out only. PHR's "My data" screen is a
  read-only overview of processed categories and consents.
- **On the web:** none for the signed-in user. The web has `remove-user` (a tenant administrator
  removes a member) and `tenant-erasure` (operator console).
- **What both stores need:** an entry in the app (Settings → Account → "Delete my account" or
  "Request account deletion") that either deletes or files a request, and a public web page that
  explains how to request deletion without the app (Play's Data safety form asks for its URL).
- **Minimum that fits the product** (accounts belong to the customer organisation): a "request
  account deletion" action that records the request, notifies the tenant administrator and the
  operator, and is fulfilled with the existing `remove-user` path within a stated period; plus a
  public page on the website describing the same. This needs a server-side function, a decision on
  retention of business records the person created, and legal wording — **owner decision; not
  started**.

---

## 9. Reviewer access (blocker B3)

Reviewers of both stores sign in with credentials entered in the console. No account was created in
this lane.

| Need | Recommendation |
|---|---|
| Tenant | One dedicated demo tenant with seeded, clearly fictitious data and a licence for all six platforms (the apps show a licence screen when the tenant does not own the platform). Not the internal tenant. |
| Role | `ROLE_USER`. Most menu rows of every platform are open to it (live `platform_menu_items`: 32–81 open rows per platform, 5–11 admin-only). An administrator account is not needed and would show configuration menus that mostly point at the web. |
| Second factor | Since 2026-11-14 the apps follow `fn_my_mfa_requirement` like the web: **administrators (rbac `admin` / `super_admin`, platform operators) always need a second factor**, everyone else only when the tenant's `mfa_policy` asks for it. So the reviewer account must be a plain user (`ROLE_USER`, no admin rbac role) in a tenant whose `mfa_policy` is absent, `off`, `optional` or `admins_only` — a reviewer cannot receive a mailed code or hold an authenticator. |
| Consent gate | Accept the KVKK / terms consent for the account beforehand, or leave it so the reviewer sees and accepts it — decide and say so in the review notes. |
| Data per app | PMS: a few Sites with controllers, variables and some active and historical alarms. CRM: Firma, kişi, Potansiyel, Fırsat on the Satış Hattı, a few activities. PHR: a staff record for the reviewer with leave balance, payslips, attendance, one pending approval, a geofence. PPM: a project with a board, backlog, sprint and work logs. FixFlow: a few Talep in different states, one assigned to the reviewer. PEM: meters with consumption history and alarms. |
| Things a reviewer cannot do | Microsoft 365 connection (needs their own Microsoft account — say in the notes that it is optional); workplace clock-in (needs to be inside the geofence — give the demo geofence a very large radius or describe it in the notes); biometric sign-in on their device works without preparation. |
| Review notes | State that accounts are created by the customer's administrator (no self-registration), give the credentials, say which features need hardware or a third-party account, and where account deletion is (Settings → Delete my account → web page). |

---

## 10. Per-app checklists

Common to all six — **owner steps**

- [ ] B1 account deletion: decision, server flow, in-app entry, public web page.
- [ ] B2 Android signing: create the upload keystore, add `android/key.properties` (git-ignored) and
      a `release` signing config that reads it; enrol in Play App Signing; record the app-signing
      SHA-256 for `assetlinks.json`.
- [ ] B3 reviewer tenant and accounts (§9).
- [ ] Decide the Android application ids (`com.protoolbag.<code>` recommended) **before** the first
      upload.
- [ ] Decide iPad support (layout pass + iPad screenshots, or iPhone only).
- [ ] App Store Connect: create the six app records (bundle ids above), enable Push Notifications
      and — where declared — Associated Domains on each App ID; APNs key on the server.
- [ ] Play Console: create the six apps; target audience, content rating, Data safety (§4), privacy
      policy URL, app access (credentials), ads declaration = no. Developer account type and any
      closed-testing prerequisite for a new account: **to verify**.
- [ ] Privacy policy URL and support URL for the listings (public pages; the app links to
      `https://app.<code>.protoolbag.com/legal/privacy-policy` and `/legal/terms-of-service` — to
      verify that these open without sign-in on every host).
- [ ] AI assistant: disclosure / consent before sending data to a third-party model provider, or
      disable it in the store builds (§4).
- [ ] DPO review of §4 (health and financial data types, third-party transfers).
- [ ] Icons: Play 512 px icon, feature graphic, adaptive icon layers; screenshots for both stores.
- [ ] Apply the proposed keywords on the web side
      (`docs/proposed-sql/20261113_mobile_store_prep_keywords.sql`).
- [ ] First archive of each app: privacy report (§3), 16 KB check on the AAB, purpose-string
      e-mail from App Store Connect, biometric prompt on Android 7 / 8 (the window theme is still a
      platform theme; the biometric dialog on API 24–27 expects an AppCompat theme — to verify).
- [ ] Serve the association files (§6.2) for the hosts whose apps declare the domain.

Common — **done in this lane** (§11): display names, purpose strings en / tr with the missing keys,
PEM privacy manifest, precise-location declaration, Android location permissions, Android
`FlutterFragmentActivity`, Android brand icons, privacy-policy and terms links and real version in
Settings, release scripts for FixFlow / PEM, association-file templates, listing drafts.

### PMS — Protoolbag PMS
- Owner: common list. Association files only matter if the app is to declare
  `app.pms.protoolbag.com` (it does not today).
- Open: no Microsoft connect from the app (connect on the web); iOS deployment target 13.0 vs. ML Kit
  pods (to verify).
- Done: iOS display name "Protoolbag Pms" → "Protoolbag PMS"; Android label; Site and provider
  screens no longer show "0 active alarms" when the alarm read failed.

### CRM — Protoolbag CRM
- Owner: common list; serve `assetlinks.json` and the association file on `app.crm.protoolbag.com`.
- Open: iOS deployment target 13.0 (to verify); `CFBundleURLName` still reads
  `com.protoolbag.exampleCrm.oauth` (cosmetic, not shown to users).
- Done: Android label; location purpose string; Microsoft states (declined consent, administrator
  approval, missing permission, throttling) instead of empty lists.

### PHR — Protoolbag HR
- Owner: common list. The Android application id `com.protoolbag.example_phr` is the one most in
  need of renaming. DPO: payroll and special-category data in the labels (§4).
- Open: geofence clock-in is foreground only — say so in the review notes; reviewers cannot be
  inside the geofence.
- Done: Android label; clean "no access" states for the narrowed manager scope.

### PPM — Protoolbag PM
- Owner: common list.
- Open: no Microsoft connect from the app although the Planner link card is shown on projects
  (it works with a connection made on the web).
- Done: Android label; location purpose string; Planner plan list shows why it could not be read.

### FixFlow — Protoolbag FixFlow
- Owner: common list; **own app icon** (it uses CRM's); serve the association files on
  `app.fixflow.protoolbag.com`; no `Podfile.lock` committed — the first `pod install` decides the
  pod versions (commit the lock afterwards).
- ⛔ Web-side: add `ptbfixflow:` to the server's allowed return schemes, otherwise Microsoft connect
  from this app cannot return (§6.3).
- Done: release scripts accept `fixflow`; location purpose string covers field-work positions;
  precise location declared in the privacy manifest.

### PEM — Protoolbag PEM
- ⛔ **iOS project is not release-ready**: no `ios/ExportOptions.plist`; `DEVELOPMENT_TEAM` is
  `5F37BRKPX9`, the other five use `283AHKB4WM`; no `Podfile.lock`. PEM's project is the only one
  set up for Swift packages, and package resolution fails today: *"image_cropper 12.2.1 depends on
  TOCropViewController 3.1.2..<4.0.0 and DKImagePickerController (file picker) depends on
  TOCropViewController 2.6.0..<3.0.0"* (reported by `xcodebuild -list`, which only reads the
  project). Options: turn Swift package integration off for this app (`flutter: config:
  enable-swift-package-manager: false` in its `pubspec.yaml`) so it uses CocoaPods like the other
  five, or align the two plugins. **To verify with a build; owner decides the team.**
- Owner: common list; serve the association files on `app.pem.protoolbag.com`.
- Done: privacy manifest; camera / photo / location purpose strings (the profile photo picker would
  have crashed without them); the web-only setup wizard is hidden from the mobile menu; alarm
  priorities with `active IS NULL` are no longer dropped.

---

## 11. What was changed in the repository for store readiness

| Commit subject | Effect |
|---|---|
| `fix(ios): privacy manifests — add PEM's, declare precise location where it is collected` | PEM manifest; location declared for CRM, PPM, FixFlow, PEM |
| `fix(apps): store display names — Android labels and the PMS iOS name` | names as in §2.1 |
| `fix(ios): permission purpose strings in English and Turkish, missing keys added` | §2.4 texts, `InfoPlist.strings`, `CFBundleLocalizations` |
| `fix(android): declare foreground location permission in the six apps` | location works on Android |
| `fix(android): MainActivity extends FlutterFragmentActivity (biometric sign-in)` | biometric sign-in can work on Android |
| `fix(android): launcher icons use each app's brand icon instead of the Flutter default` | brand icons in five densities |
| `chore(scripts): release scripts accept FixFlow (and PEM on Android)` | build scripts cover all apps that can be built |
| `feat(settings): privacy policy and terms links, real app version, translated section titles` | policy reachable in the app; no hardcoded version |
| *2026-11-14, lane `mobile-followups`:* | |
| `feat(auth): second factor follows fn_my_mfa_requirement — administrators always` | same second-factor rule as the web; retry state instead of a silent pass |
| `feat(settings): "Delete my account" entry opening the app's public deletion page` | B1 in-app part |
| `fix(load-states): …` (two commits) | failed reads show "could not load" / "no access", not an empty list |
| `feat(i18n): dates and numbers follow the UI language; shared screens' Turkish texts become keywords` | §12 languages |
| `feat(deeplink): PHR, PMS and PPM return from the Microsoft connect flow` | §6 |

| *2026-11-16, lane `mobile-wave4`:* | |
| `fix(pdks): locked payroll months, reopen with a reason, honest punch results` | PHR attendance follows the 2026-11-13 lock rules |
| `feat(phr): admin leave list shows who entered a request on behalf` | |
| `feat(settings): notification preferences per category and channel` | the settings switch that changed nothing is gone |
| `fix(ppm): Edge Function refusals say "no permission"; Planner skipped items shown` | |
| `feat(i18n): bug reports, notification centre, integrations, menu editor and modules use keywords` | Turkish-literal ratchet 152 → 108 |

None of these was build-verified (no builds in this lane). Static checks that were run:
`plutil -lint` on every changed plist, strings file and Xcode project; `xmllint` on the manifests;
`xcodebuild -list` on the PMS and CRM projects; `flutter analyze` and `flutter test` for the Dart
side.

---

## 12. Other findings that affect a store release

- **Languages — update 2026-11-14.** Dates and numbers now follow the UI language everywhere the
  8 fixed-locale files did (English uses `en_GB`, as on the web). The most visible shared screens
  (main shell, profile, My Space, lock screen, notifications, comments, search, announcements,
  clock-in / work-session / map cards, work inbox) use keywords. A ratchet test counts the
  remaining literals with Turkish letters in `lib/src/presentation`: **225 in 37 files** (mostly
  administrator screens, dashboard widgets, form fields); per-app screens (CRM / PPM / PHR helpers
  `crmT` / `ppmT` / `essT`) still carry Turkish fallbacks behind keys. 124 keys are proposed in
  `docs/proposed-sql/20261114_mobile_followups_keywords.sql`.
- *(2026-11-13)* **Languages.** The stores will list English, Turkish, German and Italian. About 100 visible texts
  in the shared screens are still literal Turkish (counted with a pattern search; the real number is
  higher because many texts use a Turkish fallback when a keyword is missing), and 8 source files
  format dates or numbers with a fixed Turkish locale (`formatters.dart`, `date_extensions.dart`,
  `dyn_widget_helpers.dart`, `core_initializer.dart`, `mobile_menu_service.dart`,
  `login_screen.dart`, CRM `crm_record.dart`, PHR `ess_common.dart`). A reviewer using the English
  listing will meet Turkish screens. Either list only Turkish for the first release, or finish the
  keyword pass first.
- **Second factor for administrators — done 2026-11-14.** The apps call `fn_my_mfa_requirement`
  at sign-in and on cold start: administrators always need a second factor (enrolment if they have
  none), and an administrator whose requirement cannot be read sees a retry / sign-out state.
  Live data on 2026-11-14 (counts only): no tenant has an `mfa_policy` row; 7 privileged accounts
  exist, 6 active — 5 already have a factor (they will be asked for the code at their next mobile
  sign-in) and 1 has none (enrolment at the next mobile sign-in). Nobody else is affected.
- **Help.** Settings → Help and support still says "coming soon"; both listings need a support URL.
- **`.env` is bundled as an asset** (Supabase URL and publishable key, by design). Nothing secret
  may ever be put in that file — it ships inside the app.

---

## 13. Recommended release order

Order by how complete the app is on the phone, how little it depends on unfinished items, and how
much review risk it carries.

1. **FixFlow** and **CRM** first, together — they are the two apps of the controlled pilot, have
   the most complete mobile surface and already carry deep-link configuration. FixFlow needs its own
   icon and the server-side scheme fix; CRM needs nothing app-specific.
2. **PMS** — complete monitoring surface; no deep-link work; the alarm screens were hardened here.
3. **PPM** — smaller surface (board, backlog, sprints, work logs, my work); low review risk.
4. **PHR** — last of the five that build today: it handles payroll and special-category data, so
   the privacy labels need the DPO's sign-off, and geofence clock-in needs the most explanation to
   reviewers.
5. **PEM** — after its iOS project is made buildable (team, export options, package resolution).

Before any of them: B1, B2, B3. A sensible first step that needs none of the three is an **internal
TestFlight build** of FixFlow and CRM (internal testers do not go through App Review) to verify the
items marked "to verify" on a device, followed by a Play internal-testing track once the upload key
exists.

---

## 14. Submission pack status (2026-12-02, lane `mobile-store-1202`)

Text side prepared for all six apps in `listings/<app>/`. Nothing was entered in a console, built or
uploaded. Re-verified in this lane: all six `Info.plist` files carry the four purpose strings
(camera, photo library, location when in use, Face ID) non-empty, with English in `Info.plist` and
English + Turkish in `Runner/{en,tr}.lproj/InfoPlist.strings` (4 keys each, none empty) — **no gaps, no
Info.plist change needed**. No microphone, contacts, Bluetooth, background-location or tracking keys.
Android manifests declare `INTERNET`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION`; the notification
and biometric plugins merge in `POST_NOTIFICATIONS`, `VIBRATE`, `USE_BIOMETRIC`, `ACCESS_NETWORK_STATE`
(read the merged manifest of the first AAB to confirm the final list: **to verify**). No `CAMERA`
permission is needed (system camera intent).

Changes since section 1 was written (from the repository, 2026-12-02)
- **B2 (signing):** release signing now reads `android/key.properties` and fails clearly when it is
  missing (commit `844bb88`, `docs/security/RELEASE-SIGNING.md`). Remaining owner step: create the upload
  keystore and enrol in Play App Signing.
- **B1 (deletion):** the in-app entry exists; the public page `/legal/account-deletion` on each host
  must be live (owner check, web side).
- **Accounts:** apps do not create accounts from scratch (no open sign-up; invitation, then password
  set in `AcceptInviteScreen`; a request-access form only files a request). Apple 5.1.1(v) is treated
  as applying because account setup completes in the app; the Settings entry leads to the web request
  flow, which must be stated in the review notes.
- **Tracking / ads:** `pubspec.lock` has no ad, analytics, attribution or crash SDK: Apple "Data Used to
  Track You: none".
- **Open risk (unchanged):** the AI assistant sends text to third-party model providers with no
  in-app consent step (Apple 5.1.2(i)): add consent or hide it in store builds.
- **iPad:** all six declare iPhone + iPad, so 13" iPad screenshots are required unless the device
  family is reduced to iPhone before first submission.
- Association templates (`well-known/`): all six hosts have both files with placeholders only
  (`<PLAY_APP_SIGNING_SHA256_FINGERPRINT>`, `<UPLOAD_KEY_SHA256_FINGERPRINT_OPTIONAL>`, `<APPLE_TEAM_ID>`).
  Only CRM, FixFlow and PEM declare their domain in the app today; PMS, PHR and PPM files are inert.

### Per-app checklist

Legend: done = prepared in the repository; owner = needs the owner / a console / a device.

| Item | PMS | CRM | PHR | PPM | FixFlow | PEM |
|---|---|---|---|---|---|---|
| Listing tr + en (limits checked), category, what's new | done | done | done | done | done | done |
| App Privacy + Data safety answers (`privacy.md`) | done; owner enters | done; owner enters, Contacts type to verify | done; DPO on financial / health labels | done | done | done |
| Review notes, export compliance, age rating (`review-notes.md`) | done | done | done | done | done | done |
| Screenshot plan (`screenshots.md`) | done; owner captures | owner captures | owner captures | owner captures | owner captures | owner captures |
| Info.plist purpose strings tr + en | done | done | done | done | done | done |
| Deep-link templates (`well-known/`) | done (inert) | done; owner fills 3 placeholders, host serves | done (inert) | done (inert) | done; same | done; same |
| Demo tenant + `ROLE_USER` login in the console | owner | owner | owner | owner | owner | owner |
| Account-deletion page live on `app.<code>.protoolbag.com/legal/account-deletion` | owner (web) | owner (web) | owner (web) | owner (web) | owner (web) | owner (web) |
| Upload keystore + Play App Signing | owner | owner | owner | owner | owner | owner |
| Android application id decision (before first upload) | owner | owner | owner (`example_phr` worst) | owner | owner | owner |
| iPad decision / iPad screenshots | owner | owner | owner | owner | owner | owner |
| AI assistant consent or hide | owner | owner | owner | owner | owner | owner |
| Support URL, privacy policy URL (public) | owner | owner | owner | owner | owner | owner |
| Play 512 px icon + feature graphic | owner (design) | owner | owner | owner | owner (own icon needed, uses CRM's) | owner |
| iOS build readiness (archive, privacy report, deployment target) | owner (to verify) | owner | owner | owner | owner (no Podfile.lock) | owner (team id, ExportOptions, package resolution: blocker) |

---

## 15. Launch readiness — FixFlow and CRM (2026-12-03, lane `mobile-launch-1203`)

The two apps that lead the December launch were audited against `docs/release/XCODE-CLOUD.md`,
this document and what PMS needed for its first Xcode Cloud / TestFlight builds. Unlike the earlier
sections, **both apps were built here**: simulator test in the Xcode Cloud order, unsigned Release
device build, debug APK (§15.3). Nothing was signed, archived, uploaded or changed in a console.
Where this section and an earlier one disagree, this one is newer (device family, AI consent,
`Podfile.lock`, link templates).

### 15.1 Audit result

Legend: ok = was already right · fixed = changed in this lane · owner = not repository work.

| Item | FixFlow | CRM |
|---|---|---|
| iOS bundle id / Android applicationId | `com.protoolbag.fixflow` / `com.protoolbag.protoolbag_fixflow` ok | `com.protoolbag.crm` / `com.protoolbag.protoolbag_crm` ok |
| Display name (both platforms) | Protoolbag FixFlow ok | Protoolbag CRM ok |
| Version | `1.0.0+1` ok (build number per upload) | `1.0.0+1` ok |
| iOS minimum / device family | 15.5 / iPhone only ok | 15.5 / iPhone only ok |
| UIScene manifest, `FlutterImplicitEngineDelegate`, `ptb/apns` channel in `didInitializeImplicitFlutterEngine` | ok (same file as PMS) | ok (same file as PMS) |
| Purpose strings, en in `Info.plist`, en + tr in `InfoPlist.strings`: camera, photo library, location when in use, location always-and-when-in-use, Face ID | ok | ok |
| `ios/ci_scripts/ci_post_clone.sh` | ok | ok |
| Entitlements: `aps-environment = production`, `applinks:app.<code>.protoolbag.com`; used by Debug, Release, Profile | ok | ok |
| OAuth return scheme (iOS URL type, Android intent filter, `CoreConfig.appUrlScheme`) | `ptbfixflow` ok | `ptbcrm` ok; URL type name **fixed** (`com.protoolbag.exampleCrm.oauth` → `com.protoolbag.crm.oauth`) |
| AppIcon set: every `Contents.json` entry has its file, sizes right, no alpha, 1024 px present | ok; **artwork identical to CRM: owner (design)** | ok |
| Privacy manifest: required-reason APIs | **fixed** (§15.2) | **fixed** (§15.2) |
| `ITSAppUsesNonExemptEncryption = false` | ok | ok |
| `RunnerTests` launch smoke test (`testAppLaunchesWithFlutterView`) | **added** | **added** |
| Plugins from CocoaPods regardless of the machine's `flutter config` | **fixed** (`pubspec.yaml`) | **fixed** (`pubspec.yaml`) |
| `ios/Podfile.lock` | ok (unchanged by `pod install`) | **fixed**: listed only the pods without a Swift package; now the full resolution, identical to FixFlow's |
| `ios/ExportOptions.plist` (app-store-connect, automatic signing) | ok | ok |
| Android permissions in the manifest | ok | ok |
| Android https app link (`autoVerify`, whole host) and scheme filter | ok | ok |
| Android adaptive launcher icon | **added** | **added** |
| Android release signing | no debug-key fallback ok; upload key: owner | same |
| Link verification templates | **moved** to `docs/release/app-links/` | **moved** |

Regression guard: `test/release/launch_apps_store_contract_test.dart` (part of the core suite; 18
tests for these two apps, 13 more for the privacy manifests of all six since §15.6) reads the
native files and fails when one of the rows above is undone.

### 15.2 What the linked SDKs need

**Purpose strings.** The plugin sources linked into both apps (same set: the shared core) were
searched for the APIs behind each purpose key:

| Key | Needed | Why |
|---|---|---|
| Camera, photo library | yes, present | `image_picker_ios` (`AVCaptureDevice`, photo picker), `file_picker` (photo picker) |
| Location when in use + always-and-when-in-use | yes, present | `geolocator_apple` contains `requestAlwaysAuthorization`; App Store Connect asked PMS build 6 for the second key although the apps only request "when in use" |
| Face ID | yes, present | `local_auth_darwin` |
| Microphone | no | `image_picker_ios` asks for camera access only (`.video` media type = camera); no code records audio and the apps never call `pickVideo` |
| Apple Music / media library | no key; **watch the upload e-mail** | `file_picker` compiles its audio picker (`MPMediaPickerController`) by default, the apps never open it. PMS build 6 has the same code and was not asked. If App Store Connect asks, switch the audio picker off in the `Podfile` (`Pod::PICKER_AUDIO = false`) rather than adding a key for a permission the apps never request |
| Contacts | no | `geocoding_ios` imports the Contacts framework only to format postal addresses; no `CNContactStore` |
| Bluetooth, calendar, motion, speech, tracking, local network | no | no linked code references them |

**Required-reason APIs (the gap that was fixed).** The app manifests declared `UserDefaults`
only. A symbol scan of the Release device build showed more in the binaries:

| Where | APIs | Declared before | Now |
|---|---|---|---|
| App binary `Runner` (it contains ML Kit: the ML Kit pods are static) | `stat`, `fstat`, `lstat`, `NSURLContentModificationDateKey`; `mach_absolute_time`, `systemUptime`; `NSFileSystemFreeSize`; `NSUserDefaults` | `UserDefaults` only | File timestamp `C617.1`, `3B52.1`; system boot time `35F9.1`; disk space `E174.1`; user defaults `CA92.1` |
| `package_info_plus.framework` 9.0.1 | `NSFileCreationDate`, `fileModificationDate` (install / update time of the app's own folder and bundle) | nothing (the plugin's own manifest is empty) | covered by the app's file-timestamp declaration |
| All other embedded frameworks (Flutter, SDWebImage, GoogleUtilities, GTMSessionFetcher, shared_preferences, flutter_local_notifications, …) | — | each declares what it uses in its own manifest | unchanged |

ML Kit's frameworks do ship privacy manifests (`MLKitCommon`, `MLKitTextRecognitionCommon`,
`MLKitBarcodeScanning`), but because the code is linked statically into `Runner` those files are
not copied into the app bundle: the built `Runner.app` contains 26 manifests and none of them is
ML Kit's. The app manifest therefore repeats Google's declarations: the reason codes above
(without `C56D.1`, which only an SDK may declare) and six collected data types (Device ID, Product
Interaction, Performance Data, Other Diagnostic Data, Other User Content, Other Data Types — not
linked, no tracking). **Consequence for the privacy answers:** "no usage analytics" holds for the
app's own code but not for ML Kit; see question 3 / 4 in `listings/fixflow/privacy.md` and
`listings/crm/privacy.md` (owner + DPO). §3 of this document said the ML Kit manifests were
"to verify in the archive's privacy report"; this is the result.

Not verified: whether App Store Connect would have rejected or only warned (ITMS-91053) without
the declarations; the first upload's e-mail is the test.

### 15.3 Build and test evidence (2026-12-03, Xcode 26.6, iOS 26.5 simulator, Flutter 3.47.5)

| Step | FixFlow | CRM |
|---|---|---|
| `flutter pub get`, then `PTB_MLKIT_SIM_ARM64=1 pod install` | ok, 37 pods | ok, 37 pods |
| `xcodebuild build-for-testing` (iPhone 17 Pro simulator, arm64) | TEST BUILD SUCCEEDED | TEST BUILD SUCCEEDED |
| `xcodebuild test-without-building` | `testAppLaunchesWithFlutterView` passed | passed |
| `pod install` (flag off), `xcodebuild build -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` | BUILD SUCCEEDED; `platform IOS`, `minos 15.5`, arm64; bundle id, name, version, `UIDeviceFamily = 1` as in §15.1 | BUILD SUCCEEDED; same checks |
| Required-reason scan of that build | every category used by `Runner` is declared | same |
| `flutter build apk --debug` | built; `com.protoolbag.protoolbag_fixflow`, 1.0.0 (1), target SDK 36, icon = `mipmap-anydpi-v26/ic_launcher.xml` | built; `com.protoolbag.protoolbag_crm`, same |
| Permissions in the merged manifest of that APK | `INTERNET`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION`, `ACCESS_NETWORK_STATE`, `VIBRATE`, `POST_NOTIFICATIONS`, `USE_BIOMETRIC`, `USE_FINGERPRINT` (+ the androidx internal receiver permission). No camera, microphone, storage, contacts or background location | same list |

Not covered by a local build: signing and entitlements (unsigned), the archive's privacy report,
a real device, the release (R8-shrunk) Android build — it needs the upload key —, 16 KB page
alignment of the AAB, and the iOS 27 SDK (Xcode 26.6 here). The return of a custom-scheme link to
Dart under the UIScene life cycle was not observed either: the simulator stopped at the system's
"Open in Protoolbag CRM?" confirmation (the scheme is registered); the Flutter 3.47.5 engine has
the fallback that hands scene URLs to app-delegate plugins such as `app_links` 6.4.1
(`docs/release/XCODE-CLOUD.md`). **To verify on a device.**

### 15.4 Per-app checklist

**FixFlow — Protoolbag FixFlow**

Done in the repository
- [x] iOS project as PMS: UIScene, push bridge, purpose strings (en / tr), export compliance,
      entitlements, post-clone script, shared scheme with the launch smoke test.
- [x] Privacy manifest covers the required-reason APIs in the binary and ML Kit's data types.
- [x] CocoaPods pinned in `pubspec.yaml`; `Podfile.lock` committed and stable.
- [x] Android: permissions, `ptbfixflow` scheme, https app link, adaptive icon, release signing
      without a debug fallback.
- [x] Link verification templates: `docs/release/app-links/app.fixflow.protoolbag.com/`.
- [x] `ptbfixflow:` is in the server's `MOBILE_SCHEMES` on the web repository's `main`.

Owner — Apple
- [ ] App Store Connect: app record for `com.protoolbag.fixflow` (name "Protoolbag FixFlow").
- [ ] Apple Developer → Identifiers → `com.protoolbag.fixflow`: **Push Notifications** and
      **Associated Domains** capabilities on.
- [ ] Xcode Cloud workflow (values: `docs/release/XCODE-CLOUD.md`, "FixFlow ve CRM"): Archive +
      Test (Required to Pass) + TestFlight internal; environment variables `SUPABASE_URL`,
      `SUPABASE_ANON_KEY` (publishable key) as secrets.
- [ ] After the first upload: read the processing e-mail (ITMS-90683 / ITMS-91053), generate the
      archive's privacy report, enter App Privacy (`listings/fixflow/privacy.md`, including the
      ML Kit question).
- [ ] On a device from TestFlight: launch, push (prompt, token row in `user_devices`, banner,
      tap), `ptbfixflow://oauth-callback` return from Microsoft connect, a universal link once the
      association file is served.
- [ ] **Own app icon** (the set is byte-identical to CRM's; two apps of one seller with the same
      icon are hard to tell apart and may draw a review question). Replace the 15 PNGs of
      `AppIcon.appiconset`, the five `mipmap-*/ic_launcher.png` and regenerate the five
      `ic_launcher_foreground.png` (the icon inside the central two thirds).
- [ ] Screenshots (iPhone 6.9"; no iPad set needed), reviewer account, review notes.

Owner — Google
- [ ] Resolve the Play account problem; create the app `com.protoolbag.protoolbag_fixflow` — or
      rename the applicationId first (permanent after the first upload; if renamed, change
      `assetlinks.json` and the contract test in the same commit).
- [ ] Upload keystore + `android/key.properties` (`docs/security/RELEASE-SIGNING.md`), enrol in
      Play App Signing, put the **app signing** SHA-256 into `assetlinks.json`.
- [ ] Listing: 512 px icon, feature graphic, phone screenshots, Data safety, content rating,
      account-deletion URL, app access credentials.
- [ ] First AAB: 16 KB page-size report, pre-launch report, R8 release build on a device.

Owner — web side
- [ ] Serve the two files of `docs/release/app-links/app.fixflow.protoolbag.com/` under
      `/.well-known/` with the placeholders filled (`<TEAM_ID>`, `<SHA256_CERT_FINGERPRINT>`),
      as JSON, without redirect.
- [ ] Confirm the deployed `oauth-start` / `oauth-callback` functions carry `ptbfixflow:`.
- [ ] `https://app.fixflow.protoolbag.com/legal/account-deletion`, `/legal/privacy-policy`,
      `/legal/terms-of-service` open without sign-in.

**CRM — Protoolbag CRM**

Done in the repository
- [x] iOS project as PMS (same list as FixFlow); URL type name corrected.
- [x] Privacy manifest covers the required-reason APIs in the binary and ML Kit's data types.
- [x] CocoaPods pinned in `pubspec.yaml`; `Podfile.lock` regenerated as the full resolution.
- [x] Android: permissions, `ptbcrm` scheme, https app link, adaptive icon, release signing
      without a debug fallback.
- [x] Link verification templates: `docs/release/app-links/app.crm.protoolbag.com/`.

Owner — Apple
- [ ] App Store Connect: app record for `com.protoolbag.crm` (name "Protoolbag CRM").
- [ ] Apple Developer → Identifiers → `com.protoolbag.crm`: **Push Notifications** and
      **Associated Domains** capabilities on.
- [ ] Xcode Cloud workflow (same values with `example_crm`).
- [ ] After the first upload: processing e-mail, privacy report, App Privacy
      (`listings/crm/privacy.md`: ML Kit question and Apple's Contacts type).
- [ ] On a device from TestFlight: launch, push, `ptbcrm://oauth-callback` return, a universal
      link, business-card scan (ML Kit runs only on a device).
- [ ] Screenshots (iPhone 6.9"), reviewer account, review notes.

Owner — Google
- [ ] Play app `com.protoolbag.protoolbag_crm` (or rename first), upload key, Play App Signing,
      fingerprint into `assetlinks.json`, listing assets, Data safety, first AAB checks — as for
      FixFlow.

Owner — web side
- [ ] Serve the two files of `docs/release/app-links/app.crm.protoolbag.com/` with the
      placeholders filled.
- [ ] The three `/legal/…` pages on `app.crm.protoolbag.com` open without sign-in.

Both apps, unchanged from §1 and §14: reviewer tenant and `ROLE_USER` account (B3), the public
account-deletion page (B1), DPO review of the privacy answers.

### 15.5 The same gaps in the other apps

The findings of §15.2 come from the shared core, so they apply to every app. Lane
`mobile-launch-1203` changed FixFlow and CRM only; the privacy manifest row was closed for the
other four on the same day (§15.6), and the CocoaPods and launch-test rows for PHR, PPM and PEM by
lane `mobile-tests-1203` (§15.7). PMS got the same pin and lock later that day (lane
`mobile-i18n-1203`): `pubspec.yaml` pinned, `Podfile.lock` regenerated with a plain `pod install`
(CocoaPods 1.17.0) — byte for byte the file of the other five; `Podfile`, Xcode project and scheme
unchanged; **not built or tested on the simulator in that lane** (the first Test run of the PMS
workflow is the evidence). The rest is still open.

| Gap | PMS | PHR | PPM | PEM |
|---|---|---|---|---|
| Privacy manifest lacks file timestamp / system boot time / disk space and ML Kit's data types | **fixed** (§15.6) | **fixed** | **fixed** | **fixed** |
| CocoaPods not pinned in `pubspec.yaml` (depends on `flutter config`) | **fixed** (2026-12-03, lane `mobile-i18n-1203`) | **fixed** (§15.7) | **fixed** (§15.7) | **fixed** (§15.7) |
| `Podfile.lock` lists only pods without a Swift package | **fixed** (same lane; now identical to FixFlow's) | **fixed** (§15.7; now identical to FixFlow's) | ok (identical to FixFlow's) | ok (identical to FixFlow's) |
| `RunnerTests` launch smoke test | done | **added** (§15.7) | **added** (§15.7) | **added** (§15.7) |
| Android adaptive icon | open | open | open | open |

### 15.6 Privacy manifest of PMS, PHR, PPM and PEM (2026-12-03, lane `mobile-privacy-1203`)

`example_<app>/ios/Runner/PrivacyInfo.xcprivacy` of the four apps now carries the same block as
FixFlow and CRM. Each app's own entries are unchanged (nine collected data types, PHR's tenth
"other financial info", `UserDefaults` `CA92.1`); added:

- required-reason APIs: file timestamp `C617.1` + `3B52.1`, system boot time `35F9.1`, disk space
  `E174.1`;
- ML Kit's six collected data types (Device ID, Product Interaction, Performance Data, Other
  Diagnostic Data, Other User Content, Other Data Types), not linked, no tracking, purposes as
  Google declares them.

Each file was already a resource of the `Runner` target in `project.pbxproj` (build file, file
reference, `Runner` group, the target's Resources phase) — the same wiring as FixFlow / CRM; no
project file changed. The contract test now checks, for all six apps, the reason codes, the ML Kit
data types, the absence of SDK-only reasons and of any tracking flag, and the target membership;
for these four also that the app's own data types are still there.

**Not built in this lane** (no iOS build, no pod install): the declarations rest on the symbol scan
of the FixFlow and CRM Release builds (§15.2, §15.3). The four apps use the same `Podfile`, and
their `Podfile.lock` resolves the same ML Kit pods (GoogleMLKit 9.0.0, MLKitCommon 14.0.0,
MLKitTextRecognition 7.0.0, MLKitBarcodeScanning 8.0.0, GoogleDataTransport 10.1.1), so the same
symbols are expected in their `Runner` binary. **To verify:** the processing e-mail of the next
upload of each app (PMS Build 8 first: no ITMS-91053) and the archive's privacy report.

`example` (the scaffold app, bundle id `com.protoolbag.protoolbagExample`) has no privacy manifest,
no store listing, no entitlements and no `ExportOptions.plist`: it is not a store app and was not
changed. It links the same core; if it is ever uploaded, it needs the same manifest first.

### 15.7 Launch smoke test and CocoaPods pin of PHR, PPM and PEM (2026-12-03, lane `mobile-tests-1203`)

So that their future Xcode Cloud workflows can mark the Test action **Required to Pass** from the
first run (`docs/release/XCODE-CLOUD.md`, "PHR, PPM ve PEM"):

- `example_<app>/ios/RunnerTests/RunnerTests.swift` is the launch smoke test of PMS / FixFlow / CRM
  (`testAppLaunchesWithFlutterView`), no longer the template. The `RunnerTests` target, its
  `TEST_HOST` and the shared `Runner` scheme's Test action already existed in the three projects;
  no project or scheme file changed.
- `pubspec.yaml` of the three apps pins CocoaPods (`enable-swift-package-manager: false`).
- PHR `Podfile.lock` regenerated with a plain `pod install`: the full resolution (37 pods), now
  byte-identical to FixFlow's, CRM's, PPM's and PEM's. No `Podfile` change, no pod version change.
- The contract test covers the Test action wiring of PMS, PHR, PPM and PEM and the pin / full
  lock of PHR, PPM and PEM (38 tests).

| Simulator, Xcode Cloud order (Xcode 26.6, iOS 26.5, iPhone 17 Pro, arm64) | PHR | PPM | PEM |
|---|---|---|---|
| `build-for-testing` | TEST BUILD SUCCEEDED | TEST BUILD SUCCEEDED | **not run** |
| `test-without-building` | TEST EXECUTE SUCCEEDED, 1 test passed | TEST EXECUTE SUCCEEDED, 1 test passed | **not run** |
| Plain `pod install` afterwards | device label restored, lock unchanged | device label restored, lock unchanged | device label restored, lock unchanged |

**PEM was not built or tested**: free disk fell under the 3 GiB limit during the PPM run and the
work stopped there. PEM has the same test file, `Podfile`, lock and scheme wiring as PPM, which is
not build evidence. **To verify:** the same sequence for `example_pem` once disk is free, or the
first Test run of its workflow. No Release device build, signing, archive or upload for the three
apps in this lane. PMS kept its unpinned `pubspec.yaml` and short `Podfile.lock` in this lane; both
were aligned later the same day (§15.5).

**Consequence for the privacy answers** (owner + DPO): the ML Kit question is now also in
`listings/pms|phr|ppm|pem/privacy.md` (last item of section 5), as it is for FixFlow and CRM.

---

## 16. State on 2026-12-26

Read from the six projects on `lane/mobile-align-1226` and from the public addresses. Nothing was built, signed, uploaded or changed in a console.

| Condition | State | Who |
|---|---|---|
| B1 public page for deleting an account | **done**: `/legal/account-deletion` is a page of the web application and answers on all six hosts | — |
| B2 Android signing | code ready, no fallback to the debug key; the upload keystore and `key.properties` do not exist | owner |
| B3 reviewer access | open: demo tenant, plain user, seeded data | owner decides, then us |
| Android application ids | still the template names in all six (`com.protoolbag.example_phr`, `com.protoolbag.pms.protoolbag_pms`, …); recommended `com.protoolbag.<code>`, permanent after the first upload | owner decides, then one commit |
| iPad | all six projects are iPhone only since December; an iPad version is a later decision | — |
| iOS: minimum 15.5, one development team, `ExportOptions.plist`, `Podfile.lock` | done in all six (PEM had none of the last two in November) | — |
| Link files (`assetlinks.json`, `apple-app-site-association`) | not published on any host (404): links from mails open the browser, not the app. Templates in `docs/release/app-links/` and `well-known/`; the Android file needs the fingerprint of the upload key (B2) | us, after B2 |
| FixFlow icon | still byte-identical to the CRM icon | design |
| Version | `1.0.0+1` in all six; the shared core's change log proposes 1.4.0 | with the first upload |
| Texts of the store preparation | applied (20261204240001) | — |
| Tests | 2 654 on the shared core and the six apps, three server checks green on `c9caf50` | — |

Order from here: this line to `main` (starts builds in Xcode Cloud, none of them reaches a store by itself) → a round on real phones with TestFlight → decisions of the owner
(application ids, reviewer tenant) and the upload key → link files → listings with screenshots → FixFlow and CRM first, as planned in section 13.
