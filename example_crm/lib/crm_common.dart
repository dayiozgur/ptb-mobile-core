import 'package:flutter/widgets.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// CRM ekranları için ortak i18n yardımcısı.
///
/// Anahtar bulunamazsa (`translate` anahtarın kendisini geri döndürür)
/// Türkçe [fallback] gösterilir — böylece DB seed'i gecikse bile UI güvenli
/// biçimde Türkçe görünür.
String crmT(String key, String fallback) {
  final v = sl<LocalizationService>().translate(key);
  return v == key ? fallback : v;
}

/// [crmT] + `{{param}}` yer tutucu ikamesi (web ngx-translate biçimi).
///
/// Çekirdek `translate(params:)` tek-süslü `{x}` biçimini değiştirir; web
/// anahtarları ise `{{x}}` taşır. Bu yardımcı her iki biçimi de doldurur.
String crmTp(String key, String fallback, Map<String, Object?> params) {
  var text = crmT(key, fallback);
  params.forEach((k, v) {
    final s = v?.toString() ?? '';
    text = text.replaceAll('{{$k}}', s).replaceAll('{$k}', s);
  });
  return text;
}

/// Boş liste altındaki salt-okunur "Örnek veriyle dene" ipucu (web teklifi;
/// mobilde eylem düğmesi YOK). Anahtar `sample_data.mobile.hint`.
Widget crmSampleDataHint() => const SampleDataHint(
      fallback:
          'Henüz kayıt yok mu? Bir yönetici web uygulamasında "Örnek veriyle dene" '
          'seçeneğiyle örnek kayıtlar ekleyebilir; örnekleri istediğiniz zaman '
          "web'den kaldırabilirsiniz.",
    );
