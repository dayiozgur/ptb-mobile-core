# App Links / Universal Links verification files — FixFlow and CRM (templates)

The two launch apps declare their web host in the app:

| App | Host | iOS (`Runner.entitlements`) | Android (`AndroidManifest.xml`) |
|---|---|---|---|
| FixFlow | `app.fixflow.protoolbag.com` | `applinks:app.fixflow.protoolbag.com`, bundle id `com.protoolbag.fixflow` | `autoVerify` intent filter, applicationId `com.protoolbag.protoolbag_fixflow` |
| CRM | `app.crm.protoolbag.com` | `applinks:app.crm.protoolbag.com`, bundle id `com.protoolbag.crm` | `autoVerify` intent filter, applicationId `com.protoolbag.protoolbag_crm` |

The declaration has no effect until the **web host** serves the two files of its folder. The web
side publishes them; nothing in this repository is served.

**Where the web side keeps them (2026-12-03):** the platform repository,
`.well-known/app-links/<host>/` (FixFlow, CRM and PMS), with the same two placeholders. Its nginx
answers the request host's finished file as `application/json` and `404` while only the template
exists; how to publish is in that repository's `docs/ops/app-links.md`. The copies in this folder
are the reference for the identifiers and the `components` list: change both places together
(the platform's `app-links.spec.ts` pins the bundle ids and application ids).

| File in the host folder | Served at |
|---|---|
| `apple-app-site-association` (no extension) | `https://<host>/.well-known/apple-app-site-association` |
| `assetlinks.json` | `https://<host>/.well-known/assetlinks.json` |

These are **templates**. They are not valid until the placeholders are replaced:

| Placeholder | File | Where the value comes from |
|---|---|---|
| `<TEAM_ID>` | `apple-app-site-association` | Apple Developer → Membership details → Team ID (10 characters). It must be the team that signs the App Store build, i.e. the team of the App ID. Do not copy it from anywhere else. |
| `<SHA256_CERT_FINGERPRINT>` | `assetlinks.json` | Play Console → the app → Test and release → App integrity → App signing → **App signing key certificate** → SHA-256 fingerprint (colon-separated upper-case hex, 32 bytes). It exists only after the app is enrolled in Play App Signing. |

Android notes

- The fingerprint that matters for store installs is the **app signing key** (held by Google),
  not the upload key. To make links verify on builds installed outside Play as well (a locally
  signed release, internal sharing), add that build's signing certificate as a second entry in
  `sha256_cert_fingerprints`; debug builds do not need to verify.
- `package_name` is the applicationId as it is in the repository today. An applicationId is
  permanent once the app is published: if it is renamed before the first upload, change it here in
  the same commit.
- Android associates the **whole host**: once the file verifies, every `https://<host>/…` link
  opens the app. Paths without a mobile screen show the app's "open on the web" screen.
- Check after publishing:
  `adb shell pm get-app-links com.protoolbag.protoolbag_fixflow` must list the host as `verified`
  (Android 12+); Google's Statement List tester:
  `https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://<host>&relation=delegate_permission/common.handle_all_urls`.

iOS notes

- `appIDs` is `<TEAM_ID>.<bundle id>`. The **Associated Domains** capability must be enabled on
  the App ID in Apple Developer (owner action); with Xcode Cloud / automatic signing the
  provisioning profile is regenerated after the capability is switched on.
- The `components` list keeps pages that exist only in the web app in the browser (legal pages,
  sign-in / registration / consent / second factor, the Microsoft connection page, personal
  reports, Microsoft 365 hub, files, visual builders). The last entry lets everything else open
  the app. Extend the exclusions when a new web-only area is added.
- Apple fetches the file through its CDN, not from the device: changes can take up to a day to
  reach devices. Check: `https://app-site-association.cdn-apple.com/a/v1/<host>` returns the
  published JSON.

Serving rules (both files)

- HTTPS, status 200, **no redirect**, no authentication, `Content-Type: application/json`.
- The web hosts are single-page-app containers: the `.well-known` paths must be served as files.
  A 200 that returns the web app's `index.html` fails verification silently.
  `curl -sI https://<host>/.well-known/assetlinks.json` must show `content-type: application/json`.

The custom-scheme return of the Microsoft connect flow (`ptbfixflow://oauth-callback`,
`ptbcrm://oauth-callback`) needs none of this: custom schemes are not verified.

Templates for the other four hosts (PEM declares its host; PMS, PHR and PPM do not yet) are in
[`../../store/well-known/`](../../store/well-known/).
