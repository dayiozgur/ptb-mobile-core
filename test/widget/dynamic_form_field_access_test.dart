import 'dart:async';

import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'package:protoolbag_core/src/presentation/dynamic_form/fields/field_scaffold.dart';

import '../helpers/widget_test_helpers.dart';

/// MB-03: the dynamic form honours the person's field rules exactly like the
/// web (`applyFieldAccess` + `stripNonEditable`): hidden = not rendered,
/// read-only = disabled with a "Read-only" label, both left out of the submit.
void main() {
  FormTemplate template() => FormTemplate.fromJson({
        'id': 't',
        'code': 'ticket_form',
        'name': 'Ticket',
        'form_sections': [
          {
            'id': 's',
            'code': 'main',
            'title': 'Main',
            'sort_order': 1,
            'form_fields': [
              {
                'id': 'f1',
                'code': 'title',
                'label': 'Title',
                'field_type': 'text',
                'sort_order': 1,
              },
              {
                'id': 'f2',
                'code': 'cost',
                'label': 'Internal cost',
                'field_type': 'text',
                'sort_order': 2,
              },
              {
                'id': 'f3',
                'code': 'customer',
                'label': 'Customer',
                'field_type': 'text',
                'is_required': true,
                'sort_order': 3,
              },
            ],
          },
          {
            'id': 's2',
            'code': 'secret',
            'title': 'Only hidden fields',
            'sort_order': 2,
            'form_fields': [
              {
                'id': 'f4',
                'code': 'margin',
                'label': 'Margin',
                'field_type': 'text',
                'sort_order': 1,
              },
            ],
          },
        ],
      });

  final rules = FieldAccessRules.parse({
    'ticket': {'cost': 'hidden', 'margin': 'hidden', 'customer': 'readonly'},
  }, 'ticket');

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
    FieldAccessRules access = FieldAccessRules.none,
    Map<String, dynamic>? initial,
    bool viewMode = false,
    void Function(Map<String, dynamic>)? onSubmit,
  }) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicFormWidget(
            template: template(),
            viewMode: viewMode,
            initialValues: initial,
            onSubmit: onSubmit,
            fieldAccess: access,
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Finder text(String v) => find.text(v, findRichText: true);

  AppTextField fieldOf(WidgetTester tester, String label) => tester.widget(
        find.descendant(
          of: find.ancestor(
              of: find.textContaining(label, findRichText: true).first,
              matching: find.byType(FieldScaffold)),
          matching: find.byType(AppTextField),
        ),
      );

  testWidgets('no rule: every field shown and editable (unchanged behaviour)',
      (tester) async {
    await pump(tester, onSubmit: (_) {});
    expect(text('Internal cost'), findsOneWidget);
    expect(text('Margin'), findsOneWidget);
    expect(fieldOf(tester, 'Customer').enabled, isTrue);
    expect(find.byKey(const ValueKey('field-readonly-customer')), findsNothing);
  });

  testWidgets('hidden fields are not rendered; an emptied section disappears',
      (tester) async {
    await pump(tester, access: rules, onSubmit: (_) {});
    expect(text('Title'), findsOneWidget);
    expect(text('Internal cost'), findsNothing);
    expect(text('Margin'), findsNothing);
    expect(text('Only hidden fields'), findsNothing);
  });

  testWidgets('read-only field: disabled, visible label, screen-reader hint',
      (tester) async {
    await pump(tester,
        access: rules, initial: const {'customer': 'ACME'}, onSubmit: (_) {});
    expect(fieldOf(tester, 'Customer').enabled, isFalse);
    expect(fieldOf(tester, 'Title').enabled, isTrue);
    final wrapper = find.byKey(const ValueKey('field-readonly-customer'));
    expect(wrapper, findsOneWidget);
    final sem = tester.widget<Semantics>(wrapper);
    expect(sem.properties.readOnly, isTrue);
    expect(sem.properties.hint, 'Read-only');
    expect(text('Read-only'), findsOneWidget);
  });

  testWidgets('the read-only label follows the keyword', (tester) async {
    table = {'record.field_access.readonly': 'Salt okunur'};
    await pump(tester, access: rules, onSubmit: (_) {});
    expect(text('Salt okunur'), findsOneWidget);
  });

  testWidgets('submit strips hidden and read-only codes (web stripNonEditable)',
      (tester) async {
    Map<String, dynamic>? submitted;
    await pump(tester,
        access: rules,
        initial: const {
          'title': 'Leak',
          'cost': '120',
          'customer': 'ACME',
          'margin': '9',
        },
        onSubmit: (v) => submitted = v);
    await tester.enterText(
        find.descendant(
            of: find.ancestor(
                of: text('Title'), matching: find.byType(FieldScaffold)),
            matching: find.byType(EditableText)),
        'Leak in hall');
    await tester.pump();
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    expect(submitted, {'title': 'Leak in hall'});
  });

  testWidgets('a required read-only field does not block the save',
      (tester) async {
    Map<String, dynamic>? submitted;
    await pump(tester,
        access: rules, initial: const {'title': 'x'}, onSubmit: (v) => submitted = v);
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    expect(submitted, isNotNull);
    expect(text('Bu alan zorunludur'), findsNothing);
  });

  testWidgets('without rules the same form sends every value', (tester) async {
    Map<String, dynamic>? submitted;
    await pump(tester,
        initial: const {'title': 'a', 'cost': '1', 'customer': 'c'},
        onSubmit: (v) => submitted = v);
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    expect(submitted, {'title': 'a', 'cost': '1', 'customer': 'c'});
  });

  testWidgets('view mode: hidden values are not shown even if cached',
      (tester) async {
    await pump(tester,
        access: rules,
        viewMode: true,
        initial: const {'title': 'Leak', 'cost': '120', 'customer': 'ACME'});
    expect(text('Leak'), findsOneWidget);
    expect(text('ACME'), findsOneWidget);
    expect(text('120'), findsNothing);
    expect(text('Internal cost'), findsNothing);
  });

  testWidgets('rules that arrive late hide the field and keep other edits',
      (tester) async {
    Map<String, dynamic>? submitted;
    final tpl = template(); // the screen keeps one template object
    Widget form(FieldAccessRules access) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DynamicFormWidget(
                template: tpl,
                initialValues: const {'title': 'a', 'cost': '1', 'customer': 'c'},
                onSubmit: (v) => submitted = v,
                fieldAccess: access,
              ),
            ),
          ),
        );
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(form(FieldAccessRules.none));
    await tester.enterText(
        find.descendant(
            of: find.ancestor(
                of: text('Title'), matching: find.byType(FieldScaffold)),
            matching: find.byType(EditableText)),
        'edited');
    await tester.pump();
    await tester.pumpWidget(form(rules));
    await tester.pump();
    expect(text('Internal cost'), findsNothing);
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    expect(submitted, {'title': 'edited'});
  });
}
