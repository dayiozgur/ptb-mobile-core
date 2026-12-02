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

## GitHub iOS işi ile birlikte yaşama

`mobile-ci.yml` içindeki `build-ios` işi yalnız elle `workflow_dispatch` ile çalışır (imzasız
debug doğrulaması, GitHub macOS dakikası harcar). `PTB_MAC_RUNNER` değişkeni artık gerekmez,
silinebilir. Ayrıntı: `docs/security/MOBILE-SECURITY-CI.md`.

## Bilinen doğrulanamayanlar

- Betik adı/yeri ve `CI_PRIMARY_REPOSITORY_PATH` Flutter'ın herkese açık Xcode Cloud
  belgesine göre yazıldı (docs.flutter.dev/deployment/cd); Apple'ın sayfası alınamadı.
- Gerçek bir Xcode Cloud koşusu yapılmadı. İlk koşuda `pod install` (image_cropper/DKImage
  çakışması için SPM kapatılır) ve süre doğrulanmalı.
