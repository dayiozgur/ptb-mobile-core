# Protoolbag FixFlow — screenshot plan

Rules: use the demo tenant only (fictitious people, companies, amounts). No real names, e-mail
addresses, phone numbers, pay data or addresses. Capture in Turkish and English (language picker in
the app). Status bar clean (9:41, full battery, no carrier text). No device frames needed.

## Screens (take in this order; first 3 are the ones shown in search results)

1. Sign-in
2. Talep list
3. Talep detail (status, history)
4. Add photo / comment
5. SLA view
6. Field work start / finish
7. Planned maintenance list
8. Approvals / dashboard

## Sizes

| Store | Size | Needed? |
|---|---|---|
| App Store iPhone 6.9" | 1320 x 2868 (or 1290 x 2796) | Required (3 to 10 images) |
| App Store iPhone 6.5" | 1284 x 2778 (or 1242 x 2688) | Only if no 6.9" set is given; otherwise optional (to verify in the console) |
| App Store iPad 13" | 2064 x 2752 (or 2048 x 2732) | **Required: the app declares iPad support** (`UIDeviceFamily` iPhone + iPad in `example_fixflow/ios`). Alternative: set the device family to iPhone only before the first submission (owner decision, cannot be reversed after publication). |
| Google Play phone | 1080 x 1920 up to 1080 x 2400 (16:9 to 9:16), 2 to 8 images | Required, minimum 2 |
| Google Play 7" and 10" tablet | 1200 x 1920 / 1600 x 2560 | Optional; recommended only if a tablet layout pass is done |
| Play assets | icon 512 x 512, feature graphic 1024 x 500 | Required, not yet produced (design item) |

Android tablets: the manifest does not restrict tablets, so Play lists the app for them; tablet
screenshots are optional, but a poor tablet layout can lower the store quality score.

Capture notes for this app: Fault photos use the camera or photo library; field-work start / finish records the position while the app is open (optional permission).
