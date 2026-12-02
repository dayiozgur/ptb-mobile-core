# Protoolbag PMS — store listing draft

App: `example_pms` · draft for the owner, not entered in any console. Rules and limits: [README](../README.md).

## Türkçe

| Field | Text |
|---|---|
| Name / title | Protoolbag PMS |
| Subtitle (App Store) | Site ve alarm izleme |
| Short description (Google Play) | Sitelerinizi, cihazlarınızı ve alarmlarınızı cebinizden izleyin. |
| Promotional text (App Store) | Sitelerinizin durumunu, etkin alarmları ve geçmişi tek ekranda görün; alarmı yerinde onaylayın. |
| Keywords (App Store) | `site izleme,alarm,tesis,cihaz,enerji,soğutma,bakım,pano,harita,rapor` |
| Category (App Store) | Business (secondary: Utilities) |
| Category (Google Play) | Business (Uygulama; not a game) |
| What's new | Protoolbag PMS ilk sürümü: kuruluşunuzun çalışma alanı artık telefonunuzda. |

### Açıklama

```text
Protoolbag PMS, tesislerinizdeki Siteleri ve bağlı cihazları telefonunuzdan izlemenizi sağlar.

İzleme
• İzleme panosu: Sitelerin, cihazların ve alarmların güncel özeti.
• Site listesi ve Site sayfası: veri sağlayıcılar, kontrol cihazları, etkin alarmlar, alarm geçmişi.
• Harita: Sitelerinizi harita üzerinde görün, yakınınızdaki Siteleri bulun.
• Kontrol cihazları ve değişkenler: anlık değerler ve kayıt geçmişi.

Alarmlar
• Etkin alarmlar ve alarm geçmişi, öncelik rengi ve etiketiyle.
• Alarmı onaylama, sıfırlama ve geçici olarak susturma.
• Alarm göstergeleri: zaman çizgisi, ortalama çözüm süresi, en sık alarmlar, yoğunluk haritası.

Günlük iş
• Bildirim listesi ve onay kutusu.
• Fotoğraf, barkod, konum ve imza alanları olan formlar.
• Raporları görüntüleme, kişisel pano, arama ve yapay zekâ asistanı.

Hesap ve güvenlik
• Hesabınızı kuruluşunuzun yöneticisi açar; uygulamadan kayıt olunmaz.
• İsteğe bağlı biyometrik giriş ve iki adımlı doğrulama.
• Türkçe, İngilizce, Almanca ve İtalyanca arayüz; açık ve koyu tema.

Protoolbag, kuruluşunuzun web üzerinde kullandığı çalışma alanının mobil yüzüdür: aynı veriler, aynı yetkiler. Bulut hizmeti olarak sunulur; farklı bir barındırma düzeni proje bazında ele alınır.
```

## English

| Field | Text |
|---|---|
| Name / title | Protoolbag PMS |
| Subtitle (App Store) | Site and alarm monitoring |
| Short description (Google Play) | Watch your Sites, devices and alarms from your pocket. |
| Promotional text (App Store) | See the state of your Sites, the active alarms and their history on one screen; acknowledge an alarm on the spot. |
| Keywords (App Store) | `site monitoring,alarm,facility,device,energy,refrigeration,maintenance,dashboard,map,report` |
| Category (App Store) | Business (secondary: Utilities) |
| Category (Google Play) | Business |
| What's new | First release of Protoolbag PMS: your organisation's workspace, now on your phone. |

### Description

```text
Protoolbag PMS lets you watch the Sites of your facilities and the devices connected to them from your phone.

Monitoring
• Monitoring dashboard: a current summary of Sites, devices and alarms.
• Site list and Site page: data providers, controllers, active alarms, alarm history.
• Map: see your Sites on a map and find the ones near you.
• Controllers and variables: current values and logged history.

Alarms
• Active alarms and alarm history with priority colour and label.
• Acknowledge, reset and temporarily silence an alarm.
• Alarm indicators: timeline, mean time to resolve, most frequent alarms, heat map.

Daily work
• Notification list and approvals inbox.
• Forms with photo, barcode, location and signature fields.
• Report viewing, a personal dashboard, search and an AI assistant.

Account and security
• Your account is created by your organisation's administrator; there is no sign-up in the app.
• Optional biometric sign-in and two-step verification.
• Turkish, English, German and Italian interface; light and dark theme.

Protoolbag is the mobile side of the workspace your organisation uses on the web: the same data, the same permissions. It is offered as a cloud service; a different hosting arrangement is handled per project.
```

## Notes

- The AI assistant line stays only if the owner accepts the consent decision in [privacy.md](privacy.md) (third-party language-model providers). If the assistant is switched off for the store build, delete that line in both languages.
- No prices, hosting-location, supplier or code names are used; "beta" does not appear.
- Limits checked on 2026-12-02: name <= 30, subtitle <= 30, short description <= 80, keywords <= 100, promotional text <= 170, description <= 4000 (all texts above comply).
