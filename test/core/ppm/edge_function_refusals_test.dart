import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

class _MockCache extends Mock implements CacheManager {}

/// Next Edge Function deploy: `workflow-execute` / `form-submit` answer 403
/// ERR_FORBIDDEN in more cases; `ppm-planner-sync` (user mode) reports
/// `forbidden` per connection.
void main() {
  late SupabaseHarness h;
  setUp(() => h = SupabaseHarness());

  group('ppm-planner-sync', () {
    late PlannerLinkService svc;
    setUp(() => svc = PlannerLinkService(
        supabase: h.client,
        ms: MicrosoftIntegrationService(supabase: h.client)));

    test('forbidden counts are summed and surfaced', () async {
      h.stubFunction('ppm-planner-sync', data: {
        'connections': [
          {'pushed': 2, 'pulled': 1, 'errors': 0, 'forbidden': 3},
          {'pushed': 0, 'pulled': 4, 'errors': 0, 'forbidden': 1},
        ],
      });
      final r = (await svc.syncNow())!;
      expect(r.forbidden, 4);
      expect(r.pulled, 5);
      expect(r.denied, isFalse);
    });

    test('a 403 answer is "denied", not a silent failure', () async {
      h.stubFunction('ppm-planner-sync',
          error: const FunctionException(status: 403, details: {
            'success': false,
            'error': {'code': 'ERR_FORBIDDEN', 'message': 'forbidden'},
          }));
      final r = (await svc.syncNow())!;
      expect(r.denied, isTrue);
    });

    test('sends no event type (empty body)', () async {
      h.stubFunction('ppm-planner-sync', data: {'connections': []});
      await svc.syncNow();
      expect(h.capturedFunctionBody('ppm-planner-sync'), isEmpty);
    });
  });

  group('form-submit', () {
    test('403 ERR_FORBIDDEN reaches the screen as "no permission"', () async {
      h.stubFunction('form-submit',
          error: const FunctionException(status: 403, details: {
            'success': false,
            'error': {'code': 'ERR_FORBIDDEN', 'message': 'issue.edit'},
          }));
      final svc =
          EntityDataService(supabase: h.client, cacheManager: _MockCache());
      Object? caught;
      try {
        await svc.submitEntity(
            templateId: 't-1', values: const {}, entityType: 'ppm_issue');
      } catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(AccessErrors.isDenied(caught), isTrue);
      expect(AccessErrors.actionMessage(caught, fallback: 'failed'),
          isNot('failed'));
      // the body carries no event type (form-submit decides events itself)
      final body = h.capturedFunctionBody('form-submit')!;
      expect(body.keys.any((k) => k.toLowerCase().contains('event')), isFalse);
    });
  });

  test('no mobile code calls workflow-execute or sends a client event type',
      () {
    final offenders = <String>[];
    final dirs = [
      'lib',
      for (final d in Directory('.').listSync().whereType<Directory>())
        if (d.path.contains('example')) '${d.path}/lib',
    ];
    for (final dir in dirs) {
      final root = Directory(dir);
      if (!root.existsSync()) continue;
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final src = f.readAsStringSync();
        if (src.contains("'workflow-execute'") ||
            src.contains('"workflow-execute"') ||
            RegExp(r"""['"](event_type|eventType|trigger_event)['"]\s*:""")
                .hasMatch(src)) {
          offenders.add(f.path);
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'workflow-execute accepts only entity_update from clients '
            '(next deploy); review these callers');
  });
}
