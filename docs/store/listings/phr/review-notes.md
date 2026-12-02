# Protoolbag HR — review notes, export compliance, age rating

## 1. Apple review notes (paste into App Store Connect > App Review Information > Notes)

```text
Protoolbag HR is the mobile client of a business workspace. Accounts are created by the customer
organisation's administrator through an invitation; there is no public registration, so a demo
account is provided below.

Demo sign-in: see the Sign-in information fields (user name and password entered there).
The account has a standard user role. It does not require a second factor.

Where to look: Clock-in needs the device to be inside the workplace geofence; the demo geofence has a large radius or the step can be skipped (see below). Receipt scan uses the camera and on-device text recognition.
Optional features that need a third-party account or hardware are not needed for review:
Microsoft 365 connection (needs the reviewer's own Microsoft account) and the AI assistant.

Account deletion: Settings > Data management > Delete my account. It explains the process and
opens the account-deletion request page of the service in the browser.
Permissions: camera and photo library (attachments, profile photo, scanning), location while the app
is open (optional), Face ID (optional sign-in). The app does not track users and shows no ads.
```

Owner placeholders (do not put credentials in this repository):
- Demo login: **OWNER CREATES** a dedicated demo tenant and a `ROLE_USER` account (not the internal
  tenant; no administrator rbac role, so no mandatory second factor; tenant `mfa_policy` absent, `off`,
  `optional` or `admins_only`). Enter the credentials only in the console fields.
- The tenant must hold a licence for this platform and contain fictitious data: a staff record for the reviewer with leave balance, payslips, attendance, one pending approval, a geofence.
- Accept the KVKK / terms consent beforehand, or tell the reviewer that the consent screen appears.
- Hardware / special steps: camera (receipt scan), location (clock-in).

## 2. Export compliance

- `ITSAppUsesNonExemptEncryption = false` is set in `example_phr/ios/Runner/Info.plist`.
- Basis: the app uses only the encryption of the operating system and standard protocols — HTTPS / TLS
  through the system network stack, Keychain / Keystore storage, the system biometric API. No
  proprietary or non-standard cryptography is implemented. Under the App Store Connect questions this
  is "uses encryption: yes, exempt (standard encryption built into the OS / standard protocols)"; no
  annual self-classification report or CCATS is expected.  Re-check the questionnaire wording in the console on the day.
- Bundled libraries `pointycastle` and `dart_jsonwebtoken` exist in the dependency tree (token
  handling inside standard protocols). If the owner or counsel regards them as "non-standard
  encryption", answer the questionnaire accordingly: **to verify**.

## 3. Age rating questionnaire (Apple) / content rating (Google IARC)

All answers are the same for the six apps.

| Question | Answer |
|---|---|
| Violence, sexual content, nudity, profanity, horror, drugs, alcohol / tobacco, gambling, contests | None / No |
| Unrestricted web access | No (links open the system browser for the legal / deletion pages) |
| User-generated content shared publicly | No (content is visible only inside the customer's organisation) |
| Messaging / chat between unknown users | No |
| Medical or health advice | No |
| In-app purchases, loot boxes | No |
| Location sharing with other users | No |
| Resulting rating | Apple 4+ ; Play: Everyone / PEGI 3 (suggested; enter the questionnaire in the console) |

Target audience (Play): 18 and over (business users). Not designed for children. Ads: No.
Government app: No. News app: No. Health app: No. Financial features: no payments in the app.
