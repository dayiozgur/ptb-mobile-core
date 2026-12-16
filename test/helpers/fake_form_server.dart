import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_fakes.dart';

/// A small in-memory stand-in for what creating a record touches: the
/// `form-submit` function, `form_submissions`, `status_definitions` and
/// `generate_entity_code`. It keeps rows, so a test can ask "how many records
/// are there?" instead of "which calls were made?".
///
/// As on the server: `form-submit` writes an ANSWER (`is_standalone: false`,
/// no code) and answers a repeated `clientRequestId` with the first row; an
/// update that row-level security hides changes nothing and is no error.
class FakeFormServer {
  FakeFormServer(this.h) {
    when(() => h.functions.invoke('form-submit', body: any(named: 'body')))
        .thenAnswer((inv) async {
      final body = inv.namedArguments[#body] as Map;
      bodies.add(Map<String, dynamic>.from(body));
      final answer = _submit(body);
      if (loseSubmitAnswer) throw Exception('connection lost');
      return FunctionResponse(data: answer, status: 200);
    });
    when(() => h.client.from('form_submissions'))
        .thenAnswer((_) => _Submissions(this));
    when(() => h.client.from('status_definitions'))
        .thenAnswer((_) => _Statuses(this));
    when(() => h.client.rpc<dynamic>('generate_entity_code',
        params: any(named: 'params'))).thenAnswer((inv) {
      codeCalls++;
      final error = codeError;
      if (error != null) return FakeFilterBuilder<dynamic>(error: error);
      final p = inv.namedArguments[#params] as Map;
      final row = rows[p['p_submission_id']]!;
      row['code'] ??= 'REC-000${rows.length}';
      return FakeFilterBuilder<dynamic>(result: row['code']);
    });
  }

  final SupabaseHarness h;
  final Map<String, Map<String, dynamic>> rows = {};
  final Map<String, String> _byRequest = {};

  final List<Map<String, dynamic>> bodies = [];
  final List<Map<String, dynamic>> updates = [];
  int codeCalls = 0;

  /// Status `form-submit` gives the answer; a draft gets `draft`.
  String submittedStatus = 'open';
  String? initialStatus = 'new';

  /// Further statuses of the type, besides [initialStatus].
  List<String> otherStatuses = const [];

  Object? statusError;

  Object? updateError;
  Object? codeError;
  bool updateHiddenByRls = false;

  /// `form-submit` stores the form, but its answer never arrives.
  bool loseSubmitAnswer = false;

  /// The update is applied, but its answer never arrives.
  bool loseUpdateAnswer = false;

  Iterable<Map<String, dynamic>> get records =>
      rows.values.where((r) => r['is_standalone'] == true);

  late String _last;

  Map<String, dynamic> _submit(Map<dynamic, dynamic> body) {
    final request = body['clientRequestId'] as String?;
    final known = body['submissionId'] as String? ?? _byRequest[request];
    if (known == null) {
      _last = 'sub-${rows.length + 1}';
      if (request != null) _byRequest[request] = _last;
      rows[_last] = {
        'id': _last,
        'tenant_id': 'tenant-1',
        'entity_type': body['entityType'],
        'is_standalone': false,
        'status': body['action'] == 'save' ? 'draft' : submittedStatus,
        'code': null,
        'reviewed_at': null,
      };
    } else {
      _last = known;
    }
    return {
      'success': true,
      'data': {
        'submissionId': _last,
        'status': rows[_last]!['status'],
        if (known != null) 'deduplicated': true,
      },
    };
  }
}

/// The read of the first status asks for `code`, the read for a waiting
/// record for the whole list.
class _Statuses extends FakeQueryBuilder {
  _Statuses(this.server);

  final FakeFormServer server;

  @override
  PostgrestFilterBuilder<PostgrestList> select([String columns = '*']) {
    final first = server.initialStatus;
    return FakeFilterBuilder<PostgrestList>(
      error: server.statusError,
      result: columns == 'code'
          ? (first == null ? null : {'code': first})
          : <Map<String, dynamic>>[
              if (first != null)
                {'code': first, 'is_initial': true, 'tenant_id': 'tenant-1'},
              for (final code in server.otherStatuses)
                {'code': code, 'is_initial': false, 'tenant_id': 'tenant-1'},
            ],
    );
  }
}

class _Submissions extends FakeQueryBuilder {
  _Submissions(this.server);

  final FakeFormServer server;

  @override
  PostgrestFilterBuilder<PostgrestList> select([String columns = '*']) =>
      FakeFilterBuilder<PostgrestList>(
          result: Map<String, dynamic>.of(server.rows[server._last]!));

  @override
  PostgrestFilterBuilder<dynamic> update(Map values) {
    server.updates.add(Map<String, dynamic>.from(values));
    final error = server.updateError;
    if (error != null) return FakeFilterBuilder<dynamic>(error: error);
    final row = server.rows[server._last]!;
    if (server.updateHiddenByRls || row['is_standalone'] == true) {
      return FakeFilterBuilder<dynamic>(result: <Map<String, dynamic>>[]);
    }
    row.addAll(Map<String, dynamic>.from(values));
    if (server.loseUpdateAnswer) {
      return FakeFilterBuilder<dynamic>(error: Exception('connection lost'));
    }
    return FakeFilterBuilder<dynamic>(
        result: [Map<String, dynamic>.of(row)]);
  }
}
