import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/client_row_id.dart';
import '../connectivity/held_writes.dart';
import '../connectivity/offline_sync_service.dart';
import '../di/service_locator.dart';
import '../localization/translate_or.dart';
import '../tenant/tenant_service.dart';
import '../utils/logger.dart';

/// Offline kuyruğunda yorum-ekleme işlemleri için op-tipi anahtarı
/// (OfflineSyncService handler'ı bununla kayıtlanır ve tetiklenir).
const String kCommentCreateOpType = 'comment_create';

/// Bir entity'ye ait tek yorum (`public.comments` satırı).
class EntityComment {
  final String id;
  final String content;
  final String? createdBy;
  final String authorName;
  final DateTime? createdAt;

  const EntityComment({
    required this.id,
    required this.content,
    this.createdBy,
    this.authorName = '—',
    this.createdAt,
  });
}

/// **Generic yorum/tartışma servisi** — herhangi bir entity kaydına
/// (`entity_type` + `entity_id`) yorum listeler/ekler. CRM aktiviteleri, PPM
/// issue tartışmaları ve tüm entity-engine tipleri için ortak primitif.
///
/// `public.comments` tenant-scoped RLS (`tenant_id = get_my_tenant_id()`);
/// insert'te tenant_id + created_by set edilir. Hata durumunda boş döner /
/// null (UI'a fırlatmaz).
class CommentsService {
  final SupabaseClient _supabase;

  CommentsService({required SupabaseClient supabase}) : _supabase = supabase;

  TenantService get _tenant => sl<TenantService>();

  /// Bir entity'nin yorumları (eskiden yeniye). Yazar adları toplu çözülür.
  Future<List<EntityComment>> list(String entityType, String entityId) async {
    try {
      final res = await _supabase
          .from('comments')
          .select('id, content, created_by, created_at')
          .eq('entity_type', entityType)
          .eq('entity_id', entityId)
          .or('active.is.null,active.eq.true')
          .order('created_at', ascending: true);
      final rows = (res as List).cast<Map<String, dynamic>>();
      if (rows.isEmpty) return [];

      // Yazar adlarını toplu çöz (profiles).
      final ids = rows
          .map((r) => r['created_by'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      final names = <String, String>{};
      if (ids.isNotEmpty) {
        try {
          final profs = await _supabase
              .from('profiles')
              .select('id, first_name, last_name, email')
              .inFilter('id', ids);
          for (final p in (profs as List).cast<Map<String, dynamic>>()) {
            final n = [p['first_name'], p['last_name']]
                .whereType<String>()
                .where((s) => s.isNotEmpty)
                .join(' ');
            names[p['id'] as String] =
                n.isNotEmpty ? n : (p['email'] as String? ?? '—');
          }
        } catch (_) {/* isim çözülemezse '—' */}
      }

      return rows
          .map((r) => EntityComment(
                id: r['id'] as String,
                content: r['content'] as String? ?? '',
                createdBy: r['created_by'] as String?,
                authorName: names[r['created_by']] ?? '—',
                createdAt: r['created_at'] != null
                    ? DateTime.tryParse(r['created_at'].toString())
                    : null,
              ))
          .toList();
    } catch (e) {
      // Rethrown: the thread shows "could not load" / "no access" instead of
      // "no comments yet". (Author names stay fail-soft: '—'.)
      Logger.error('comments list ($entityType/$entityId) hata', e);
      rethrow;
    }
  }

  /// Yorum ekle. Başarılıysa eklenen yorumu döner; null = the server did not
  /// take it (the caller keeps the text).
  ///
  /// Without a connection the comment is kept on the phone ([HeldWrites]) and
  /// sent later, behind what was written about the same record before it. It
  /// is given back as it will be stored: same id, same time.
  Future<EntityComment?> add(
    String entityType,
    String entityId,
    String content,
  ) async {
    final text = content.trim();
    if (text.isEmpty) return null;
    EntityComment? comment;
    try {
      await _held.sendOrHold(
        kind: kCommentCreateOpType,
        chain: recordChain(entityType, entityId),
        entityId: entityId,
        data: {
          'entityType': entityType,
          'entityId': entityId,
          'content': text,
        },
        typed: text,
        send: (op) async {
          comment = _own(op.clientRequestId!, text, op.createdAt);
          return replayAddComment(op);
        },
      );
    } catch (e) {
      Logger.error('comment add ($entityType/$entityId) hata', e);
      return null;
    }
    if (comment != null) return comment;
    // Kept without an attempt: the id is the one it waits under.
    final waiting =
        await _held.queue!.pendingInChain(recordChain(entityType, entityId));
    final op = waiting.lastWhere((o) => o.entityType == kCommentCreateOpType);
    return _own(op.clientRequestId ?? op.id, text, op.createdAt);
  }

  EntityComment _own(String id, String text, DateTime at) => EntityComment(
        id: id,
        content: text,
        createdBy: _supabase.auth.currentUser?.id,
        authorName: tOr('common.you', 'You'),
        createdAt: at,
      );

  /// Writes one comment: the first attempt and every later one.
  ///
  /// Written once: the row gets the id of the entry
  /// ([PendingOperation.clientRequestId]). When it reached the server but the
  /// answer was lost, the next attempt hits the primary key and counts as done.
  /// It carries the time it was written, not the time of sending.
  ///
  /// Throws what the server answered; the queue tells a lost connection from
  /// a refusal, and shows the person a refused text to copy.
  Future<bool> replayAddComment(PendingOperation op) async {
    final d = op.data;
    final uid = _supabase.auth.currentUser?.id;
    final at = op.createdAt.toUtc().toIso8601String();
    await ClientRowId.insertOnce(
      () => _supabase.from('comments').insert({
        if (op.clientRequestId != null) 'id': op.clientRequestId,
        'tenant_id': _tenant.currentTenantId,
        'entity_type': d['entityType'] as String,
        'entity_id': d['entityId'] as String,
        'content': d['content'] as String,
        'active': true,
        'created_by': uid,
        'updated_by': uid,
        // Equal, or the web marks the comment as edited.
        'created_at': at,
        'updated_at': at,
      }),
      what: 'comment ${op.clientRequestId}',
    );
    return true;
  }

  /// The queue and the connection the app has registered (none in a test or
  /// an app without them: every comment is then sent directly).
  final HeldWrites _held = HeldWrites();
}
