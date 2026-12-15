import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide FormField;
import 'package:protoolbag_core/protoolbag_core.dart';

import '../ess/ess_common.dart';

/// **Fiş/Fatura Tara → Masraf** — kamera/galeriden fiş/fatura oku (on-device
/// OCR, bulut YOK), Türk fiş alanlarını çıkar, `hr_expense` masraf formunu
/// ön-doldur. Onay/düzeltme gerçek formda yapılır; aritmetik uyarılar form
/// üstünde banner olarak gösterilir (doğruluk için kullanıcı kontrolü şart).
class ScanExpenseScreen extends StatefulWidget {
  const ScanExpenseScreen({super.key});

  @override
  State<ScanExpenseScreen> createState() => _ScanExpenseScreenState();

  /// OCR sonucunu `hr_expense` form alanlarına eşler (title/amount/
  /// expense_date/description). Saf — test edilebilir.
  static Map<String, dynamic> expenseSeed(ReceiptScanResult r) {
    final desc = <String>[];
    if (r.documentNo != null) desc.add('Fiş/Belge No: ${r.documentNo}');
    if (r.taxNumber != null) desc.add('VKN/TCKN: ${r.taxNumber}');
    for (final v in r.vatLines) {
      final rate = v.rate != null ? '%${v.rate}' : 'KDV';
      final amt = v.amount != null ? v.amount!.toStringAsFixed(2) : '';
      desc.add('KDV $rate: $amt');
    }
    if (r.time != null) desc.add('Saat: ${r.time}');
    return <String, dynamic>{
      'title': (r.merchant ?? '').trim().isNotEmpty ? r.merchant : 'Masraf',
      if (r.total != null) 'amount': r.total,
      if (r.date != null) 'expense_date': r.date,
      'description': desc.join(' • '),
    };
  }

  /// Düşük-güvenle okunan alanlar için insan-okunur uyarılar (form üstünde
  /// banner). `fieldConfidence` (0..1) parser'da hesaplanıyordu ama UI'da hiç
  /// gösterilmiyordu — kullanıcı hangi alanı kontrol edeceğini bilsin. Saf.
  static List<String> lowConfidenceNotices(ReceiptScanResult r,
      {double threshold = 0.6}) {
    const labels = <String, String>{
      'total': 'Tutar',
      'subTotal': 'Ara toplam',
      'date': 'Tarih',
      'taxNumber': 'VKN/TCKN',
      'merchant': 'İşletme',
      'documentNo': 'Belge No',
    };
    final out = <String>[];
    r.fieldConfidence.forEach((key, value) {
      if (value < threshold) {
        final label = labels[key] ?? key;
        out.add('$label düşük güvenle okundu — kontrol edin.');
      }
    });
    return out;
  }
}

class _ScanExpenseScreenState extends State<ScanExpenseScreen> {
  bool _busy = false;

  Future<void> _scan(DocumentScanSource source) async {
    setState(() => _busy = true);
    ReceiptScanResult? result;
    try {
      result = await DocumentScanner().scan(source: source);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${essT('expense.scan_error', 'Tarama hatası')}: $e'),
        ));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) return; // iptal

    if (result.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(essT('expense.scan_empty',
            'Could not read the receipt - you can enter the details manually')),
      ));
      _openForm(result);
      return;
    }

    // Onay/düzeltme adımı: okunan alanları (düşük-güven kırmızı işaretli)
    // forma aktarmadan ÖNCE kullanıcı kontrol edip düzeltir (kartvizit paritesi).
    final reviewed = await showModalBottomSheet<ReceiptScanResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ReceiptReviewSheet(result: result!),
    );
    if (!mounted || reviewed == null) return; // iptal → forma gitme
    _openForm(reviewed);
  }

  void _openForm(ReceiptScanResult r) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => EntityFormScreen(
        typeCode: 'hr_expense',
        seedValues: ScanExpenseScreen.expenseSeed(r),
        // Aritmetik uyarılar + düşük-güven alan uyarıları birlikte (kullanıcı
        // OCR sonucunu güvenle kontrol etsin — kartvizit "kontrol et" paritesi).
        notices: [...r.warnings, ...ScanExpenseScreen.lowConfidenceNotices(r)],
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: essT('expense.scan_title', 'Scan receipt / invoice'),
      showBackButton: true,
      onBack: () => Navigator.of(context).maybePop(),
      child: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          AppCard(
            child: Padding(
              padding: AppSpacing.cardInsets,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.receipt_long_outlined,
                          color: AppColors.primary, size: 22),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        essT('expense.scan_hint_title', 'Frame the receipt'),
                        style: AppTypography.headline,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    essT(
                        'expense.scan_hint',
                        'Amount, VAT and date are read automatically. Processed on the device - '
                            'the image is not sent to a server. Check the result in the form.'),
                    style: AppTypography.footnote
                        .copyWith(color: AppColors.secondaryLabel(context)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: essT('expense.scan_camera', 'Scan with camera'),
            icon: Icons.photo_camera_outlined,
            variant: AppButtonVariant.primary,
            isLoading: _busy,
            onPressed: _busy ? null : () => _scan(DocumentScanSource.camera),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: essT('expense.scan_gallery', 'Choose from gallery'),
            icon: Icons.photo_library_outlined,
            variant: AppButtonVariant.secondary,
            onPressed: _busy ? null : () => _scan(DocumentScanSource.gallery),
          ),
        ],
      ),
    );
  }
}

/// Fiş/fatura OCR sonucunu forma aktarmadan ÖNCE gösteren onay/düzeltme sheet'i
/// (kartvizit `_QuickAddSheet` paritesi). Düşük-güvenle okunan alanlar (fieldConf
/// < eşik) kırmızı işaretli; kullanıcı düzeltir → düzeltilmiş [ReceiptScanResult]
/// döner (iptal → null). Ham OCR metni genişletilebilir bölümde görünür.
class _ReceiptReviewSheet extends StatefulWidget {
  final ReceiptScanResult result;
  const _ReceiptReviewSheet({required this.result});

  @override
  State<_ReceiptReviewSheet> createState() => _ReceiptReviewSheetState();
}

class _ReceiptReviewSheetState extends State<_ReceiptReviewSheet> {
  late final _merchant =
      TextEditingController(text: widget.result.merchant ?? '');
  late final _total = TextEditingController(
      text: widget.result.total?.toStringAsFixed(2) ?? '');
  late final _date = TextEditingController(text: widget.result.date ?? '');
  late final _taxNo =
      TextEditingController(text: widget.result.taxNumber ?? '');

  @override
  void dispose() {
    _merchant.dispose();
    _total.dispose();
    _date.dispose();
    _taxNo.dispose();
    super.dispose();
  }

  bool _low(String key) => (widget.result.fieldConfidence[key] ?? 1.0) < 0.6;

  void _apply() {
    final r = widget.result;
    final t = _total.text.trim().replaceAll(',', '.');
    Navigator.of(context).pop(ReceiptScanResult(
      merchant: _merchant.text.trim().isEmpty ? null : _merchant.text.trim(),
      total: t.isEmpty ? null : double.tryParse(t),
      date: _date.text.trim().isEmpty ? null : _date.text.trim(),
      taxNumber: _taxNo.text.trim().isEmpty ? null : _taxNo.text.trim(),
      subTotal: r.subTotal,
      vatLines: r.vatLines,
      time: r.time,
      documentNo: r.documentNo,
      rawText: r.rawText,
      fieldConfidence: r.fieldConfidence,
      warnings: r.warnings,
      fieldBoxes: r.fieldBoxes,
      imagePath: r.imagePath,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    return Padding(
      padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md,
          MediaQuery.of(context).viewInsets.bottom + AppSpacing.md),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(Icons.receipt_long_outlined,
                  size: 18, color: AppColors.primary),
              const SizedBox(width: AppSpacing.sm),
              Text(essT('expense.review_title', 'Scanned receipt details'),
                  style: AppTypography.headline),
            ]),
            const SizedBox(height: 2),
            Text(
                essT('expense.review_hint',
                    'Check and correct the details. Red fields were read with low confidence.'),
                style: AppTypography.caption1
                    .copyWith(color: AppColors.secondaryLabel(context))),
            if (r.imagePath != null && r.fieldBoxes.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              _ReceiptOverlay(
                imagePath: r.imagePath!,
                boxes: r.fieldBoxes,
                lowKeys: {
                  for (final k in r.fieldBoxes.keys)
                    if ((r.fieldConfidence[k] ?? 1.0) < 0.6) k
                },
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            _field(_merchant, essT('expense.f_merchant', 'Merchant'),
                _low('merchant')),
            const SizedBox(height: AppSpacing.sm),
            _field(_total, essT('expense.f_total', 'Amount'), _low('total'),
                numeric: true),
            const SizedBox(height: AppSpacing.sm),
            _field(_date, essT('expense.f_date', 'Date (yyyy-mm-dd)'),
                _low('date')),
            const SizedBox(height: AppSpacing.sm),
            _field(_taxNo, essT('expense.f_taxno', 'VKN / TCKN'),
                _low('taxNumber')),
            if (r.warnings.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              for (final w in r.warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 15, color: AppColors.warning),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text(w,
                            style: AppTypography.caption1
                                .copyWith(color: AppColors.warning))),
                  ]),
                ),
            ],
            if (r.rawText.trim().isNotEmpty)
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: Text(essT('expense.raw_text', 'Okunan ham metin'),
                      style: AppTypography.footnote),
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: AppColors.surface(Theme.of(context).brightness),
                        borderRadius:
                            BorderRadius.circular(AppSpacing.radiusSm),
                      ),
                      child: Text(r.rawText, style: AppTypography.caption1),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            FilledButton(
              onPressed: _apply,
              child: Text(essT('expense.to_form', 'Forma Aktar')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label, bool low,
      {bool numeric = false}) {
    return TextField(
      controller: c,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      decoration: InputDecoration(
        labelText: low ? '⚠ $label' : label,
        isDense: true,
        border: const OutlineInputBorder(),
        enabledBorder: low
            ? const OutlineInputBorder(
                borderSide: BorderSide(color: AppColors.error))
            : const OutlineInputBorder(),
        helperText: low
            ? essT('expense.low_conf', 'Low confidence - please check')
            : null,
        helperStyle: low ? const TextStyle(color: AppColors.error) : null,
      ),
    );
  }
}

/// Taranan fiş görüntüsü + üstünde okunan alanların bounding-box'ları
/// (MOB-14). Kutular OCR piksel-koordinatındadır; görüntü ekran genişliğine
/// sığdırılır ve kutular AYNI ölçekle çizilir. Düşük-güven alan kırmızı,
/// güvenli yeşil. Görüntü çözülemezse sessizce gizlenir.
class _ReceiptOverlay extends StatefulWidget {
  final String imagePath;
  final Map<String, OcrLine> boxes;
  final Set<String> lowKeys;
  const _ReceiptOverlay({
    required this.imagePath,
    required this.boxes,
    required this.lowKeys,
  });

  @override
  State<_ReceiptOverlay> createState() => _ReceiptOverlayState();
}

class _ReceiptOverlayState extends State<_ReceiptOverlay> {
  ui.Image? _img;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.imagePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (mounted) setState(() => _img = frame.image);
    } catch (_) {
      // Görüntü okunamadıysa overlay atlanır — alan düzenleme yine çalışır.
    }
  }

  @override
  void dispose() {
    _img?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = _img;
    if (img == null || img.width == 0 || img.height == 0) {
      return const SizedBox.shrink();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      child: AspectRatio(
        aspectRatio: img.width / img.height,
        child: CustomPaint(
          painter: _ReceiptBoxPainter(img, widget.boxes, widget.lowKeys),
        ),
      ),
    );
  }
}

class _ReceiptBoxPainter extends CustomPainter {
  final ui.Image image;
  final Map<String, OcrLine> boxes;
  final Set<String> lowKeys;
  _ReceiptBoxPainter(this.image, this.boxes, this.lowKeys);

  static const _low = Color(0xFFEB5757); // kırmızı — düşük güven
  static const _ok = Color(0xFF27AE60); // yeşil — güvenli

  @override
  void paint(Canvas canvas, Size size) {
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    if (iw == 0 || ih == 0) return;
    final scale = size.width / iw; // fit-width
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, iw, ih),
      Rect.fromLTWH(0, 0, size.width, ih * scale),
      Paint(),
    );
    for (final e in boxes.entries) {
      final b = e.value;
      final color = lowKeys.contains(e.key) ? _low : _ok;
      final rect = Rect.fromLTRB(
          b.left * scale, b.top * scale, b.right * scale, b.bottom * scale);
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(3));
      canvas.drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.fill
            ..color = color.withValues(alpha: 0.12));
      canvas.drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _ReceiptBoxPainter old) =>
      old.image != image || old.boxes != boxes || old.lowKeys != lowKeys;
}
