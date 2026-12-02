# Protoolbag HR — store listing draft

App: `example_phr` · draft for the owner, not entered in any console. Rules and limits: [README](../README.md).

## Türkçe

| Field | Text |
|---|---|
| Name / title | Protoolbag HR |
| Subtitle (App Store) | Çalışan self servis ve İK |
| Short description (Google Play) | İzin, bordro, mesai ve performans — çalışan ve İK için tek uygulama. |
| Promotional text (App Store) | İzin talebinizi gönderin, bordronuza bakın, iş yerinde giriş-çıkış kaydınızı yapın. |
| Keywords (App Store) | `ik,insan kaynakları,izin,bordro,mesai,puantaj,performans,çalışan,masraf,onay` |
| Category (App Store) | Business (secondary: Productivity) |
| Category (Google Play) | Business (Uygulama; not a game) |
| What's new | Protoolbag HR ilk sürümü: kuruluşunuzun çalışma alanı artık telefonunuzda. |

### Açıklama

```text
Protoolbag HR, çalışanların kendi İK işlemlerini, yöneticilerin onaylarını ve İK ekibinin günlük takibini telefona taşır.

Çalışan
• İzin: bakiyeler, talep oluşturma, taleplerin durumu, ekip izin takvimi.
• Bordrolarım: dönem bordrolarını görüntüleme.
• Mesai: giriş-çıkış kayıtları; iş yeri sınırı içindeyken konumla giriş ve çıkış (yalnızca uygulama açıkken).
• Performans: hedeflerim ve değerlendirmelerim.
• Belgelerim, kişisel verilerime genel bakış ve açık rıza tercihleri.
• İşe başlama görevleri.
• Masraf: fişi tarayın, bilgiler cihazınızda okunup masraf formuna aktarılır.

Yönetici
• Size gelen izin taleplerini ve diğer onayları karara bağlama.
• Değerlendirme sırası.

İK ekibi (yetkiye göre)
• İzin talepleri, izin türleri ve resmî tatiller.
• Performans dönemleri, değerlendirmeler ve yetkinlikler.
• Bordro dönemleri, ücretler, parametreler ve maliyet özeti.
• Pozisyonlar, organizasyon birimleri, işe alıştırma ve işten ayrılış süreçleri.
• Mesai panosu, vardiyalar, puantaj ve puantaj onayları.
• İşe alım: ilanlar, adaylar ve aday süreci.
• İK göstergeleri.

Kimin neyi göreceğini kuruluşunuzun yetkileri belirler: yöneticiler kendi ekiplerini, çalışanlar kendi kayıtlarını görür.

Hesap ve güvenlik
• Hesabınızı kuruluşunuzun yöneticisi açar; uygulamadan kayıt olunmaz.
• İsteğe bağlı biyometrik giriş ve iki adımlı doğrulama.
• Türkçe, İngilizce, Almanca ve İtalyanca arayüz; açık ve koyu tema.

Protoolbag, kuruluşunuzun web üzerinde kullandığı çalışma alanının mobil yüzüdür: aynı veriler, aynı yetkiler. Bulut hizmeti olarak sunulur; farklı bir barındırma düzeni proje bazında ele alınır.
```

## English

| Field | Text |
|---|---|
| Name / title | Protoolbag HR |
| Subtitle (App Store) | Employee self-service and HR |
| Short description (Google Play) | Leave, payslips, attendance and performance — one app for staff and HR. |
| Promotional text (App Store) | Send your leave request, look at your payslip, clock in and out at your workplace. |
| Keywords (App Store) | `hr,human resources,leave,payslip,attendance,timesheet,performance,employee,expenses,approval` |
| Category (App Store) | Business (secondary: Productivity) |
| Category (Google Play) | Business |
| What's new | First release of Protoolbag HR: your organisation's workspace, now on your phone. |

### Description

```text
Protoolbag HR brings employees' own HR tasks, managers' approvals and the HR team's daily follow-up to the phone.

Employee
• Leave: balances, new requests, request status, team leave calendar.
• My payslips: view the payslips of each period.
• Attendance: clock-in and clock-out records; clock in and out by location while you are inside the workplace boundary (only while the app is open).
• Performance: my goals and my reviews.
• My documents, an overview of my personal data and my consent choices.
• Onboarding tasks.
• Expenses: scan a receipt, the details are read on your device and filled into the expense form.

Manager
• Decide the leave requests and other approvals that are waiting for you.
• Review queue.

HR team (by permission)
• Leave requests, leave types and public holidays.
• Performance cycles, reviews and competencies.
• Payroll runs, salaries, parameters and cost summary.
• Positions, organisation units, onboarding and offboarding.
• Attendance board, shifts, timesheets and timesheet approvals.
• Recruitment: postings, candidates and the candidate pipeline.
• HR indicators.

Who sees what is decided by your organisation's permissions: managers see their own team, employees see their own records.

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
