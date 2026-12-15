import 'dart:async';

import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../helpers/widget_test_helpers.dart';

/// The dynamic form shows the texts of the active language where the
/// definition names a keyword (`metadata.i18n`), and the literal otherwise —
/// the same result as the web for the system forms.
void main() {
  FormTemplate template() => FormTemplate.fromJson({
        'id': 't1',
        'code': 'ticket-default-v1',
        'name': 'Varsayilan Talep Formu',
        'form_sections': [
          {
            'id': 's1',
            'code': 'general',
            'title': 'Genel Bilgiler',
            'description': 'Talebin ozeti',
            'sort_order': 1,
            'metadata': {
              'i18n': {
                'title': 'ff.section.general.title',
                'description': 'ff.section.general.description',
              },
            },
            'form_fields': [
              {
                'id': 'f1',
                'code': 'subject',
                'label': 'Konu',
                'help_text': 'En fazla 120 karakter',
                'field_type': 'text',
                'sort_order': 1,
                'metadata': {
                  'i18n': {
                    'label': 'ff.field.subject.label',
                    'help_text': 'ff.field.subject.help',
                  },
                },
              },
              {
                'id': 'f2',
                'code': 'channel',
                'label': 'Kanal',
                'field_type': 'radio',
                'sort_order': 2,
                'options': {
                  'type': 'static',
                  'items': [
                    {'value': 'phone', 'label': 'Telefon'},
                    {'value': 'whatsapp', 'label': 'WhatsApp'},
                  ],
                },
                'metadata': {
                  'i18n': {
                    'label': 'ff.field.channel.label',
                    'options': {'phone': 'ff.option.phone'},
                  },
                },
              },
              {
                'id': 'f3',
                'code': 'tenant_note',
                'label': 'Bizim Notumuz',
                'field_type': 'text',
                'sort_order': 3,
              },
            ],
          },
        ],
      });

  const english = <String, String>{
    'ff.section.general.title': 'General',
    'ff.section.general.description': 'Summary of the request',
    'ff.field.subject.label': 'Subject',
    'ff.field.subject.help': 'At most 120 characters',
    'ff.field.channel.label': 'Channel',
    'ff.option.phone': 'Phone',
  };

  late Map<String, String> table;
  late StreamController<AppLocale> locales;

  setUp(() {
    table = {};
    locales = StreamController<AppLocale>.broadcast();
    final loc = MockLocalizationService();
    when(() => loc.translate(any())).thenAnswer((invocation) {
      final key = invocation.positionalArguments.first as String;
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

  Future<void> pump(WidgetTester tester, {bool viewMode = false}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicFormWidget(
            template: template(),
            viewMode: viewMode,
            initialValues: const {'subject': 'Pump', 'channel': 'phone'},
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Finder text(String value) => find.text(value, findRichText: true);

  testWidgets('keys with a translation are shown translated', (tester) async {
    table = {...english};
    await pump(tester);

    expect(text('General'), findsOneWidget);
    expect(text('Summary of the request'), findsOneWidget);
    expect(text('Subject'), findsOneWidget);
    expect(text('At most 120 characters'), findsOneWidget);
    expect(text('Channel'), findsOneWidget);
    expect(text('Phone'), findsOneWidget);

    // The Turkish literals of the translated rows are gone …
    expect(text('Genel Bilgiler'), findsNothing);
    expect(text('Konu'), findsNothing);
    expect(text('Telefon'), findsNothing);
    // … an option without a key and a tenant-authored field keep theirs.
    expect(text('WhatsApp'), findsOneWidget);
    expect(text('Bizim Notumuz'), findsOneWidget);
  });

  testWidgets('no translation → the literals stay', (tester) async {
    await pump(tester);

    expect(text('Genel Bilgiler'), findsOneWidget);
    expect(text('Talebin ozeti'), findsOneWidget);
    expect(text('Konu'), findsOneWidget);
    expect(text('En fazla 120 karakter'), findsOneWidget);
    expect(text('Kanal'), findsOneWidget);
    expect(text('Telefon'), findsOneWidget);
    // A raw keyword key is never shown.
    expect(find.textContaining('ff.', findRichText: true), findsNothing);
  });

  testWidgets('keywords arriving later re-translate the open form',
      (tester) async {
    await pump(tester);
    expect(text('Konu'), findsOneWidget);

    // The service emits when the keywords are fetched or the language changes.
    table = {...english};
    locales.add(AppLocale.english);
    await tester.pump();
    await tester.pump();

    expect(text('Subject'), findsOneWidget);
    expect(text('Konu'), findsNothing);
    expect(text('Phone'), findsOneWidget);
    // The value typed so far is kept.
    expect(find.widgetWithText(TextField, 'Pump'), findsOneWidget);
  });

  testWidgets('read-only view shows translated label and option label',
      (tester) async {
    table = {...english};
    await pump(tester, viewMode: true);

    expect(text('Subject'), findsOneWidget);
    expect(text('Channel'), findsOneWidget);
    // The stored value "phone" is shown with the translated option label.
    expect(text('Phone'), findsOneWidget);
    expect(text('Telefon'), findsNothing);
  });

  testWidgets('works without a registered localization service',
      (tester) async {
    await sl.reset();
    await pump(tester);
    expect(text('Konu'), findsOneWidget);
  });
}
