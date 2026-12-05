import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../crm_common.dart';
import 'contact_detail_screen.dart';
import 'contacts_service.dart';
import '../microsoft/ms_people_import.dart';
import '../calendar/crm_agenda_screen.dart';

/// CRM **Kişiler** — ara / listele / hızlı-ekle. `public.contacts` (tenant-scoped).
class ContactsListScreen extends StatefulWidget {
  /// Injectable for tests; defaults to the live service.
  final ContactsService? service;
  const ContactsListScreen({super.key, this.service});

  @override
  State<ContactsListScreen> createState() => _ContactsListScreenState();
}

class _ContactsListScreenState extends State<ContactsListScreen> {
  late final ContactsService _svc = widget.service ?? ContactsService();
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  Object? _error;
  List<Contact> _contacts = [];
  final _rt = RealtimeRefresher();

  @override
  void initState() {
    super.initState();
    _load();
    // Canlı-yenileme: contacts değişince listeyi sessizce tazele (arama korunur).
    _rt.start(
      table: 'contacts',
      onChange: () {
        if (mounted) _load(_searchCtrl.text, true);
      },
    );
  }

  @override
  void dispose() {
    _rt.dispose();
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _suggestFromMicrosoft() async {
    final existing = _contacts
        .map((c) => c.email)
        .where((e) => e != null && e.isNotEmpty)
        .map((e) => e!)
        .toSet();
    final imported = await showMsPeopleImport(context,
        contactsService: _svc, existingEmails: existing);
    if (imported && mounted) _load(_searchCtrl.text);
  }

  Future<void> _load([String? query, bool silent = false]) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final list = await _svc.list(query: query);
      if (mounted) {
        setState(() {
          _contacts = list;
          _error = null;
          _loading = false;
        });
      }
    } catch (e) {
      // A failed silent (realtime) refresh keeps the list already shown.
      if (!mounted || (silent && _error == null && !_loading)) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _load(v));
  }

  Future<void> _quickAdd({CardScanResult? initial}) async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _QuickAddSheet(initial: initial),
    );
    if (created == true) _load(_searchCtrl.text);
  }

  bool _scanning = false;

  /// Kartvizit tara → kaynak seç (kamera/galeri) → OCR → ön-doldurulmuş form.
  Future<void> _scanCard() async {
    if (_scanning) return;
    final source = await showModalBottomSheet<CardScanSource>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: Text(crmT('crm.contact.scan_camera', 'Take with camera')),
              onTap: () => Navigator.of(context).pop(CardScanSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title:
                  Text(crmT('crm.contact.scan_gallery', 'Choose from gallery')),
              onTap: () => Navigator.of(context).pop(CardScanSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    setState(() => _scanning = true);
    try {
      final result = await CardScanner().scan(source: source);
      if (!mounted) return;
      if (result == null) return; // iptal
      if (result.isEmpty) {
        // OCR bir şey okuduysa göster (kullanıcı elle aktarsın); hiç okumadıysa
        // düz uyarı. Her hâlde form açılır.
        final raw = result.rawText.trim();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(raw.isEmpty
              ? crmT('crm.contact.ocr_no_text',
                  'Could not read text from the card — try a clearer photo or enter manually')
              : crmT('crm.contact.ocr_no_parse',
                  'Fields could not be parsed automatically — enter them manually from the scanned text')),
          duration: const Duration(seconds: 3),
        ));
        await _quickAdd(initial: result);
        return;
      }
      await _quickAdd(initial: result);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(crmT('crm.contact.scan_failed',
                'Scan failed — check permissions'))));
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: crmT('crm.contact.list_title', 'Contacts'),
      onBack: () => context.pop(),
      actions: [
        AppIconButton(
          icon: Icons.calendar_month_outlined,
          tooltip: crmT('crm.agenda.title', 'Takvim'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const CrmAgendaScreen()),
          ),
        ),
        AppIconButton(
          icon: Icons.person_search_outlined,
          tooltip: 'Microsoft',
          onPressed: _suggestFromMicrosoft,
        ),
        AppIconButton(
          icon: _scanning
              ? Icons.hourglass_bottom
              : Icons.document_scanner_outlined,
          onPressed: _scanning ? null : _scanCard,
        ),
        AppIconButton(icon: Icons.refresh, onPressed: () => _load()),
      ],
      floatingActionButton: FloatingActionButton(
        onPressed: () => _quickAdd(),
        child: const Icon(Icons.person_add_alt_1),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: TextField(
              controller: _searchCtrl,
              onChanged: _onSearch,
              decoration: InputDecoration(
                hintText: crmT(
                    'crm.contact.search_hint', 'Search: name, email, phone…'),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(_searchCtrl.text),
              child: _buildList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    if (_loading) return const Center(child: AppLoadingIndicator());
    if (_error != null) {
      return AppLoadFailedView(
        error: _error,
        message: crmT('crm.contact.load_failed',
            'The contacts could not be loaded. This does not mean there are none; try again.'),
        onRetry: () => _load(_searchCtrl.text),
      );
    }
    if (_contacts.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 160),
          Center(
            child: AppEmptyState(
                icon: Icons.people_outline,
                title: crmT('crm.contact.not_found', 'Contact not found')),
          ),
          if (_searchCtrl.text.trim().isEmpty) crmSampleDataHint(),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg),
      itemCount: _contacts.length,
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (_, i) {
        final c = _contacts[i];
        return AppCard(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ContactDetailScreen(contactId: c.id))),
            child: Padding(
              padding: AppSpacing.cardInsets,
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                    child: Text(
                      (c.displayName.isNotEmpty
                              ? c.displayName.characters.first
                              : '?')
                          .toUpperCase(),
                      style: TextStyle(color: AppColors.primary),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.displayName, style: AppTypography.subhead),
                        if ((c.title ?? '').isNotEmpty ||
                            (c.email ?? '').isNotEmpty)
                          Text(
                            [c.title, c.email]
                                .where((s) => (s ?? '').isNotEmpty)
                                .join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.caption1.copyWith(
                                color: AppColors.secondaryLabel(context)),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Hızlı kişi ekleme alt-sayfası. [initial] verilirse (kartvizit taraması)
/// alanları ön-doldurur.
class _QuickAddSheet extends StatefulWidget {
  final CardScanResult? initial;
  const _QuickAddSheet({this.initial});

  @override
  State<_QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<_QuickAddSheet> {
  final _svc = ContactsService();
  late final _first =
      TextEditingController(text: widget.initial?.firstName ?? '');
  late final _last =
      TextEditingController(text: widget.initial?.lastName ?? '');
  late final _email = TextEditingController(text: widget.initial?.email ?? '');
  late final _phone = TextEditingController(text: widget.initial?.phone ?? '');
  late final _title = TextEditingController(text: widget.initial?.title ?? '');
  late final _company =
      TextEditingController(text: widget.initial?.company ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _email.dispose();
    _phone.dispose();
    _title.dispose();
    _company.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_first.text.trim().isEmpty || _saving) return;
    setState(() => _saving = true);
    final id = await _svc.create(
      firstName: _first.text,
      lastName: _last.text,
      email: _email.text,
      phone: _phone.text,
      title: _title.text,
      company: _company.text,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (id != null) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              crmT('crm.contact.create_failed', 'Could not add contact.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md,
          MediaQuery.of(context).viewInsets.bottom + AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                  widget.initial != null
                      ? crmT('crm.contact.from_card', 'Contact from Card')
                      : crmT('crm.contact.new', 'New Contact'),
                  style: AppTypography.headline),
              if (widget.initial != null) ...[
                const SizedBox(width: AppSpacing.sm),
                Icon(Icons.document_scanner_outlined,
                    size: 18, color: AppColors.primary),
              ],
            ],
          ),
          if (widget.initial != null) ...[
            const SizedBox(height: 2),
            Text(
                crmT('crm.contact.review_scanned',
                    'Okunan bilgileri kontrol edip kaydedin'),
                style: AppTypography.caption1
                    .copyWith(color: AppColors.secondaryLabel(context))),
          ],
          const SizedBox(height: AppSpacing.md),
          TextField(
              controller: _first,
              decoration: InputDecoration(
                  labelText: crmT('crm.contact.first_name', 'Ad *'),
                  isDense: true,
                  border: const OutlineInputBorder())),
          const SizedBox(height: AppSpacing.sm),
          TextField(
              controller: _last,
              decoration: InputDecoration(
                  labelText: crmT('crm.contact.last_name', 'Last name'),
                  isDense: true,
                  border: const OutlineInputBorder())),
          const SizedBox(height: AppSpacing.sm),
          TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                  labelText: crmT('crm.contact.email', 'E-posta'),
                  isDense: true,
                  border: const OutlineInputBorder())),
          const SizedBox(height: AppSpacing.sm),
          TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                  labelText: crmT('crm.contact.phone', 'Phone'),
                  isDense: true,
                  border: const OutlineInputBorder())),
          const SizedBox(height: AppSpacing.sm),
          TextField(
              controller: _title,
              decoration: InputDecoration(
                  labelText:
                      crmT('crm.contact.title_field', 'Pozisyon / Unvan'),
                  isDense: true,
                  border: const OutlineInputBorder())),
          const SizedBox(height: AppSpacing.sm),
          TextField(
              controller: _company,
              decoration: InputDecoration(
                  labelText: crmT('crm.contact.company', 'Company'),
                  isDense: true,
                  border: const OutlineInputBorder())),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(crmT('crm.common.save', 'Save')),
          ),
        ],
      ),
    );
  }
}
