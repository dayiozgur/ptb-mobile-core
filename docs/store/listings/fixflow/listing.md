# Protoolbag FixFlow — store listing draft

App: `example_fixflow` · draft for the owner, not entered in any console. Rules and limits: [README](../README.md).

## Türkçe

| Field | Text |
|---|---|
| Name / title | Protoolbag FixFlow |
| Subtitle (App Store) | Saha servis ve Talep takibi |
| Short description (Google Play) | Talepler, iş emirleri ve saha çalışması tek uygulamada. |
| Promotional text (App Store) | Talebi açın, fotoğrafını ekleyin, işi başlatın ve bitirin — durum herkes için güncel kalsın. |
| Keywords (App Store) | `talep,arıza,bakım,saha servis,iş emri,teknisyen,sla,servis,onarım,tesis` |
| Category (App Store) | Business (secondary: Productivity) |
| Category (Google Play) | Business (Uygulama; not a game) |
| What's new | Protoolbag FixFlow ilk sürümü: kuruluşunuzun çalışma alanı artık telefonunuzda. |

### Açıklama

```text
Protoolbag FixFlow, arıza ve bakım Taleplerini sahada yönetmek içindir.

Talepler
• Talep listesi ve Talep sayfası: durum, öncelik, Sorumlu, geçmiş.
• Talebin durumunu ilerletme; kurallara uygun geçişler.
• Hizmet süresi (SLA) görünümü: süresi yaklaşan ve geçen Talepler.
• Yorum, iş kaydı (süre), fotoğraf ve dosya ekleme.

İş talepleri ve bakım
• İş talebi oluşturma ve listeleme.
• Planlı bakım listesi.

Sahada
• Saha işini başlatma ve bitirme; uygulama açıkken başlangıç ve bitiş konumu kaydedilir.
• Arızanın ve yapılan işin fotoğrafını çekme; barkod ve QR kod okutma.

Günlük iş
• Onay bekleyenler, bildirim listesi ve özet pano.
• Fotoğraf, konum ve imza alanları olan formlar.

Ayrıca: raporlar, arama ve yapay zekâ asistanı.

Hesap ve güvenlik
• Hesabınızı kuruluşunuzun yöneticisi açar; uygulamadan kayıt olunmaz.
• İsteğe bağlı biyometrik giriş ve iki adımlı doğrulama.
• Türkçe, İngilizce, Almanca ve İtalyanca arayüz; açık ve koyu tema.

Protoolbag, kuruluşunuzun web üzerinde kullandığı çalışma alanının mobil yüzüdür: aynı veriler, aynı yetkiler. Bulut hizmeti olarak sunulur; farklı bir barındırma düzeni proje bazında ele alınır.
```

## English

| Field | Text |
|---|---|
| Name / title | Protoolbag FixFlow |
| Subtitle (App Store) | Field service and requests |
| Short description (Google Play) | Requests, work orders and field work in one app. |
| Promotional text (App Store) | Open the request, add the photo, start and finish the job — the status stays current for everyone. |
| Keywords (App Store) | `request,fault,maintenance,field service,work order,technician,sla,service,repair,facility` |
| Category (App Store) | Business (secondary: Productivity) |
| Category (Google Play) | Business |
| What's new | First release of Protoolbag FixFlow: your organisation's workspace, now on your phone. |

### Description

```text
Protoolbag FixFlow is for managing fault and maintenance requests in the field.

Requests
• Request list and request page: status, priority, owner, history.
• Move a request forward; transitions follow your rules.
• Service-time (SLA) view: requests that are close to or past their time.
• Add comments, work logs (time), photos and files.

Work requests and maintenance
• Create and list work requests.
• Planned maintenance list.

In the field
• Start and finish field work; the start and end position are recorded while the app is open.
• Take photos of the fault and of the work done; scan barcodes and QR codes.

Daily work
• Items waiting for approval, notification list and a summary dashboard.
• Forms with photo, location and signature fields.

Also: reports, search and an AI assistant.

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
