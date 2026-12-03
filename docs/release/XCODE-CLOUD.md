# Xcode Cloud ile iOS yayını

iOS derleme, imzalama ve TestFlight, kendi Mac runner'ı yerine Apple Xcode Cloud ile yapılır
(Apple Developer üyeliğine dahil; Apple herkese açık olarak ayda 25 hesaplama saati dahil olduğunu
belirtir; güncel kota App Store Connect'te görünür). GitHub Actions tüm güvenlik/kalite
kapılarını (ubuntu) çalıştırmaya devam eder. Repoda hazır olanlar: yedi uygulamanın
`ios/ci_scripts/ci_post_clone.sh` betiği (ortak mantık `tool/ci/xcode-cloud-post-clone.sh`),
commit'li `Runner.xcworkspace` ve paylaşımlı `Runner` şeması. Bundle id ve imza ekibi değişmedi.

Uygulamalar: `example`, `example_pms`, `example_phr`, `example_crm`, `example_ppm`,
`example_fixflow`, `example_pem` (her biri kendi `ios/` klasörü ve kendi uygulama kaydı).

## Sahibin yapacakları (hepsi sahibe aittir)

1. App Store Connect: her uygulama için uygulama kaydı (bundle id'ler projedekiyle aynı).
2. Xcode (Product > Xcode Cloud > Create Workflow) veya App Store Connect > Xcode Cloud:
   GitHub reposunu bağla. GitHub OAuth/uygulama izni sahibin eylemidir.
3. Her uygulama için bir workflow:
   - Ortam: Xcode sürümü = Flutter 3.47.5'in desteklediği güncel kararlı Xcode (Latest Release),
     macOS = Latest Release.
   - Başlangıç koşulu: yalnız `main` dalına push (ilgili uygulama klasörü değişince: dosya/klasör
     filtresi `<app>/**` ve `lib/**`) ve `release/*` etiketi. PR başına çalıştırma YOK.
   - Eylem: Archive (iOS), şema `Runner`, workspace `<app>/ios/Runner.xcworkspace`.
   - Eylem: Test (iOS), şema `Runner`, hedef bir iPhone simülatörü, **Required to Pass**
     (ayrıntı: aşağıda "Test eylemi").
   - Sonrası: TestFlight Internal Testing dağıtımı (otomatik imza; Xcode Cloud imzayı yönetir).
4. Her workflow ortam değişkenleri (Environment > Environment Variables). Betik bunları yalnız
   İSMİYLE okuyup `<app>/.env` dosyasını üretir; değerler loglanmaz. Hepsini "Secret" işaretle:
   - `SUPABASE_URL`
   - `SUPABASE_ANON_KEY` (yayımlanabilir `sb_publishable_...` anahtarı; service-role ASLA)
   - `API_BASE_URL`, `APP_NAME`, `DEBUG_MODE` (isteğe bağlı)
   Bunlar uygulamaya zaten gömülen açık istemci yapılandırmasıdır; `tool/ci/env-asset-check.sh`
   kapısı betikte de çalışır ve izinli olmayan anahtarı reddeder.

## Bütçe koruması (ayda 25 saat)

- Yalnız `main` push + `release/*` etiketi + elle başlatma. Asla her PR/her dal.
- Tahmin (doğrulanmadı, ilk koşulda App Store Connect'ten ölç): bir arşiv + TestFlight
  yaklaşık 20-30 dk (Flutter kurulumu + pod install + arşiv). 7 uygulama x 25 dk = ~3 saat.
  Aynı anda hepsi yerine yalnız değişen uygulama için başlat. 25 saat ile ayda ~50 build
  sığar (~7 tam tur). Haftada bir tam tur + hata payı güvenlidir.
- App Store Connect > Xcode Cloud > Usage'dan kullanımı izle; %80'de dosya filtrelerini sıkılaştır.
- Betik Flutter SDK'yı her koşuda klonlar (önbellek yok); süre buradan gelir.

## iOS 27 SDK: UIScene zorunlu

Xcode 27 (iOS 27 SDK) ile derlenen UIKit uygulaması sahne yaşam döngüsünü (UIScene)
benimsemezse AÇILMAZ (ilk TestFlight derlemesi, Xcode 27.2, dokununca çöktü). Yedi uygulamanın
hepsi artık şunu taşır: `Info.plist` içinde `UIApplicationSceneManifest` + `FlutterSceneDelegate`,
`AppDelegate` `FlutterImplicitEngineDelegate` uygular; eklenti kaydı ve `ptb/apns` kanalı
`didInitializeImplicitFlutterEngine` içindedir (`didFinishLaunching` sırasında pencere/motor
henüz yoktur; `window?.rootViewController` orada KULLANILMAZ). Yeni uygulama eklerken aynı kalıbı
kopyala; sahne bildirimini silme.

Cihazda doğrulanacaklar (yerelde Xcode 26.6 var, kural yalnız iOS 27 SDK'da uygulanır):

- Uygulama açılıyor mu (Xcode Cloud derlemesi, TestFlight).
- `ptbpms://oauth-callback` dönüşü (Microsoft bağlama akışı; URL şeması olan her uygulamada):
  sahne geçişinden sonra UIKit `application:openURL:` çağırmaz, `app_links` 6.4.1'de sahne
  temsilcisi kodu yoktur. Dönüş gelmezse `app_links` yükseltilir.
- Push: izin penceresi, `user_devices` satırı (token), ön planda banner, bildirime dokununca
  yönlendirme.

## Test eylemi (iOS simülatör) ve ML Kit

Test eylemi `Runner` şemasının `RunnerTests` paketini simülatörde çalıştırır. Paket uygulamanın
içinde koşar (`TEST_HOST = Runner.app`): uygulama simülatörde gerçekten AÇILIR, açılışta çöken
bir derleme (iOS 27 UIScene çökmesi gibi) testi kırar. Bu yüzden eylem **Required to Pass**
olmalıdır.

Neden bağlanamıyordu: Google'ın ML Kit pod'ları (`MLKit*`, `MLImage`) cihaz için arm64, simülatör
için yalnız x86_64 dilimi taşır ve simülatörde arm64'ü dışlar. Xcode 26+ Apple Silicon'da x86_64
simülatör yoktur; simülatör derlemesi bağlanamaz. Google bunu hiçbir sürümde düzeltmedi
(GoogleMLKit 9.0.0 dahil; issuetracker.google.com/issues/178965151).

Ne değişti (2026-12-03):

- `google_mlkit_text_recognition` 0.13.1 -> **0.17.1**, `google_mlkit_barcode_scanning` 0.12.1 ->
  **0.16.1**, ortak `google_mlkit_commons` 0.8.1 -> **0.13.0**; pod'lar GoogleMLKit 6.0.0 ->
  **9.0.0**. Bunlar CocoaPods destekleyen SON kararlı sürümlerdir. 1.0.x iOS'ta yalnız Swift
  Package Manager ile gelir (üçüncü taraf `d-date/google-mlkit-swiftpm` paketi); bu repo
  `image_cropper` / `DKImagePickerController` çakışması yüzünden CocoaPods'a zorlar, o yüzden
  1.0.x'e geçilmedi. Dart API'si değişmedi.
- En düşük iOS sürümü **15.5** (ML Kit 9 şartı): yedi `Podfile` (`platform :ios, '15.5'`) ve yedi
  Xcode projesi (`IPHONEOS_DEPLOYMENT_TARGET = 15.5`). Önce 15.0 (iskelet `example` 13.0) idi.
- `google_mlkit_commons` ile gelen yardımcı, arm64 dilimin Mach-O platform etiketini derleme
  başına değiştirir (iOS <-> iOS Simulator; kod, simge, boyut değişmez) ve arm64 dışlamasını
  kaldırır. Yedi `Podfile` bunu ortak `tool/ios/ptb_mlkit_simulator.rb` üzerinden çağırır ve
  yardımcı **varsayılan olarak KAPALIDIR**: yalnız `pod install` sırasında
  `PTB_MLKIT_SIM_ARM64=1` ise açılır. Arşiv / cihaz / mağaza derlemesinde ek derleme adımı
  yoktur, pod ikilileri değiştirilmez.
- `tool/ci/xcode-cloud-post-clone.sh` bu değişkeni yalnız `CI_XCODEBUILD_ACTION=build-for-testing`
  iken (Test eyleminin derleme aşaması) kendisi ayarlar; arşivde ayarlamaz. Günlükte
  `CI_XCODEBUILD_ACTION=... PTB_MLKIT_SIM_ARM64=...` satırı görünür.
- `<app>/ios/ci_scripts/ci_post_clone.sh`, `test-without-building` aşamasında hemen çıkar: o
  ortamda depo yoktur (yalnız `ci_scripts/` ve derlenmiş ürünler), hazırlanacak bir şey de yoktur.

Xcode Cloud'da yapılacak (sahip): workflow > Test - iOS eylemi > "Required to Pass" işaretle.
Şema `Runner`, platform iOS, hedef: tek bir iPhone simülatörü (Latest Release). Ortam değişkeni
EKLEMEYE gerek yok. Yedek: günlükte `CI_XCODEBUILD_ACTION=<unset>` görünürse (değişken post-clone
anında tanımsızsa) workflow ortam değişkenlerine `PTB_MLKIT_SIM_ARM64=1` ekle; bu durumda arşivde
de yardımcı açılır, cihaz derlemesinde etiketi iOS'a (zaten öyle) çevirir, sonuç aynıdır.

Yerelde simülatör (Apple Silicon):

```bash
cd <app>/ios && PTB_MLKIT_SIM_ARM64=1 pod install   # simülatör için aç
cd <app>/ios && pod install                         # cihaz derlemesine dönmeden önce kapat
```

Kapatırken `Podfile` cihaz etiketini geri yazar. Simülatörde ML Kit'in (OCR / barkod) doğru
çalıştığı iddia edilmez; amaç bağlanma ve açılıştır. Gerçek tarama cihazda doğrulanır.

Altı mağaza uygulamasının hepsinde (PMS, FixFlow, CRM, PHR, PPM, PEM) `RunnerTests` aynı açılış
testini taşır (`testAppLaunchesWithFlutterView`: pencere sahnesi bağlandı ve kökü
`FlutterViewController`) ve paylaşımlı `Runner` şemasının Test eylemine bağlıdır. Bu altı
uygulamanın workflow'unda Test eylemi ilk günden **Required to Pass** yapılabilir (PHR, PPM, PEM:
aşağıda "PHR, PPM ve PEM"). İskelet `example` uygulamasında şablon test durur (mağaza uygulaması
değil, workflow'u yok); ona Test eylemi eklenirse aynı test kopyalanır.

Yerel kanıt (2026-12-03, Xcode 26.6, iOS 26.5 simülatör, Apple Silicon, `example_pms`, Xcode
Cloud ile aynı sıra: SPM kapalı `flutter pub get` -> `PTB_MLKIT_SIM_ARM64=1 pod install` ->
`xcodebuild`):

- `xcodebuild build-for-testing ... -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`:
  TEST BUILD SUCCEEDED (`[ml_kit] relabeled 411 arm64 object(s) for iphonesimulator`).
- `xcodebuild test-without-building` / `test`: TEST SUCCEEDED, 1/1 test, cihaz mimarisi arm64.
- Ardından bayraksız `pod install` (etiket geri: `relabeled 411 arm64 object(s) for iphoneos`) ve
  `xcodebuild build -configuration Release -destination 'generic/platform=iOS'` (imzasız):
  BUILD SUCCEEDED, ikili `platform IOS`, `minos 15.5`, ek derleme adımı yok.

Xcode Cloud'da henüz doğrulanmadı: `CI_XCODEBUILD_ACTION` değişkeninin post-clone anında dolu
olması ve `test-without-building` ortamında post-clone betiğinin çalışıp çalışmadığı (her iki
durum için de betikler hazır; ilk Test koşusunun günlüğüne bak). Xcode 27 / iOS 27 simülatöründe
de denenmedi (yerelde yok).

## FixFlow ve CRM: workflow değerleri ve yerel kanıt (2026-12-03)

Lansmanın iki öncü uygulaması için repoda eksik kalan bir şey yok; workflow'ları sahip oluşturur.

| | FixFlow | CRM |
|---|---|---|
| Workspace | `example_fixflow/ios/Runner.xcworkspace` | `example_crm/ios/Runner.xcworkspace` |
| Şema | `Runner` (paylaşımlı, `RunnerTests` dahil) | `Runner` |
| Bundle id | `com.protoolbag.fixflow` | `com.protoolbag.crm` |
| Başlangıç koşulu dosya filtresi | `example_fixflow/**`, `lib/**`, `ios/**`, `tool/**` | `example_crm/**`, `lib/**`, `ios/**`, `tool/**` |
| App ID yetenekleri (Apple Developer) | Push Notifications, Associated Domains | Push Notifications, Associated Domains |
| Sürüm | `1.0.0` (derleme numarası Xcode Cloud'dan) | `1.0.0` |

Ortam değişkenleri ve eylemler yukarıdaki "Sahibin yapacakları" ile aynıdır (Archive + Test,
Test **Required to Pass**, TestFlight Internal Testing). Dosya filtresinde kök `ios/**`
(çekirdeğin yerel eklentisi) ve `tool/**` (post-clone betiği, ML Kit yardımcısı) da bulunmalı:
bunlar değişince de uygulama yeniden derlenmelidir. `Runner.entitlements` içinde `applinks:` ve
`aps-environment` var: iki yetenek App ID'de açık olmalıdır. Otomatik imzalamanın bunları kendisi
açıp açmadığı Xcode Cloud'da doğrulanmadı; ilk arşiv imza hatası verirse önce buraya bak.

CocoaPods sabitlendi: iki uygulamanın `pubspec.yaml` dosyasında
`flutter: config: enable-swift-package-manager: false` var. Makinenin `flutter config` ayarı ne
olursa olsun eklentiler CocoaPods ile gelir (post-clone betiğindeki küresel ayar ile aynı sonuç;
yerelde küresel ayarı değiştirmek gerekmez). CRM'in `Podfile.lock` dosyası bu biçimde yeniden
üretildi ve artık FixFlow'unkiyle aynıdır (37 pod; önceki dosya yalnız Swift paketi olmayan
pod'ları içeriyordu, kalanlar Xcode Cloud'da her koşuda yeniden çözülüyordu).

Yerel kanıt (Xcode 26.6, iOS 26.5 simülatör, iPhone 17 Pro, Apple Silicon; Xcode Cloud sırası:
`flutter pub get` -> `PTB_MLKIT_SIM_ARM64=1 pod install` -> `xcodebuild build-for-testing` ->
`xcodebuild test-without-building` -> bayraksız `pod install` ->
`xcodebuild build -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`):

| | FixFlow | CRM |
|---|---|---|
| `build-for-testing` | TEST BUILD SUCCEEDED | TEST BUILD SUCCEEDED |
| `test-without-building` | TEST EXECUTE SUCCEEDED, `testAppLaunchesWithFlutterView` geçti | TEST EXECUTE SUCCEEDED, aynı test geçti |
| Release cihaz derlemesi (imzasız) | BUILD SUCCEEDED, `platform IOS`, `minos 15.5`, arm64 | BUILD SUCCEEDED, `platform IOS`, `minos 15.5`, arm64 |
| Ürün `Info.plist` | `com.protoolbag.fixflow`, "Protoolbag FixFlow", 1.0.0, `UIDeviceFamily` = 1 | `com.protoolbag.crm`, "Protoolbag CRM", 1.0.0, `UIDeviceFamily` = 1 |

İmzalama, arşiv ve yükleme denenmedi (sahibin hesabı gerekir); entitlement'lar imzasız derlemede
doğrulanmaz.

Bağlantı dönüşü (`ptbfixflow://oauth-callback`, `ptbcrm://oauth-callback`) ve UIScene: Flutter
3.47.5 motoru, sahne olaylarını benimsememiş eklentiler için yedek yol taşır
(`sceneFallbackOpenURLContexts:` -> `application:openURL:options:`,
`sceneFallbackContinueUserActivity:` -> `application:continueUserActivity:restorationHandler:`,
`sceneWillConnectFallback:`; motor ikilisinde seçiciler mevcut). `app_links` 6.4.1 yalnız uygulama
temsilcisi olarak kayıtlıdır, yani bağlantıyı bu yedek yoldan alır. Simülatörde
`xcrun simctl openurl ... ptbcrm://oauth-callback` sistemi "Open in Protoolbag CRM?" onayına
getirdi (şema kayıtlı); onaya dokunulamadığı için Dart tarafına ulaştığı simülatörde
GÖRÜLMEDİ. Cihazda doğrulanacaklar listesindeki madde geçerliliğini korur.

## PHR, PPM ve PEM: Test eylemi ilk günden zorunlu (2026-12-03)

Bu üç uygulamanın henüz workflow'u yok; sahip oluşturduğunda Test eylemi baştan **Required to
Pass** işaretlenebilir. Repoda eksik kalan bir şey yok:

- `RunnerTests/RunnerTests.swift` artık şablon değil, PMS / FixFlow / CRM ile aynı açılış testi
  (`testAppLaunchesWithFlutterView`). Hedef, `TEST_HOST = Runner.app` ve paylaşımlı `Runner`
  şemasının Test eylemindeki `RunnerTests` kaydı (atlanmıyor) üç projede zaten vardı; proje ve şema
  dosyası değişmedi.
- CocoaPods sabitlendi: üç `pubspec.yaml` dosyasında
  `flutter: config: enable-swift-package-manager: false` (FixFlow / CRM ile aynı).
- PHR `Podfile.lock` tam çözümleme olarak yeniden üretildi (bayraksız `pod install`, 37 pod;
  önceki dosya yalnız Swift paketi olmayan pod'ları listeliyordu). Artık FixFlow, CRM, PPM ve
  PEM'in dosyasıyla bayt bayt aynı: GoogleMLKit 9.0.0, iOS 15.5; `Podfile` değişmedi, pod sürümü
  değişmedi.

| | PHR | PPM | PEM |
|---|---|---|---|
| Workspace | `example_phr/ios/Runner.xcworkspace` | `example_ppm/ios/Runner.xcworkspace` | `example_pem/ios/Runner.xcworkspace` |
| Şema | `Runner` (paylaşımlı, `RunnerTests` dahil) | `Runner` | `Runner` |
| Bundle id | `com.protoolbag.phr` | `com.protoolbag.ppm` | `com.protoolbag.pem` |
| Başlangıç koşulu dosya filtresi | `example_phr/**`, `lib/**`, `ios/**`, `tool/**` | `example_ppm/**`, `lib/**`, `ios/**`, `tool/**` | `example_pem/**`, `lib/**`, `ios/**`, `tool/**` |
| App ID yetenekleri (`Runner.entitlements`) | Push Notifications | Push Notifications | Push Notifications, Associated Domains |

Eylemler ve ortam değişkenleri "Sahibin yapacakları" ile aynıdır (Archive + Test, Test
**Required to Pass**, hedef tek bir iPhone simülatörü).

Yerel kanıt (Xcode 26.6, iOS 26.5 simülatör, iPhone 17 Pro, Apple Silicon; Xcode Cloud sırası:
`flutter pub get` -> `PTB_MLKIT_SIM_ARM64=1 pod install` -> `xcodebuild build-for-testing` ->
`xcodebuild test-without-building` -> bayraksız `pod install`):

| | PHR | PPM | PEM |
|---|---|---|---|
| `PTB_MLKIT_SIM_ARM64=1 pod install` | 37 pod, yardımcı AÇIK | 37 pod, yardımcı AÇIK | 37 pod, yardımcı AÇIK |
| `build-for-testing` | TEST BUILD SUCCEEDED (`relabeled 411 arm64 object(s) for iphonesimulator`) | TEST BUILD SUCCEEDED (aynı satır) | **KOŞULMADI** |
| `test-without-building` | TEST EXECUTE SUCCEEDED, `testAppLaunchesWithFlutterView` geçti, ikili arm64 | TEST EXECUTE SUCCEEDED, aynı test geçti, ikili arm64 | **KOŞULMADI** |
| Bayraksız `pod install` | `relabeled 411 arm64 object(s) for iphoneos`, etiket geri | aynı | etiket geri (derleme yapılmadığı için değişmemişti) |
| `Podfile.lock` sonrası | değişmedi | değişmedi | değişmedi |

PEM simülatörde derlenmedi ve test edilmedi: PPM koşusu sırasında makinenin boş diski 3 GiB
eşiğinin altına indi (en düşük ~1,9 GiB), kural gereği durduruldu. PEM'in `RunnerTests.swift`,
`Podfile`, `Podfile.lock`, şema kaydı ve `TEST_HOST` ayarı PPM ile aynıdır (sözleşme testi bunu
denetler), ama bu bir derleme kanıtı değildir. **Doğrulanacak:** diskte yer açılınca yukarıdaki
sıra `example_pem` için, ya da PEM workflow'unun ilk Test koşusu.

Bu üç uygulamada Release cihaz derlemesi, imzalama, arşiv ve yükleme bu çalışmada denenmedi.
PMS'in `pubspec.yaml` sabitlemesi ve kısa `Podfile.lock` dosyası o çalışmada değişmedi.

**PMS (2026-12-03, şerit `mobile-i18n-1203`):** aynı iki adım PMS'e de uygulandı. `pubspec.yaml`
dosyasında `flutter: config: enable-swift-package-manager: false`; `Podfile.lock` bayraksız
`pod install` ile yeniden üretildi (CocoaPods 1.17.0, 19 bağımlılık, 37 pod) ve diğer beş
uygulamanın dosyasıyla bayt bayt aynı. `Podfile`, Xcode projesi, şema ve workflow değişmedi.
Sözleşme testi altı dosyanın aynı olduğunu denetler. **Doğrulanmadı:** PMS bu şeritte simülatörde
derlenmedi ve test edilmedi (disk sınırı); kanıt PMS workflow'unun ilk Test koşusudur. Xcode Cloud
betiği Swift paketlerini zaten kapattığı için workflow'un çözdüğü pod kümesi aynıdır; fark,
sürümlerin artık kilit dosyasından gelmesidir.

Yerel disk notu: `xcodebuild test-without-building` her koşuda
`~/Library/Developer/XCTestDevices` altında bir simülatör kopyası bırakır ("Clone 1 of iPhone 17
Pro", `du` ile ~2,3 GiB görünür). Silmek için `xcrun simctl --set testing delete <UDID>` (tümü:
`... delete all`). Simülatör derlemesi ayrıca uygulama başına ~1,3 GiB DerivedData üretir. Ölçüm:
PPM koşusu sırasında boş alan 4,7 GiB'den ~1,9 GiB'ye indi (aynı anda başka işler de çalışıyor
olabilir); bir uygulamayı eşiğin üstünde kalarak koşmak için ~6 GiB boş alanla başlamak gerekir.

## GitHub iOS işi ile birlikte yaşama

`mobile-ci.yml` içindeki `build-ios` işi yalnız elle `workflow_dispatch` ile çalışır (imzasız
debug doğrulaması, GitHub macOS dakikası harcar). `PTB_MAC_RUNNER` değişkeni artık gerekmez,
silinebilir. Ayrıntı: `docs/security/MOBILE-SECURITY-CI.md`.

## Bilinen doğrulanamayanlar

- Betik adı/yeri ve `CI_PRIMARY_REPOSITORY_PATH` Flutter'ın herkese açık Xcode Cloud
  belgesine göre yazıldı (docs.flutter.dev/deployment/cd); Apple'ın sayfası alınamadı.
- Gerçek bir Xcode Cloud koşusu yapılmadı. İlk koşuda `pod install` (image_cropper/DKImage
  çakışması için SPM kapatılır) ve süre doğrulanmalı.
