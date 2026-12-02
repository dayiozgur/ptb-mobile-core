# Protoolbag PEM — store listing draft

App: `example_pem` · draft for the owner, not entered in any console. Rules and limits: [README](../README.md).

## Türkçe

| Field | Text |
|---|---|
| Name / title | Protoolbag PEM |
| Subtitle (App Store) | Enerji izleme ve analiz |
| Short description (Google Play) | Tüketim, sayaçlar, yük profili ve enerji alarmları cebinizde. |
| Promotional text (App Store) | Sitelerinizin tüketimini karşılaştırın, olağan dışı tüketimi ve enerji alarmlarını görün. |
| Keywords (App Store) | `enerji,tüketim,sayaç,yük profili,enerji yönetimi,anomali,alarm,kıyaslama,verimlilik,rapor` |
| Category (App Store) | Business (secondary: Utilities) |
| Category (Google Play) | Business (Uygulama; not a game) |
| What's new | Protoolbag PEM ilk sürümü: kuruluşunuzun çalışma alanı artık telefonunuzda. |

### Açıklama

```text
Protoolbag PEM, enerji yöneticilerinin tüketimi telefondan izlemesi içindir.

İzleme
• Enerji panosu ve enerji kokpiti: tüketimin güncel özeti.
• Tüketim: Site bazında tüketim.
• Site kıyaslama: Sitelerinizi birbiriyle karşılaştırma.
• Yük profili: gün içindeki tüketim eğrisi.
• Sayaçlar: sayaç listesi ve değerleri.

Uyarılar
• Enerji alarmları, öncelik rengi ve etiketiyle.
• Olağan dışı tüketim (anomali) listesi.

Raporlar
• Enerji genel bakış raporunu görüntüleme.

Tarifeler, faturalar, hedefler, karbon hesabı ve kurulum gibi yapılandırma ekranları web uygulamasındadır; mobil uygulama izleme içindir.

Ayrıca: bildirim listesi, onay kutusu, kişisel pano, arama ve yapay zekâ asistanı.

Hesap ve güvenlik
• Hesabınızı kuruluşunuzun yöneticisi açar; uygulamadan kayıt olunmaz.
• İsteğe bağlı biyometrik giriş ve iki adımlı doğrulama.
• Türkçe, İngilizce, Almanca ve İtalyanca arayüz; açık ve koyu tema.

Protoolbag, kuruluşunuzun web üzerinde kullandığı çalışma alanının mobil yüzüdür: aynı veriler, aynı yetkiler. Bulut hizmeti olarak sunulur; farklı bir barındırma düzeni proje bazında ele alınır.
```

## English

| Field | Text |
|---|---|
| Name / title | Protoolbag PEM |
| Subtitle (App Store) | Energy monitoring and analysis |
| Short description (Google Play) | Consumption, meters, load profile and energy alarms in your pocket. |
| Promotional text (App Store) | Compare the consumption of your Sites, see unusual consumption and energy alarms. |
| Keywords (App Store) | `energy,consumption,meter,load profile,energy management,anomaly,alarm,benchmarking,efficiency,report` |
| Category (App Store) | Business (secondary: Utilities) |
| Category (Google Play) | Business |
| What's new | First release of Protoolbag PEM: your organisation's workspace, now on your phone. |

### Description

```text
Protoolbag PEM is for energy managers who watch consumption from the phone.

Monitoring
• Energy dashboard and energy cockpit: a current summary of consumption.
• Consumption by Site.
• Site benchmarking: compare your Sites with each other.
• Load profile: the consumption curve through the day.
• Meters: meter list and values.

Alerts
• Energy alarms with priority colour and label.
• List of unusual consumption (anomalies).

Reports
• View the energy overview report.

Configuration screens such as tariffs, bills, targets, carbon accounting and setup are in the web app; the mobile app is for monitoring.

Also: notification list, approvals inbox, a personal dashboard, search and an AI assistant.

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
