import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Form texts from `metadata.i18n` — the contract the web reads
/// (`libs/@ptb/forms` → `form-i18n.ts`) and migrations 190971 / 190975 wrote
/// on the system forms. A row without a key, or a key without a translation,
/// keeps its literal.
void main() {
  // A system form as PostgREST returns it (nested select of the service).
  Map<String, dynamic> templateJson() => {
        'id': 't1',
        'code': 'ticket-default-v1',
        'name': 'Varsayilan Talep Formu',
        'description': 'Genel talep',
        'metadata': {
          'icon': 'ticket',
          'i18n': {
            'name': 'fixflow.form.ticket_default.name',
            'description': 'fixflow.form.ticket_default.description',
          },
        },
        'form_sections': [
          {
            'id': 's1',
            'form_template_id': 't1',
            'code': 'general',
            'title': 'Genel Bilgiler',
            'description': 'Talebin ozeti',
            'sort_order': 1,
            'metadata': {
              'i18n': {
                'title': 'fixflow.form.section.general.title',
                'description': 'fixflow.form.section.general.description',
              },
            },
            'form_fields': [
              {
                'id': 'f1',
                'code': 'subject',
                'label': 'Konu',
                'placeholder': 'Kisa bir baslik',
                'help_text': 'En fazla 120 karakter',
                'field_type': 'text',
                'sort_order': 1,
                'validation_rules': {
                  'regex': r'^\S',
                  'regexMessage': 'Bosluk ile baslayamaz',
                },
                'metadata': {
                  'i18n': {
                    'label': 'fixflow.form.field.subject.label',
                    'placeholder': 'fixflow.form.field.subject.placeholder',
                    'help_text': 'fixflow.form.field.subject.help',
                    'regex_message': 'fixflow.form.field.subject.regex',
                  },
                },
              },
              {
                'id': 'f2',
                'code': 'channel',
                'label': 'Kanal',
                'field_type': 'select',
                'sort_order': 2,
                'options': {
                  'type': 'static',
                  'items': [
                    {'value': 'phone', 'label': 'Telefon'},
                    {'value': 'email', 'label': 'E-posta'},
                    {'value': 'whatsapp', 'label': 'WhatsApp'},
                  ],
                },
                'metadata': {
                  'i18n': {
                    'label': 'fixflow.form.field.channel.label',
                    'options': {
                      'phone': 'fixflow.form.option.phone',
                      'email': 'fixflow.form.option.email',
                    },
                  },
                },
              },
              {
                'id': 'f3',
                'code': 'tenant_note',
                'label': 'Bizim Notumuz',
                'field_type': 'text',
                'sort_order': 3,
                // tenant-authored: no keys.
                'metadata': {'hint': 'x'},
              },
            ],
          },
        ],
      };

  const english = <String, String>{
    'fixflow.form.ticket_default.name': 'Default request form',
    'fixflow.form.ticket_default.description': 'General request',
    'fixflow.form.section.general.title': 'General',
    'fixflow.form.section.general.description': 'Summary of the request',
    'fixflow.form.field.subject.label': 'Subject',
    'fixflow.form.field.subject.placeholder': 'A short title',
    'fixflow.form.field.subject.help': 'At most 120 characters',
    'fixflow.form.field.subject.regex': 'Must not start with a space',
    'fixflow.form.field.channel.label': 'Channel',
    'fixflow.form.option.phone': 'Phone',
    'fixflow.form.option.email': 'E-mail',
  };

  String? lookupIn(Map<String, String> table, String key) => table[key];

  group('row keys', () {
    test('rowI18nKey reads a non-empty string key and nothing else', () {
      expect(rowI18nKey({'i18n': {'label': 'a.b'}}, 'label'), 'a.b');
      expect(rowI18nKey({'i18n': {'label': ''}}, 'label'), isNull);
      expect(rowI18nKey({'i18n': {'label': 7}}, 'label'), isNull);
      expect(rowI18nKey({'i18n': 'broken'}, 'label'), isNull);
      expect(rowI18nKey({'i18n': ['label']}, 'label'), isNull);
      expect(rowI18nKey(const {}, 'label'), isNull);
      expect(rowI18nKey(null, 'label'), isNull);
    });

    test('rowI18nMap keeps string entries only', () {
      expect(
        rowI18nMap({
          'i18n': {
            'options': {'a': 'k.a', 'b': '', 'c': 3},
          },
        }, 'options'),
        {'a': 'k.a'},
      );
      expect(rowI18nMap({'i18n': {'options': 'k'}}, 'options'), isEmpty);
      expect(rowI18nMap(null, 'options'), isEmpty);
    });

    test('templateI18nKeys lists every key of the tree', () {
      final template = FormTemplate.fromJson(templateJson());
      expect(templateI18nKeys(template).toSet(), english.keys.toSet());
    });
  });

  group('section metadata', () {
    test('FormSection.fromJson parses metadata (it was dropped before)', () {
      final template = FormTemplate.fromJson(templateJson());
      expect(
        rowI18nKey(template.sections.single.metadata, 'title'),
        'fixflow.form.section.general.title',
      );
    });

    test('a section without metadata, or with a non-object one, is fine', () {
      final a = FormSection.fromJson({'id': 's', 'title': 'A'});
      final b = FormSection.fromJson({'id': 's', 'title': 'A', 'metadata': []});
      expect(a.metadata, isNull);
      expect(b.metadata, isNull);
    });
  });

  group('applyTemplateI18n', () {
    test('translates template, section, field texts and option labels', () {
      final template = FormTemplate.fromJson(templateJson());
      final shown = applyTemplateI18n(template, (k) => lookupIn(english, k));

      expect(shown.name, 'Default request form');
      expect(shown.description, 'General request');

      final section = shown.sections.single;
      expect(section.title, 'General');
      expect(section.description, 'Summary of the request');

      final subject = section.fields[0];
      expect(subject.label, 'Subject');
      expect(subject.placeholder, 'A short title');
      expect(subject.helpText, 'At most 120 characters');
      expect(subject.validation.regexMessage, 'Must not start with a space');
      expect(subject.validation.regex, r'^\S');

      final channel = section.fields[1];
      expect(channel.label, 'Channel');
      expect(
        channel.options.items.map((o) => o.label).toList(),
        // "whatsapp" has no key: its literal stays (as 190975 left it).
        ['Phone', 'E-mail', 'WhatsApp'],
      );
      // The stored values never change.
      expect(
        channel.options.items.map((o) => o.value).toList(),
        ['phone', 'email', 'whatsapp'],
      );
    });

    test('identity, codes, order and rules are untouched', () {
      final template = FormTemplate.fromJson(templateJson());
      final shown = applyTemplateI18n(template, (k) => lookupIn(english, k));

      expect(shown.id, template.id);
      expect(shown.code, template.code);
      expect(shown.metadata, template.metadata);
      expect(shown.rules, same(template.rules));
      expect(
        shown.allFields.map((f) => f.code).toList(),
        template.allFields.map((f) => f.code).toList(),
      );
      expect(shown.sections.single.metadata, template.sections.single.metadata);
    });

    test('a row without keys is returned as it is (tenant-authored text)', () {
      final template = FormTemplate.fromJson(templateJson());
      final shown = applyTemplateI18n(template, (k) => lookupIn(english, k));
      final note = shown.sections.single.fields[2];
      expect(note.label, 'Bizim Notumuz');
      expect(note, same(template.sections.single.fields[2]));
    });

    test('no translation at all → every literal stays', () {
      final template = FormTemplate.fromJson(templateJson());
      final shown = applyTemplateI18n(template, (_) => null);

      expect(shown.name, 'Varsayilan Talep Formu');
      expect(shown.description, 'Genel talep');
      expect(shown.sections.single.title, 'Genel Bilgiler');
      expect(shown.sections.single.description, 'Talebin ozeti');
      final subject = shown.sections.single.fields[0];
      expect(subject.label, 'Konu');
      expect(subject.placeholder, 'Kisa bir baslik');
      expect(subject.helpText, 'En fazla 120 karakter');
      expect(subject.validation.regexMessage, 'Bosluk ile baslayamaz');
      expect(
        shown.sections.single.fields[1].options.items.map((o) => o.label),
        ['Telefon', 'E-posta', 'WhatsApp'],
      );
    });

    test('a partly translated language mixes translation and literal', () {
      final template = FormTemplate.fromJson(templateJson());
      final partial = {
        'fixflow.form.field.subject.label': 'Betreff',
        'fixflow.form.option.email': '', // empty translation = none
      };
      final shown = applyTemplateI18n(template, (k) => lookupIn(partial, k));
      final subject = shown.sections.single.fields[0];
      expect(subject.label, 'Betreff');
      expect(subject.placeholder, 'Kisa bir baslik');
      expect(
        shown.sections.single.fields[1].options.items.map((o) => o.label),
        ['Telefon', 'E-posta', 'WhatsApp'],
      );
    });

    test('options stored as a bare array are translated too', () {
      final field = FormField.fromJson({
        'id': 'f',
        'code': 'forecast_category',
        'label': 'Forecast',
        'field_type': 'select',
        'options': [
          {'value': 'commit', 'label': 'Commit'},
          {'value': 1, 'label': 'Bir'},
        ],
        'metadata': {
          'i18n': {
            'options': {'commit': 'crm.opt.commit', '1': 'crm.opt.one'},
          },
        },
      });
      final shown = applyFieldI18n(
        field,
        (k) => const {'crm.opt.commit': 'Zusage', 'crm.opt.one': 'Eins'}[k],
      );
      expect(shown.options.items.map((o) => o.label), ['Zusage', 'Eins']);
      // A numeric option value is matched by its text form and kept a number.
      expect(shown.options.items[1].value, 1);
    });

    test('a malformed i18n block never throws and changes nothing', () {
      final field = FormField.fromJson({
        'id': 'f',
        'code': 'c',
        'label': 'Etiket',
        'metadata': {
          'i18n': {'label': 5, 'options': 'x', 'columns': []},
        },
      });
      final shown = applyFieldI18n(field, (_) => 'never used');
      expect(shown.label, 'Etiket');
    });
  });

  group('grid columns', () {
    FormField grid() => FormField.fromJson({
          'id': 'g',
          'code': 'lines',
          'label': 'Kalemler',
          'field_type': 'table_grid',
          'metadata': {
            'minRows': 1,
            'columns': [
              {'key': 'item', 'label': 'Kalem', 'type': 'text'},
              {
                'key': 'unit',
                'label': 'Birim',
                'type': 'select',
                'options': ['adet', 'kg'],
              },
              {'label': 'no key', 'type': 'text'},
            ],
            'i18n': {
              'columns': {'item': 'g.col.item', 'unit': 'g.col.unit'},
              'column_options': {'unit.adet': 'g.opt.piece'},
            },
          },
        });

    test('column labels and select option labels follow their keys', () {
      final shown = applyFieldI18n(
        grid(),
        (k) => const {
          'g.col.item': 'Item',
          'g.col.unit': 'Unit',
          'g.opt.piece': 'pcs',
        }[k],
      );
      final columns = (shown.metadata!['columns'] as List).cast<Map>();
      expect(columns[0]['label'], 'Item');
      expect(columns[1]['label'], 'Unit');
      // Stored option values stay; the shown label rides next to them.
      expect(columns[1]['options'], ['adet', 'kg']);
      expect(columns[1]['optionLabels'], {'adet': 'pcs'});
      expect(columns[2]['label'], 'no key');
      // Row limits and the keys themselves are kept.
      expect(shown.metadata!['minRows'], 1);
      expect(rowI18nMap(shown.metadata, 'columns'), isNotEmpty);
    });

    test('the stored definition is not mutated', () {
      final field = grid();
      applyFieldI18n(field, (k) => 'X');
      final columns = (field.metadata!['columns'] as List).cast<Map>();
      expect(columns[0]['label'], 'Kalem');
      expect(columns[1].containsKey('optionLabels'), isFalse);
    });

    test('without a translation the metadata instance is kept', () {
      final field = grid();
      final shown = applyFieldI18n(field, (_) => null);
      expect(shown, same(field));
    });
  });

  group('formLabelLookupFrom', () {
    test('a translate() that echoes the key means "no translation"', () {
      final lookup = formLabelLookupFrom(
        (key) => const {'a.b': 'Text', 'a.empty': ''}[key] ?? key,
      );
      expect(lookup('a.b'), 'Text');
      expect(lookup('a.missing'), isNull);
      expect(lookup('a.empty'), isNull);
    });
  });
}
