import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

FormField _field({
  Object? options,
  Map<String, dynamic>? metadata,
  String type = 'matrix_input',
}) =>
    FormField.fromJson({
      'id': 'f',
      'code': 'm',
      'label': 'M',
      'field_type': type,
      'options': options,
      'metadata': metadata,
    });

void main() {
  group('matrixChoiceShape', () {
    test('needs rows and cols; plain strings and {label,value} accepted', () {
      expect(matrixChoiceShape(_field(options: {'rows': ['a']})), isNull);
      final s = matrixChoiceShape(_field(options: {
        'rows': ['a', {'label': 'B', 'value': 'b'}],
        'cols': ['x', {'label': 'Y'}],
      }))!;
      expect(s.rows.map((r) => r.value), ['a', 'b']);
      expect(s.rows[1].label, 'B');
      expect(s.cols.map((c) => c.value), ['x', 'Y']);
    });

    test('a grid matrix (metadata.columns) is not a choice matrix', () {
      expect(
        matrixChoiceShape(_field(
          options: {'rows': ['a'], 'cols': ['x']},
          metadata: {
            'columns': [
              {'key': 'a', 'label': 'A', 'type': 'text'}
            ]
          },
        )),
        isNull,
      );
    });

    test('other field types are not choice matrices', () {
      expect(
        matrixChoiceShape(
            _field(type: 'select', options: {'rows': ['a'], 'cols': ['x']})),
        isNull,
      );
    });
  });

  group('value', () {
    test('parse accepts object and JSON text, drops bad answers', () {
      expect(parseMatrixChoiceValue({'a': 'x', 'b': 1, 'c': ''}), {'a': 'x'});
      expect(parseMatrixChoiceValue('{"a":"x"}'), {'a': 'x'});
      expect(parseMatrixChoiceValue('{bad'), isEmpty);
      expect(parseMatrixChoiceValue([1]), isEmpty);
      expect(parseMatrixChoiceValue(null), isEmpty);
    });

    test('complete = every row answered with a valid choice', () {
      final s = matrixChoiceShape(_field(options: {
        'rows': ['a', 'b'],
        'cols': ['x', 'y'],
      }))!;
      expect(isMatrixChoiceComplete(s, {'a': 'x'}), isFalse);
      expect(isMatrixChoiceComplete(s, {'a': 'x', 'b': 'zzz'}), isFalse);
      expect(isMatrixChoiceComplete(s, {'a': 'x', 'b': 'y'}), isTrue);
      expect(isMatrixChoiceComplete(s, '{"a":"x","b":"y"}'), isTrue);
    });
  });

  group('i18n', () {
    test('rows and choices follow metadata.i18n.rows / columns', () {
      final f = _field(options: {
        'rows': ['helmet', 'goggles'],
        'cols': ['ok', 'missing'],
      }, metadata: {
        'i18n': {
          'rows': {'helmet': 'k.row.helmet'},
          'columns': {'ok': 'k.col.ok'},
        },
      });
      expect(fieldI18nKeys(f), containsAll(['k.row.helmet', 'k.col.ok']));
      final shown = applyFieldI18n(
          f, (k) => {'k.row.helmet': 'Hard hat', 'k.col.ok': 'Present'}[k]);
      expect(shown.options.rows.map((r) => r.label), ['Hard hat', 'goggles']);
      expect(shown.options.cols.map((c) => c.label), ['Present', 'missing']);
      expect(shown.options.rows.first.value, 'helmet');
      expect(shown.options.cols.first.value, 'ok');
    });
  });
}
