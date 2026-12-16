import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Amount field reads the typed text in the locale (never null, never another
/// number) and a refused form-submit answer shows at the field / at the top.
void main() {
  FormTemplate template() => FormTemplate.fromJson({
        'id': 't',
        'code': 'expense_form',
        'name': 'Expense',
        'form_sections': [
          {
            'id': 's',
            'code': 'main',
            'title': 'Main',
            'sort_order': 1,
            'form_fields': [
              {
                'id': 'f1',
                'code': 'amount',
                'label': 'Amount',
                'field_type': 'currency',
                'sort_order': 1,
              },
            ],
          },
        ],
      });

  late String? previousLocale;
  setUp(() {
    previousLocale = Intl.defaultLocale;
    Intl.defaultLocale = 'tr_TR';
  });
  tearDown(() => Intl.defaultLocale = previousLocale);

  Future<void> pump(
    WidgetTester tester, {
    void Function(Map<String, dynamic>)? onSubmit,
    Map<String, List<String>> serverErrors = const {},
  }) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicFormWidget(
            template: template(),
            onSubmit: onSubmit,
            serverErrors: serverErrors,
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Future<void> typeAndSave(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byType(ElevatedButton).first);
    await tester.pump();
  }

  testWidgets('"1.500,00" in tr is sent as the number 1500', (tester) async {
    Map<String, dynamic>? sent;
    await pump(tester, onSubmit: (v) => sent = v);
    await typeAndSave(tester, '1.500,00');
    expect(sent, {'amount': 1500});
  });

  testWidgets('"1.500" in tr is 1500, not 1.5', (tester) async {
    Map<String, dynamic>? sent;
    await pump(tester, onSubmit: (v) => sent = v);
    await typeAndSave(tester, '1.500');
    expect(sent, {'amount': 1500});
  });

  testWidgets('unreadable text: visible error, nothing sent, text kept',
      (tester) async {
    Map<String, dynamic>? sent;
    await pump(tester, onSubmit: (v) => sent = v);
    await typeAndSave(tester, '1.5');
    expect(sent, isNull);
    expect(find.text('Enter a valid number'), findsOneWidget);
    expect(find.text('1.5'), findsOneWidget);
  });

  testWidgets('server refusal: text at the field; unknown field at the top',
      (tester) async {
    await pump(tester, serverErrors: {
      'amount': ['Amount must be at least 1'],
      'ghost': ['Hidden rule failed'],
    });
    expect(find.text('Amount must be at least 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('form-server-errors')), findsOneWidget);
    expect(find.text('Hidden rule failed'), findsOneWidget);
  });
}
