import 'models/form_field.dart';
import 'models/form_template.dart';

/// Optional translation of a form definition (form_templates, form_sections,
/// form_fields).
///
/// A row keeps its literal text; `metadata.i18n` names a `keywords` key per
/// attribute. Same contract as the web (`libs/@ptb/forms` → `row-i18n.ts`,
/// `form-i18n.ts`):
///
/// ```json
/// form_templates.metadata.i18n = { "name": "<key>", "description": "<key>" }
/// form_sections.metadata.i18n  = { "title": "<key>", "description": "<key>" }
/// form_fields.metadata.i18n    = { "label": "<key>", "placeholder": "<key>",
///                                  "help_text": "<key>", "regex_message": "<key>",
///                                  "options": { "<option value>": "<key>" },
///                                  "columns": { "<column key>": "<key>" },
///                                  "rows": { "<row value>": "<key>" },
///                                  "column_options": { "<column key>.<option value>": "<key>" } }
/// ```
///
/// A row without a key shows its literal, so tenant-authored forms stay as
/// written. A key without a translation falls back to the literal as well.
/// Nothing here writes: the stored rows (and the cached JSON) keep the
/// literals, the translation is applied when the form is shown.

/// Resolves a keyword key to its text in the active language, or `null` when
/// there is no translation.
typedef FormLabelLookup = String? Function(String key);

Map<String, dynamic>? _i18nBlock(Map<String, dynamic>? metadata) {
  final block = metadata?['i18n'];
  return block is Map ? Map<String, dynamic>.from(block) : null;
}

/// The keyword key stored for one attribute of a row, or `null`.
String? rowI18nKey(Map<String, dynamic>? metadata, String attribute) {
  final key = _i18nBlock(metadata)?[attribute];
  return key is String && key.isNotEmpty ? key : null;
}

/// A value → keyword key map stored for one attribute (option labels, grid
/// columns). Entries that are not a non-empty string are left out.
Map<String, String> rowI18nMap(Map<String, dynamic>? metadata, String attribute) {
  final block = _i18nBlock(metadata)?[attribute];
  if (block is! Map) return const {};
  final out = <String, String>{};
  block.forEach((value, key) {
    if (key is String && key.isNotEmpty) out[value.toString()] = key;
  });
  return out;
}

/// Every keyword key a field uses.
List<String> fieldI18nKeys(FormField field) {
  final m = field.metadata;
  return [
    for (final attribute in const [
      'label',
      'placeholder',
      'help_text',
      'regex_message',
    ])
      if (rowI18nKey(m, attribute) != null) rowI18nKey(m, attribute)!,
    ...rowI18nMap(m, 'options').values,
    ...rowI18nMap(m, 'columns').values,
    ...rowI18nMap(m, 'rows').values,
    ...rowI18nMap(m, 'column_options').values,
  ];
}

/// Every keyword key a template, its sections and its fields use.
List<String> templateI18nKeys(FormTemplate template) {
  final keys = <String>[];
  void add(String? key) {
    if (key != null) keys.add(key);
  }

  add(rowI18nKey(template.metadata, 'name'));
  add(rowI18nKey(template.metadata, 'description'));
  for (final section in template.sections) {
    add(rowI18nKey(section.metadata, 'title'));
    add(rowI18nKey(section.metadata, 'description'));
    for (final field in section.fields) {
      keys.addAll(fieldI18nKeys(field));
    }
  }
  return keys;
}

/// The translation of one attribute, or `null` (no key / no translation).
String? _text(
  Map<String, dynamic>? metadata,
  String attribute,
  FormLabelLookup lookup,
) {
  final key = rowI18nKey(metadata, attribute);
  if (key == null) return null;
  final text = lookup(key);
  return text != null && text.isNotEmpty ? text : null;
}

FieldOptions _translateOptions(
  FieldOptions options,
  Map<String, String> keys,
  FormLabelLookup lookup,
) {
  if (keys.isEmpty || options.items.isEmpty) return options;
  var changed = false;
  final items = options.items.map((item) {
    final key = keys[item.value?.toString()];
    final label = key == null ? null : lookup(key);
    if (label == null || label.isEmpty) return item;
    changed = true;
    return item.withLabel(label);
  }).toList();
  return changed ? options.withItems(items) : options;
}

/// Matrix rows / choices of a "one choice per row" matrix: shown labels from
/// `metadata.i18n.rows` (row value → key) and `metadata.i18n.columns` (choice
/// value → key). Stored values stay.
FieldOptions _translateMatrix(
  FieldOptions options,
  Map<String, dynamic>? metadata,
  FormLabelLookup lookup,
) {
  if (options.rows.isEmpty && options.cols.isEmpty) return options;
  // A grid matrix keeps its own column translation.
  if (metadata?['columns'] is List) return options;
  final rows = _translateOptions(
      FieldOptions(items: options.rows), rowI18nMap(metadata, 'rows'), lookup);
  final cols = _translateOptions(FieldOptions(items: options.cols),
      rowI18nMap(metadata, 'columns'), lookup);
  if (identical(rows.items, options.rows) &&
      identical(cols.items, options.cols)) {
    return options;
  }
  return options.withMatrix(rows.items, cols.items);
}

/// Grid column labels and select-option labels from their keys (table_grid /
/// matrix_input, `metadata.columns`). A translated column gets its `label`
/// replaced and, for a select column, an `optionLabels` map (value → shown
/// label) that the grid widget reads; the stored option values stay as they
/// are. `optionLabels` is set on read only, it is never stored.
Map<String, dynamic>? _translateGridColumns(
  Map<String, dynamic>? metadata,
  FormLabelLookup lookup,
) {
  final columns = metadata?['columns'];
  if (metadata == null || columns is! List) return metadata;
  final labelKeys = rowI18nMap(metadata, 'columns');
  final optionKeys = rowI18nMap(metadata, 'column_options');
  if (labelKeys.isEmpty && optionKeys.isEmpty) return metadata;

  var changed = false;
  final translated = columns.map((col) {
    if (col is! Map) return col;
    final colKey = col['key'];
    if (colKey is! String || colKey.isEmpty) return col;

    final labelKey = labelKeys[colKey];
    final label = labelKey == null ? null : lookup(labelKey);

    final optionLabels = <String, String>{};
    final options = col['options'];
    if (options is List) {
      for (final value in options) {
        final key = optionKeys['$colKey.$value'];
        final shown = key == null ? null : lookup(key);
        if (shown != null && shown.isNotEmpty) {
          optionLabels[value.toString()] = shown;
        }
      }
    }

    final hasLabel = label != null && label.isNotEmpty;
    if (!hasLabel && optionLabels.isEmpty) return col;
    changed = true;
    return <String, dynamic>{
      ...Map<String, dynamic>.from(col),
      if (hasLabel) 'label': label,
      if (optionLabels.isNotEmpty) 'optionLabels': optionLabels,
    };
  }).toList();

  return changed ? {...metadata, 'columns': translated} : metadata;
}

/// The field with its translated texts; literals stay where no translation
/// exists. Returns the same instance when nothing is translated.
FormField applyFieldI18n(FormField field, FormLabelLookup lookup) {
  final metadata = field.metadata;
  if (_i18nBlock(metadata) == null) return field;

  final label = _text(metadata, 'label', lookup);
  final placeholder = _text(metadata, 'placeholder', lookup);
  final helpText = _text(metadata, 'help_text', lookup);
  final regexMessage = _text(metadata, 'regex_message', lookup);
  final options = _translateMatrix(
      _translateOptions(field.options, rowI18nMap(metadata, 'options'), lookup),
      metadata,
      lookup);
  final gridMetadata = _translateGridColumns(metadata, lookup);

  final unchanged = label == null &&
      placeholder == null &&
      helpText == null &&
      regexMessage == null &&
      identical(options, field.options) &&
      identical(gridMetadata, metadata);
  if (unchanged) return field;

  return field.copyWith(
    label: label,
    placeholder: placeholder,
    helpText: helpText,
    validation: regexMessage == null
        ? null
        : field.validation.withRegexMessage(regexMessage),
    options: options,
    metadata: gridMetadata,
  );
}

/// The section with its translated title, description and fields.
FormSection applySectionI18n(FormSection section, FormLabelLookup lookup) {
  return section.copyWith(
    title: _text(section.metadata, 'title', lookup),
    description: _text(section.metadata, 'description', lookup),
    fields: section.fields.map((f) => applyFieldI18n(f, lookup)).toList(),
  );
}

/// The template as shown to a user: name, description, sections and fields
/// in the active language where a keyword is named and translated.
FormTemplate applyTemplateI18n(FormTemplate template, FormLabelLookup lookup) {
  return template.copyWith(
    name: _text(template.metadata, 'name', lookup),
    description: _text(template.metadata, 'description', lookup),
    sections:
        template.sections.map((s) => applySectionI18n(s, lookup)).toList(),
  );
}

/// Adapts a `translate(key)` that echoes the key when it has no translation
/// (`LocalizationService.translate`) to a [FormLabelLookup].
FormLabelLookup formLabelLookupFrom(String Function(String key) translate) {
  return (key) {
    final text = translate(key);
    return text.isEmpty || text == key ? null : text;
  };
}
