import 'dart:async' show unawaited;

import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Bir CRM kişisi (`public.contacts` satırı).
class Contact {
  final String id;
  final String firstName;
  final String lastName;
  final String? email;
  final String? phone;
  final String? title;
  final String? companyId;
  final String? notes;

  const Contact({
    required this.id,
    this.firstName = '',
    this.lastName = '',
    this.email,
    this.phone,
    this.title,
    this.companyId,
    this.notes,
  });

  String get displayName {
    final n = [firstName, lastName].where((s) => s.isNotEmpty).join(' ');
    if (n.isNotEmpty) return n;
    // email BOŞ STRING (non-null) olabilir → `email ?? '—'` bunu yakalamıyordu,
    // sonuç '' → `.characters.first` StateError (liste crash). Guard'la.
    final e = email;
    if (e != null && e.trim().isNotEmpty) return e.trim();
    return '—';
  }

  factory Contact.fromJson(Map<String, dynamic> j) => Contact(
        id: j['id'] as String,
        firstName: j['first_name'] as String? ?? '',
        lastName: j['last_name'] as String? ?? '',
        email: j['email'] as String?,
        phone: j['phone'] as String?,
        title: j['title'] as String?,
        companyId: j['company_id'] as String?,
        notes: j['notes'] as String?,
      );
}

/// Bir aktivite feed satırı (`fn_crm_activity_feed`).
class CrmActivity {
  final String id;
  final String? type;
  final String subject;
  final DateTime? occurredAt;
  final String? outcome;
  final String? notes;

  const CrmActivity({
    required this.id,
    required this.subject,
    this.type,
    this.occurredAt,
    this.outcome,
    this.notes,
  });

  factory CrmActivity.fromJson(Map<String, dynamic> j) => CrmActivity(
        id: j['activity_id']?.toString() ?? '',
        type: j['activity_type'] as String?,
        subject: j['subject'] as String? ?? '—',
        occurredAt: j['occurred_at'] != null
            ? DateTime.tryParse(j['occurred_at'].toString())
            : null,
        outcome: j['outcome'] as String?,
        notes: j['notes'] as String?,
      );
}

/// **CRM Contacts servisi** — `public.contacts` (tenant-scoped, RLS) üzerinde
/// ara/listele/gör/ekle + kişiye bağlı aktivite feed'i (`fn_crm_activity_feed`)
/// ve aktivite loglama (`fn_crm_log_activity`). CRM'e özgü (gerçek FK tablosu,
/// entity-engine dışı).
class ContactsService {
  SupabaseClient get _sb => sl<SupabaseClient>();
  String? get _tenantId => sl<TenantService>().currentTenantId;

  /// Kişileri listele (isteğe bağlı arama: ad/soyad/e-posta/telefon).
  Future<List<Contact>> list({String? query, int limit = 100}) async {
    try {
      var q = _sb
          .from('contacts')
          .select('id, first_name, last_name, email, phone, title, '
              'company_id, notes')
          .eq('active', true);
      final t = _tenantId;
      if (t != null) q = q.eq('tenant_id', t);
      final search = query?.trim();
      if (search != null && search.isNotEmpty) {
        q = q.or('first_name.ilike.%$search%,last_name.ilike.%$search%,'
            'email.ilike.%$search%,phone.ilike.%$search%');
      }
      final res = await q.order('first_name', ascending: true).limit(limit);
      return (res as List)
          .map((e) => Contact.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      // Rethrown: the list shows "could not load" / "no access" instead of
      // "no contacts found" (an RLS-filtered result is still an empty list).
      Logger.error('contacts list hata', e);
      rethrow;
    }
  }

  Future<Contact?> get(String id) async {
    try {
      final res = await _sb
          .from('contacts')
          .select('id, first_name, last_name, email, phone, title, '
              'company_id, notes')
          .eq('id', id)
          .maybeSingle();
      if (res == null) return null;
      return Contact.fromJson(Map<String, dynamic>.from(res));
    } catch (e) {
      Logger.error('contact get hata', e);
      return null;
    }
  }

  static const String _kContactCreateOp = 'crm_contact_create';

  /// Offline-replay handler'ını kaydet — kuyruktaki kişi-ekleme insert'ini
  /// yeniden oynatır. (Entity-form zaten çekirdek submitEntity ile
  /// offline-aware; contacts bespoke tablo, kendi handler'ı.)
  ///
  /// Called at the start of the app, so that a contact queued in an earlier
  /// run is sent too. The core has synchronised once before this app could
  /// register: ask for it again.
  void registerOfflineReplay() {
    if (!sl.isRegistered<OfflineSyncService>()) return;
    final sync = sl<OfflineSyncService>()
      ..registerHandler(_kContactCreateOp, replayCreate);
    unawaited(sync.syncPendingOperations());
  }

  /// Replays a queued contact insert. The client names the row
  /// (`contacts.id` = the queue's request id): a second send of an insert whose
  /// answer was lost hits the primary key and counts as done; any other unique
  /// violation is refused for good ([OfflineWriteRejected]).
  Future<bool> replayCreate(PendingOperation op) async {
    final data = op.data['insert'];
    if (data is Map) {
      final row = ClientRowId.withId(Map<String, dynamic>.from(data), op);
      await ClientRowId.insertOnce(() async {
        await _sb.from('contacts').insert(row);
      }, what: 'contact (${op.id})');
    }
    return true; // success → removed from the queue
  }

  /// Yeni kişi ekle. Online → hemen yaz + id döner. Offline → kuyruğa al
  /// (iyimser 'offline-queued' döner; bağlantı gelince otomatik senkronize).
  Future<String?> create({
    required String firstName,
    String? lastName,
    String? email,
    String? phone,
    String? title,
    String? company,
    String? notes,
  }) async {
    final uid = _sb.auth.currentUser?.id;
    // Firma serbest-metin (kartvizitten) — contacts'ta company_id FK var ama
    // serbest-metin kolonu yok → notes'a "Firma: X" olarak yaz (kaybolmasın).
    final noteParts = <String>[
      if (company != null && company.trim().isNotEmpty)
        'Firma: ${company.trim()}',
      if (notes != null && notes.trim().isNotEmpty) notes.trim(),
    ];
    final insert = <String, dynamic>{
      'tenant_id': _tenantId,
      'organization_id': sl<OrganizationService>().currentOrganizationId,
      'first_name': firstName.trim(),
      if (lastName != null && lastName.trim().isNotEmpty)
        'last_name': lastName.trim(),
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (noteParts.isNotEmpty) 'notes': noteParts.join('\n'),
      // Tenant-geneli görünür (select-RLS 'tenant' şubesi).
      'visibility': 'tenant',
      'active': true,
      'created_by': uid,
    };

    // OFFLINE fallback: bağlantı yoksa kuyruğa al, iyimser dön.
    if (sl.isRegistered<ConnectivityService>() &&
        sl.isRegistered<OfflineSyncService>() &&
        sl<ConnectivityService>().isOffline) {
      await sl<OfflineSyncService>().addOperation(
        type: PendingOperationType.create,
        entityType: _kContactCreateOp,
        data: {'insert': insert},
      );
      Logger.info('Offline: contact create queued');
      return 'offline-queued';
    }

    try {
      final res =
          await _sb.from('contacts').insert(insert).select('id').single();
      return (res as Map)['id'] as String?;
    } catch (e) {
      Logger.error('contact create hata', e);
      return null;
    }
  }

  /// Mevcut bir kişiyi güncelle. Boş-string alanlar NULL'a çevrilir (temizleme).
  /// `contacts` tablosunda `updated_by` yok → yalnız `updated_at` damgalanır.
  Future<bool> update(
    String id, {
    String? firstName,
    String? lastName,
    String? email,
    String? phone,
    String? title,
    String? notes,
  }) async {
    String? norm(String? v) =>
        (v == null || v.trim().isEmpty) ? null : v.trim();
    final patch = <String, dynamic>{
      'updated_at': DateTime.now().toUtc().toIso8601String()
    };
    if (firstName != null) patch['first_name'] = firstName.trim();
    if (lastName != null) patch['last_name'] = norm(lastName);
    if (email != null) patch['email'] = norm(email);
    if (phone != null) patch['phone'] = norm(phone);
    if (title != null) patch['title'] = norm(title);
    if (notes != null) patch['notes'] = norm(notes);
    try {
      await _sb.from('contacts').update(patch).eq('id', id);
      return true;
    } catch (e) {
      Logger.error('contact update hata', e);
      return false;
    }
  }

  /// Kişiye bağlı aktivite feed'i (`fn_crm_activity_feed(p_entity_id)`).
  Future<List<CrmActivity>> activityFeed(String contactId) async {
    try {
      final res = await _sb
          .rpc('fn_crm_activity_feed', params: {'p_entity_id': contactId});
      return ((res as List?) ?? const [])
          .map((e) => CrmActivity.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      Logger.error('activity feed hata', e);
      rethrow;
    }
  }

  /// Kişiye aktivite logla (`fn_crm_log_activity`).
  Future<bool> logActivity({
    required String subject,
    String activityType = 'call',
    String? notes,
    String? contactId,
    String? contactName,
  }) async {
    try {
      await _sb.rpc('fn_crm_log_activity', params: {
        'p_subject': subject.trim(),
        'p_activity_type': activityType,
        if (notes != null && notes.trim().isNotEmpty) 'p_notes': notes.trim(),
        if (contactId != null) 'p_related_contact_id': contactId,
        if (contactName != null) 'p_related_contact_name': contactName,
      });
      return true;
    } catch (e) {
      Logger.error('log activity hata', e);
      return false;
    }
  }
}
