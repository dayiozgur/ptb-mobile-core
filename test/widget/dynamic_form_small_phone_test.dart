import 'package:flutter/material.dart' hide FormField;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Fields with a button of their own, in the theme of the apps, on a small
/// phone and with large text.
void main() {
  setUp(() => sl.reset());

  Future<void> show(WidgetTester tester, String type,
      {double width = 320,
      double text = 2,
      Object? value,
      String label = 'Name plate',
      List<String> options = const []}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final form = FormTemplate.fromJson({
      'id': 'f',
      'code': 'f',
      'name': '[AI-TEST]',
      'form_sections': [
        {
          'id': 's',
          'code': 's',
          'title': 'Belt',
          'form_fields': [
            {
              'id': '1',
              'code': 'x',
              'label': label,
              'field_type': type,
              'options': {
                'items': [
                  for (final o in options) {'value': o, 'label': o},
                ],
              },
            },
          ],
        },
      ],
    });
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(text)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: DynamicFormWidget(
                template: form,
                initialValues: {'x': value},
                onSubmit: (_) async {},
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  const stored = {'path': 't1/plate.pdf', 'name': 'plate.pdf'};
  for (final (type, button, value) in [
    ('image', 'Add image', null),
    ('file', 'Add file', null),
    ('file', 'Replace', stored), // the button to remove it stands beside
    ('signature', 'Clear', null),
    ('barcode', 'Scan', null),
    ('qr_scanner', 'Scan', null),
    ('location', 'Use current location', null),
    ('location', 'Update location', {'lat': 38.4, 'lng': 27.1}),
  ]) {
    for (final text in [1.0, 2.0]) {
      testWidgets('$type, "$button", text ${(text * 100).round()} %',
          (tester) async {
        await show(tester, type, text: text, value: value);
        expect(tester.takeException(), isNull);
        expect(find.text(button), findsOneWidget);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }
  }

  testWidgets('stars: all on the page, each with a name', (tester) async {
    await show(tester, 'rating', text: 1, value: 3);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('3 / 5'), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  // A question that is cut cannot be answered.
  const question =
      'Were the filters changed and the door seals checked for cracks?';
  for (final (type, label, options) in [
    ('checkbox', question, const <String>[]),
    ('radio', 'Belt', const [question]),
    ('multiselect', 'Belt', const [question]),
  ]) {
    testWidgets('$type: the whole question can be read', (tester) async {
      await show(tester, type, text: 1, label: label, options: options);
      final text = tester.renderObject<RenderParagraph>(find.text(question));
      expect(text.didExceedMaxLines, isFalse);
    });
  }

  testWidgets('the button to save is at least 48 high', (tester) async {
    // The guideline leaves out what touches the edge of the screen.
    await show(tester, 'text', text: 1);
    expect(tester.getSize(find.widgetWithText(AppButton, 'Save')).height,
        greaterThanOrEqualTo(48));
  });

  testWidgets('the label of a field grows with the text', (tester) async {
    double height() => tester
        .getSize(find.text('Name plate', findRichText: true).first)
        .height;
    await show(tester, 'text', width: 800, text: 1);
    final usual = height();
    await show(tester, 'text', width: 800, text: 2);
    expect(height(), closeTo(usual * 2, 2));
  });
}
