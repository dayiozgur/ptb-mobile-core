# Android push (FCM) — kurulum ve sözleşme

Durum: kod hazır; **Firebase projesi/yapılandırması sahipte bekliyor**. Yapılandırma dosyası olmadan
uygulamalar derlenir ve çalışır; Android push sessizce kapalı kalır (`FcmRegistrar` günlüğe yazar ve atlar).
iOS (APNs) davranışı değişmedi.

## Sahibin yapacakları

1. Firebase konsolunda proje oluştur; her uygulama için bir **Android uygulaması** ekle
   (paket adı = `applicationId`, aşağıdaki tablo).
2. Her uygulama için `google-services.json` indir ve **yalnız o uygulamanın** klasörüne koy (repoya
   işleme kararı sahibin; dosya gizli anahtar değildir ama Google API anahtarı biçimindedir —
   tarayıcılar yakalayabilir, bu yüzden varsayılan olarak commit etme, CI'a secret/dosya olarak ver).
3. Firebase projesinde **Cloud Messaging API (V1)** açık olsun; **servis hesabı JSON** anahtarı üret
   (sunucu şeridi için). Bu dosya mobil repoya ASLA girmez.
4. Sunucu şeridi, servis hesabı JSON'unu Supabase EF secret'ı olarak okuyacak. Önerilen secret adı:
   `FCM_SERVICE_ACCOUNT_JSON` (+ gerekirse `FCM_PROJECT_ID`).

| Uygulama | Dosya yolu | applicationId |
|---|---|---|
| example_fixflow | `example_fixflow/android/app/google-services.json` | `com.protoolbag.protoolbag_fixflow` |
| example_crm | `example_crm/android/app/google-services.json` | `com.protoolbag.protoolbag_crm` |
| example_pms | `example_pms/android/app/google-services.json` | `com.protoolbag.pms.protoolbag_pms` |
| example_pem | `example_pem/android/app/google-services.json` | `com.protoolbag.protoolbag_pem` |
| example_phr | `example_phr/android/app/google-services.json` | `com.protoolbag.example_phr` |
| example_ppm | `example_ppm/android/app/google-services.json` | `com.protoolbag.protoolbag_ppm` |
| example (referans) | `example/android/app/google-services.json` | `com.protoolbag.protoolbag_example` |

Flavor kullanan bir uygulamada dosya `android/app/src/<flavor>/google-services.json` altına konabilir;
Gradle betiği hem `app/` hem `app/src/*/` altını arar. Dosya varsa `com.google.gms.google-services`
eklentisi otomatik uygulanır (yoksa hiç uygulanmaz → derleme bozulmaz).

## İstemci davranışı

- Giriş sonrası `PushRegistrar.register()` (iOS → APNs, Android → FCM). Android 13+ `POST_NOTIFICATIONS`
  izni burada istenir; verilmezse token kaydedilmez.
- Token `user_devices` tablosuna `onConflict: token` ile upsert edilir. Kolonlar iOS ile aynı:
  `user_id, tenant_id, token, platform='android', environment='production', bundle_id=<applicationId>, active=true, updated_at`.
- Token yenilenince yeni token upsert, eski token `active=false`.
- Çıkışta (`CoreInitializer.signOut`, oturum kapanmadan önce) satır `active=false` yapılır ve FCM token
  silinir. (iOS APNs satırı da aynı yolla pasifleştirilir: `ApnsRegistrar.unregister`.)
- Ön planda gelen mesaj yerel bildirim olarak gösterilir; arka plan/kapalıyken sistem gösterir.
- Dokunuş: iOS ile aynı hat (`PushNotificationService.handleNotificationTap` → `PushTapRouter`).
- Kanallar (`default`, `important`, `silent`, `pdks`, `announcements`) uygulama açılışında/kayıtta
  kullanıcı dilinde oluşturulur; anahtarlar `push.channel.*` (tr/en/de; it → İngilizce yedek).

## Sunucu (FCM v1 gönderici) sözleşmesi

- Hedef: `user_devices.token` (FCM kayıt token'ı) — `platform = 'android'` ve `active = true` satırları.
  `platform = 'ios'` satırları APNs ile gitmeye devam eder.
- `message.token = <token>`; `notification.title/body` doldur; `android.notification.channel_id` ver
  (`default` | `important` | `silent`; verilmezse `default`). `android.priority = HIGH` önemli bildirimlerde.
- Yönlendirme verisi **`data`** içinde, iOS'taki üst düzey özel anahtarlarla aynı adlarla ve **string** değerlerle:
  `action_url` (öncelikli), `route`, `deep_link`, `screen`, `entity_type`, `entity_id`, `type`.
  İsteğe bağlı: `channel_id` (ön plan yerel bildiriminin kanalı).
- `UNREGISTERED` / `INVALID_ARGUMENT` yanıtında ilgili satırı `active=false` yap.
- `user_devices` için şema değişikliği GEREKMEZ (mevcut kolonlar yeterli).
