import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/supabase_fakes.dart';

class _MockCache extends Mock implements CacheManager {}

/// form-submit answers refused values with HTTP 200:
/// `{success: true, data: {valid: false, errors: {<code>: [text]}}}`.
/// That is NOT a saved record.
void main() {
  const refused = {
    'success': true,
    'data': {
      'valid': false,
      'errors': {
        'amount': ['Amount must be at least 1'],
        'reason': ['Reason is required'],
      },
    },
  };

  group('FormSubmitAnswer.read', () {
    test('saved answer → the data', () {
      final data = FormSubmitAnswer.read({
        'success': true,
        'data': {'submissionId': 's1'},
      });
      expect(data['submissionId'], 's1');
    });

    test('valid:false → FormSubmitRefused with the field texts', () {
      expect(
        () => FormSubmitAnswer.read(refused),
        throwsA(isA<FormSubmitRefused>()
            .having((e) => e.fieldErrors['amount'], 'amount',
                ['Amount must be at least 1'])
            .having((e) => e.fieldErrors.keys, 'codes', ['amount', 'reason'])),
      );
    });

    test('success:false and a non-map stay plain errors', () {
      expect(() => FormSubmitAnswer.read({'success': false, 'error': 'x'}),
          throwsA(isA<Exception>()));
      expect(() => FormSubmitAnswer.read('nope'), throwsA(isA<Exception>()));
    });
  });

  group('EntityDataService', () {
    late SupabaseHarness h;
    late EntityDataService service;

    setUp(() {
      h = SupabaseHarness();
      service = EntityDataService(supabase: h.client, cacheManager: _MockCache());
    });

    test('submitEntity: a refused answer is thrown, nothing counts as saved',
        () async {
      h.stubFunction('form-submit', data: refused);
      await expectLater(
        service.submitEntity(
          templateId: 't',
          values: const {'amount': 0},
          entityType: 'hr_expense',
        ),
        throwsA(isA<FormSubmitRefused>()),
      );
    });

    test('replaySubmit: a refused entry is final (rejected, notice), not retried',
        () async {
      h.stubFunction('form-submit', data: refused);
      final op = PendingOperation(
        id: 'op-9',
        type: PendingOperationType.create,
        entityType: kEntitySubmitOpType,
        data: const {
          'templateId': 't',
          'values': {'amount': 0},
          'entityType': 'hr_expense',
        },
        createdAt: DateTime.parse('2026-12-16T09:00:00.000'),
      );
      await expectLater(
        service.replaySubmit(op),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.invalid)),
      );
    });

    group('list scope', () {
      Future<List<String>> calls(String type) async {
        service.setTenant('t1');
        h.stubFrom('form_submissions', result: <Map<String, dynamic>>[]);
        await service.listEntities(
          EntityTypeConfig(id: 'c', code: type, name: type),
        );
        return [
          for (final c in h.queryByTable['form_submissions']!.calls)
            '${c.memberName.toString()}${c.positionalArguments}'
        ];
      }

      test('hr_expense / hr_advance also read sent forms (not draft)', () async {
        for (final type in ['hr_expense', 'hr_advance']) {
          final c = await calls(type);
          expect(c.any((e) => e.contains('is_standalone.eq.true,status.neq.draft')),
              isTrue,
              reason: type);
          expect(c.any((e) => e.contains('[is_standalone, true]')), isFalse,
              reason: type);
        }
      });

      test('other types stay standalone-only', () async {
        final c = await calls('ppm_task');
        expect(c.any((e) => e.contains('[is_standalone, true]')), isTrue);
        expect(c.any((e) => e.contains('status.neq.draft')), isFalse);
      });
    });
  });

  test('GenericEntity: a sent form (is_standalone false) is not standalone', () {
    expect(
      GenericEntity.fromSubmission({'id': 'a', 'is_standalone': false})
          .isStandalone,
      isFalse,
    );
    expect(GenericEntity.fromSubmission({'id': 'a'}).isStandalone, isTrue);
  });
}
