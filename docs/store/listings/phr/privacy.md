# Protoolbag HR — privacy answers (Apple App Privacy + Google Play Data safety)

Derived from the code of `example_phr` and the shared core on 2026-12-02. Cross-checked against
`pubspec.lock`. Shared background (data destinations, third-party transfers) is in
[STORE-READINESS section 4](../../STORE-READINESS-2026-11.md); this file is what to enter in the forms.
Whatever is marked "to verify" needs the owner / DPO.

## 1. SDK check (tracking / ads)

- `pubspec.lock` contains no advertising SDK, no analytics SDK, no attribution SDK, no crash-reporting
  SDK, no Firebase / Google Mobile Services messaging, no in-app purchase library, no
  App Tracking Transparency plugin. Searched for: firebase*, google_mobile_ads, facebook*, sentry,
  crashlytics, appsflyer, adjust, mixpanel, amplitude, posthog, onesignal, app_tracking_transparency,
  in_app_purchase, purchases. None present.
- On-device ML Kit (text recognition, barcode) runs on the device; images are not uploaded for it.
- **Apple "Data Used to Track You": none. Play "Ads": the app contains no ads.**
- Client errors go only to the product's own back end.

## 2. Apple App Privacy (App Store Connect)

Tracking: **No.** Every collected type below: **linked to the user = Yes, used for tracking = No**,
purpose **App Functionality** only (Diagnostics: App Functionality).

| Data type | Collected when | Apple label | Play Data safety type |
|---|---|---|---|
| Name | yes | Contact Info > Name | Personal info > Name |
| Email address | yes (sign-in) | Contact Info > Email Address | Personal info > Email address |
| Phone number | only if the user enters it in the profile (optional) | Contact Info > Phone Number | Personal info > Phone number |
| User ID | yes | Identifiers > User ID | Personal info > User IDs |
| Device push token | iOS; Android once push is configured (code ready, Firebase config pending), after the user allows notifications | Identifiers > Device ID | Device or other IDs: declare when Android push goes live |
| Precise location | only while in use and only after permission: Workplace clock-in / out check (only while the app is open); location fields in forms. | Location > Precise Location | Location > Precise location |
| Photos | profile photo, attachments, scanned documents (optional) | User Content > Photos or Videos | Photos and videos > Photos |
| Files | attachments chosen by the user (optional) | User Content > Other User Content | Files and docs |
| Records, comments, form entries, AI assistant messages | yes | User Content > Other User Content | App activity > Other user-generated content |
| Crash / error diagnostics | yes, release builds: message, stack trace, app version, platform; one advisory device-integrity event without personal data | Diagnostics > Crash Data | App info and performance > Crash logs, Diagnostics |
| Employment and payroll data (payslips, leave, attendance) | displayed and stored for the employer; not typed by the user | Financial Info > Other Financial Info (Sensitive Info: to verify with the DPO) | Financial info > Other financial info |
| Health data (blood-type field of the personal profile, shown not entered) | displayed only | Health & Fitness > Health (to verify with the DPO) | Health info (to verify with the DPO) |

Not collected: usage analytics, advertising data, purchases, browsing / search history, audio,
device contacts, calendar, sensitive device identifiers (IDFA / IDFV are not read).

## 3. Google Play Data safety

- Data collected: yes. Data shared with third parties: the dashboard weather widget sends
  coordinates to a weather provider and maps request tiles from map-tile providers (IP address and
  viewed area); the AI assistant sends the user's text to language-model providers through the
  product's server. Whether Play's "service provider" exemption applies: **to verify with the DPO**.
- Encrypted in transit: **Yes** (HTTPS only; cleartext disabled; certificate pinning in report-only mode).
- Data at rest on the device: stored in Keychain / Keystore-backed secure storage; Android backup disabled.
- Users can request deletion: **Yes** — in-app Settings > Data management > **Delete my account**,
  and the public page `https://app.phr.protoolbag.com/legal/account-deletion` (use this URL in Play's
  "delete account URL" field). **The page must be live before submission (owner check).**
- Data collection is required or optional per row above; independent security review: no.
- Families / children: not directed at children.

## 4. Account deletion and account creation

- **Accounts are not created in the app.** There is no open sign-up (`signUpWithEmail` is disabled in
  the core). An organisation administrator creates the account (invitation); the person sets a
  password in the app (`AcceptInviteScreen`) or on the web. The sign-in screen also has a
  request-access form that stores a request for an administrator, which creates no account.
- Because the invitation flow completes account setup inside the app, treat Apple 5.1.1(v) as applying.
  The app has Settings > Data management > **Delete my account**: an explanation dialog, then the
  public deletion-request page on the app's web host. It does not delete anything by itself; the
  request is fulfilled by the tenant administrator / operator (`remove-user` path). Apple accepts a
  link to a web flow for initiating deletion if it is easy to find; **state it in the review notes.**
- Owner actions: confirm `https://app.phr.protoolbag.com/legal/account-deletion` returns the page (not the web
  login), confirm the fulfilment period stated there, and keep the same URL in Play.

## 5. Questions that need an owner / DPO decision

1. AI assistant: no in-app consent step was found before text goes to third-party model providers
   (Apple 5.1.2(i)). Either add a consent step (code) or hide the assistant in store builds.
2. Third-party transfer wording (weather, map tiles, language models) for Play's "shared" answer.
3. PHR: confirm the Financial Info / Sensitive Info / Health labels with the DPO.
4. **ML Kit metrics (found 2026-12-03, needs the DPO).** The app's own code sends no usage
   analytics, but Google's ML Kit (text recognition, barcode) says it does: the manifests inside
   its iOS frameworks (GoogleMLKit 9.0.0) declare Device ID, Product Interaction, Performance
   Data, Other Diagnostic Data, Other User Content and Other Data Types, **not linked to the
   user, not used for tracking**, purposes Analytics and App Functionality. Google's upload
   library (GoogleDataTransport) is among the pods; no traffic was captured. Section 1 ("no analytics SDK") and
   the "Not collected: usage analytics" line in section 2 are therefore too strong. Decide the
   App Privacy answer: add Identifiers > Device ID, Usage Data > Product Interaction,
   Diagnostics > Performance Data and Other Diagnostic Data as *not linked*, purpose Analytics
   (Google publishes a data-disclosure page for ML Kit on iOS and on Android: to verify against
   it on the submission day), and the matching Play Data safety rows. The app's
   `example_phr/ios/Runner/PrivacyInfo.xcprivacy` repeats Google's entries since 2026-12-03, because
   ML Kit is linked statically and its own manifests do not reach the app bundle
   (`STORE-READINESS-2026-11.md` §15.6).
