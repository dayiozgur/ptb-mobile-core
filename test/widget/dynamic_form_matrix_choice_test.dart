import 'dart:async';

import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../helpers/widget_test_helpers.dart';

void main() {
  FormTemplate template({
    bool required = false,
    Map<String, dynamic>? metadata,
  }) =>
      FormTemplate.fromJson({
        'id': 't',
        'code': 'ppe',
        'name': 'PPE',
        'form_sections': [
          {
            'id': 's',
            'code': 'main',
            'title': 'Main',
            'sort_order': 1,
            'form_fields': [
              {
                'id': 'f1',
                'code': 'check',
                'label': 'Check',
                'field_type': 'matrix_input',
                'is_required': required,
                'sort_order': 1,
                'options': {
                  'rows': [
                    {'label': 'Helmet', 'value': 'helmet'},
                    'goggles',
                  ],
                  'cols': [
                    {'label': 'Ok', 'value': 'ok'},
                    {'label': 'Missing', 'value': 'missing'},
                  ],
                },
                if (metadata != null) 'metadata': metadata,
              },
            ],
          },
        ],
      });

  late Map<String, String> table;
  late StreamController<AppLocale> locales;

  setUp(() {
    table = {};
    locales = StreamController<AppLocale>.broadcast();
    final loc = MockLocalizationService();
    when(() => loc.translate(any())).thenAnswer((i) {
      final key = i.positionalArguments.first as String;
      return table[key] ?? key;
    });
    when(() => loc.currentLocale).thenReturn(AppLocale.english);
    when(() => loc.localeStream).thenAnswer((_) => locales.stream);
    registerFake<LocalizationService>(loc);
  });

  tearDown(() async {
    await locales.close();
    await sl.reset();
  });

  Future<void> pump(
    WidgetTester tester, {
    FormTemplate? tpl,
    Map<String, dynamic>? initial,
    bool viewMode = false,
    void Function(Map<String, dynamic>)? onSubmit,
    Size size = const Size(320, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicFormWidget(
            template: tpl ?? template(),
            viewMode: viewMode,
            initialValues: initial,
            onSubmit: onSubmit,
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Finder text(String v) => find.text(v, findRichText: true);
  Finder radio(String row, String col) =>
      find.byKey(ValueKey('matrix-choice-$row-$col'));

  testWidgets('renders a radio group per row on a small phone',
      (tester) async {
    await pump(tester);
    expect(text('Helmet'), findsOneWidget);
    expect(text('goggles'), findsOneWidget);
    expect(find.byType(Radio<String>), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecting keeps the other rows; value is an object',
      (tester) async {
    Map<String, dynamic>? submitted;
    await pump(tester,
        initial: const {'check': {'goggles': 'missing'}},
        onSubmit: (v) => submitted = v);

    await tester.tap(radio('helmet', 'ok'));
    await tester.pump();
    await tester.tap(find.text('Kaydet'));
    await tester.pump();

    expect(submitted?['check'], {'goggles': 'missing', 'helmet': 'ok'});
  });

  testWidgets('a stored JSON text value is shown selected', (tester) async {
    await pump(tester, initial: const {'check': '{"helmet":"missing"}'});
    final r = tester.widget<AppRadioListTile<String>>(radio('helmet', 'missing'));
    expect(r.groupValue, 'missing');
    final other = tester.widget<AppRadioListTile<String>>(radio('goggles', 'ok'));
    expect(other.groupValue, isNull);
  });

  testWidgets('required: a partly answered matrix shows the message',
      (tester) async {
    Map<String, dynamic>? submitted;
    await pump(tester,
        tpl: template(required: true),
        initial: const {'check': {'helmet': 'ok'}},
        onSubmit: (v) => submitted = v);
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    expect(submitted, isNull);
    expect(text('Bu alan zorunludur'), findsOneWidget);

    await tester.tap(radio('goggles', 'ok'));
    await tester.pump();
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    expect(submitted?['check'], {'helmet': 'ok', 'goggles': 'ok'});
  });

  testWidgets('read-only shows the chosen label per row, dash if none',
      (tester) async {
    await pump(tester,
        viewMode: true, initial: const {'check': {'helmet': 'ok'}});
    expect(find.byType(Radio<String>), findsNothing);
    expect(
        tester.widget<Text>(find.byKey(const ValueKey('matrix-choice-read-helmet'))).data,
        'Ok');
    expect(
        tester.widget<Text>(find.byKey(const ValueKey('matrix-choice-read-goggles'))).data,
        '—');
  });

  testWidgets('translated row and choice labels; stored values stay',
      (tester) async {
    table = {'k.row.helmet': 'Hard hat', 'k.col.ok': 'Present'};
    await pump(tester,
        tpl: template(metadata: {
          'i18n': {
            'rows': {'helmet': 'k.row.helmet'},
            'columns': {'ok': 'k.col.ok'},
          },
        }),
        viewMode: true,
        initial: const {'check': {'helmet': 'ok'}});
    expect(text('Hard hat'), findsOneWidget);
    expect(text('Helmet'), findsNothing);
    expect(
        tester.widget<Text>(find.byKey(const ValueKey('matrix-choice-read-helmet'))).data,
        'Present');
  });

  testWidgets('a grid matrix is not treated as a choice matrix',
      (tester) async {
    final tpl = FormTemplate.fromJson({
      'id': 't',
      'code': 'g',
      'name': 'G',
      'form_sections': [
        {
          'id': 's',
          'code': 'main',
          'title': 'Main',
          'sort_order': 1,
          'form_fields': [
            {
              'id': 'f1',
              'code': 'grid',
              'label': 'Grid',
              'field_type': 'matrix_input',
              'sort_order': 1,
              'options': {
                'rows': ['a'],
                'cols': ['x'],
              },
              'metadata': {
                'columns': [
                  {'key': 'note', 'label': 'Note', 'type': 'text'}
                ],
              },
            },
          ],
        },
      ],
    });
    await pump(tester, tpl: tpl);
    expect(find.byType(Radio<String>), findsNothing);
    expect(text('Note'), findsOneWidget);
  });
}
