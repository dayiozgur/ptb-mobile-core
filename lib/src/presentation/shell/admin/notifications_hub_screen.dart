import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

String _t(String key, [Map<String, dynamic>? params]) =>
    sl<LocalizationService>().translate(key, params: params);

/// Admin — Bildirim Merkezi görüntüleyici ekranı (salt-okuma).
///
/// Web portal `notifications-hub` özelliğinin mobil karşılığı. Web hub'ı bir
/// gönderim formu + gönderilen geçmişi sunar; mobil v1 **yalnız gönderilen
/// yayınları** (broadcasts) listeler — gönderim/işlem mobilde sunulmaz.
/// [AdminNotificationsHubService] üzerinden geçerli kullanıcının gönderdiği
/// yayınlar (RLS-scoped, en yeni önce) alınır; toplu gönderimler tek satırda
/// alıcı sayısıyla gösterilir. Satıra dokununca mesaj detay bottom-sheet'inde
/// açılır.
class NotificationsHubScreen extends StatefulWidget {
  const NotificationsHubScreen({super.key});

  @override
  State<NotificationsHubScreen> createState() => _NotificationsHubScreenState();
}

class _NotificationsHubScreenState extends State<NotificationsHubScreen> {
  List<SentBroadcastRow> _rows = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows =
          await sl<AdminNotificationsHubService>().listRecentBroadcasts();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _t('admin.broadcasts.load_failed');
        _loading = false;
      });
    }
  }

  // ── Tür paleti (web badge sınıflarıyla eşleşir) ──────────────────────────────

  Color _typeColor(String? type) {
    switch (type?.toUpperCase()) {
      case 'SUCCESS':
        return const Color(0xFF059669); // yeşil
      case 'WARNING':
      case 'ALERT':
        return const Color(0xFFD97706); // amber
      case 'ERROR':
        return const Color(0xFFDC2626); // kırmızı
      case 'SYSTEM':
        return const Color(0xFF7C3AED); // mor (primary)
      case 'REMINDER':
      case 'INFO':
        return const Color(0xFF2563EB); // mavi
      default:
        return const Color(0xFF2563EB);
    }
  }

  String _typeLabel(String? type) {
    switch (type?.toUpperCase()) {
      case 'INFO':
      case 'SUCCESS':
      case 'WARNING':
      case 'ERROR':
      case 'SYSTEM':
      case 'ALERT':
      case 'REMINDER':
        return _t('admin.broadcasts.type_${type!.toLowerCase()}');
      default:
        return type ?? '—';
    }
  }

  /// Date and time in the UI language.
  String _formatDateTime(DateTime? d) =>
      d == null ? '' : DateFormat.yMd().add_Hm().format(d.toLocal());

  // ── UI ──────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _t('admin.broadcasts.title'),
      showBackButton: true,
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return _buildMessage(context, Icons.error_outline, _error!, retry: true);
    }
    if (_rows.isEmpty) {
      return _buildMessage(context, Icons.notifications_none_outlined,
          _t('admin.broadcasts.empty'));
    }

    // CRITICAL: ListView (bounded) — kaydırma içinde unbounded Flex YOK.
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpacing.md),
        itemCount: _rows.length,
        separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, i) => _buildCard(context, _rows[i]),
      ),
    );
  }

  Widget _buildCard(BuildContext context, SentBroadcastRow r) {
    final typeColor = _typeColor(r.notificationType);
    return AppCard(
      variant: AppCardVariant.outlined,
      onTap: () => _showSheet(context, r),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            (r.title == null || r.title!.trim().isEmpty)
                ? _t('common.untitled')
                : r.title!.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.body.copyWith(fontWeight: FontWeight.w700),
          ),
          if (r.message != null && r.message!.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              r.message!.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.subhead
                  .copyWith(color: AppColors.secondaryLabel(context)),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _pill(typeColor, _typeLabel(r.notificationType)),
              _pill(
                  const Color(0xFF6B7280),
                  _t('admin.broadcasts.recipient_count',
                      {'count': r.recipientCount})),
              if (r.createdAt != null)
                Text(
                  _formatDateTime(r.createdAt),
                  style: AppTypography.caption1
                      .copyWith(color: AppColors.secondaryLabel(context)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pill(Color color, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: AppTypography.caption1
            .copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }

  // ── Detay bottom-sheet (salt-okunur) ──────────────────────────────────────

  void _showSheet(BuildContext context, SentBroadcastRow r) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface(Theme.of(context).brightness),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              Text(
                (r.title == null || r.title!.trim().isEmpty)
                    ? _t('common.untitled')
                    : r.title!.trim(),
                style:
                    AppTypography.title3.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  _pill(_typeColor(r.notificationType),
                      _typeLabel(r.notificationType)),
                  _pill(
                      const Color(0xFF6B7280),
                      _t('admin.broadcasts.recipient_count',
                          {'count': r.recipientCount})),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (r.firstRecipientName != null &&
                  r.firstRecipientName!.isNotEmpty)
                _infoRow(ctx, Icons.person_outline,
                    _t('admin.broadcasts.recipient'), r.firstRecipientName!),
              if (r.createdAt != null)
                _infoRow(
                    ctx,
                    Icons.event_outlined,
                    _t('admin.broadcasts.sent_at'),
                    _formatDateTime(r.createdAt)),
              const SizedBox(height: AppSpacing.md),
              Text(
                _t('admin.broadcasts.message'),
                style: AppTypography.subhead.copyWith(
                  color: AppColors.secondaryLabel(ctx),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                (r.message == null || r.message!.trim().isEmpty)
                    ? _t('admin.broadcasts.no_message')
                    : r.message!.trim(),
                style: AppTypography.body,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _infoRow(
      BuildContext context, IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.secondaryLabel(context)),
          const SizedBox(width: AppSpacing.sm),
          Text(
            '$label: ',
            style: AppTypography.subhead
                .copyWith(color: AppColors.secondaryLabel(context)),
          ),
          Expanded(
            child: Text(
              value,
              style:
                  AppTypography.subhead.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage(BuildContext context, IconData icon, String message,
      {bool retry = false}) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: AppColors.secondaryLabel(context)),
          const SizedBox(height: AppSpacing.md),
          Text(
            message,
            style: AppTypography.body
                .copyWith(color: AppColors.secondaryLabel(context)),
          ),
          if (retry) ...[
            const SizedBox(height: AppSpacing.md),
            TextButton(onPressed: _load, child: Text(_t('common.retry'))),
          ],
        ],
      ),
    );
  }
}
