import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_crm/features/contacts/contacts_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A queued contact insert is sent with the request id as `contacts.id`
/// ("the client names the row"): a second send hits the primary key and counts
/// as done; another unique violation is refused for good.
class _Insert extends Fake implements PostgrestFilterBuilder<dynamic> {
  _Insert(this.error);
  final Object? error;

  Future<dynamic> _f() =>
      error != null ? Future<dynamic>.error(error!) : Future<dynamic>.value(null);

  @override
  Future<R> then<R>(FutureOr<R> Function(dynamic value) onValue,
          {Function? onError}) =>
      _f().then(onValue, onError: onError);
}

class _Table extends Fake implements SupabaseQueryBuilder {
  _Table(this.sent, this.error);
  final List<Map<String, dynamic>> sent;
  final Object? error;

  @override
  PostgrestFilterBuilder<dynamic> insert(Object values,
      {bool defaultToNull = true}) {
    sent.add(Map<String, dynamic>.from(values as Map));
    return _Insert(error);
  }
}

class _Client extends Fake implements SupabaseClient {
  _Client(this.error);
  final Object? error;
  final List<Map<String, dynamic>> sent = [];

  @override
  SupabaseQueryBuilder from(String table) {
    expect(table, 'contacts');
    return _Table(sent, error);
  }
}

void main() {
  const requestUuid = '6f1c2a9e-4b7d-4c1a-9e55-0a1b2c3d4e5f';

  PendingOperation op({String? idempotencyKey = requestUuid}) => PendingOperation(
        id: 'op-1',
        type: PendingOperationType.create,
        entityType: 'crm_contact_create',
        data: const {
          'insert': {'tenant_id': 't1', 'first_name': 'Ada'},
        },
        createdAt: DateTime.parse('2026-12-03T09:00:00.000'),
        idempotencyKey: idempotencyKey,
      );

  Future<_Client> withClient(Object? error) async {
    final c = _Client(error);
    if (sl.isRegistered<SupabaseClient>()) await sl.unregister<SupabaseClient>();
    sl.registerSingleton<SupabaseClient>(c);
    return c;
  }

  tearDown(() async {
    if (sl.isRegistered<SupabaseClient>()) await sl.unregister<SupabaseClient>();
  });

  test('inserted under the request id', () async {
    final c = await withClient(null);
    expect(await ContactsService().replayCreate(op()), isTrue);
    expect(c.sent.single, {'tenant_id': 't1', 'first_name': 'Ada', 'id': requestUuid});
  });

  test('second send (primary key 23505) → done', () async {
    await withClient(const PostgrestException(
        message: 'duplicate key value violates unique constraint "contacts_pkey"',
        details: 'Key (id)=(x) already exists.',
        code: '23505'));
    expect(await ContactsService().replayCreate(op()), isTrue);
  });

  test('another unique violation → refused for good', () async {
    await withClient(const PostgrestException(
        message: 'duplicate key value violates unique constraint "other_key"',
        code: '23505'));
    await expectLater(ContactsService().replayCreate(op()),
        throwsA(isA<OfflineWriteRejected>()));
  });

  test('no uuid key (older build) → no id; an ordinary error is thrown',
      () async {
    final c = await withClient(null);
    await ContactsService().replayCreate(op(idempotencyKey: null));
    expect(c.sent.single.containsKey('id'), isFalse);
    await withClient(const PostgrestException(message: 'timeout', code: '57014'));
    await expectLater(ContactsService().replayCreate(op()),
        throwsA(isA<PostgrestException>()));
  });
}
