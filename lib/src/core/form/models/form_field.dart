// Dinamik Form Alanı (Form Field) modelleri
//
// Low-code builder tarafından tasarlanan form alanlarını temsil eder.
// `form_fields` tablosundaki bir satıra ve onun jsonb alt-yapılarına karşılık gelir.

/// Bir form alanının doğrulama kuralları (validation_rules jsonb).
///
/// Tüm alanlar opsiyoneldir; alan tipine göre yalnızca ilgili olanlar dolar.
class FieldValidation {
  /// Sayısal minimum değer
  final num? min;

  /// Sayısal maksimum değer
  final num? max;

  /// Minimum karakter uzunluğu
  final int? minLength;

  /// Maksimum karakter uzunluğu
  final int? maxLength;

  /// Regex deseni
  final String? regex;

  /// Regex ihlali mesajı
  final String? regexMessage;

  /// Minimum eleman sayısı (çoklu seçim vb.)
  final int? minItems;

  /// Maksimum eleman sayısı
  final int? maxItems;

  /// Minimum tarih (ISO string)
  final String? minDate;

  /// Maksimum tarih (ISO string)
  final String? maxDate;

  /// İzin verilen MIME tipleri (dosya alanları)
  final List<String>? allowedMimeTypes;

  /// Maksimum dosya boyutu (bytes)
  final num? maxFileSize;

  /// Özel kural (serbest form)
  final dynamic custom;

  const FieldValidation({
    this.min,
    this.max,
    this.minLength,
    this.maxLength,
    this.regex,
    this.regexMessage,
    this.minItems,
    this.maxItems,
    this.minDate,
    this.maxDate,
    this.allowedMimeTypes,
    this.maxFileSize,
    this.custom,
  });

  factory FieldValidation.fromJson(Map<String, dynamic> json) {
    return FieldValidation(
      min: json['min'] as num?,
      max: json['max'] as num?,
      minLength: (json['minLength'] as num?)?.toInt(),
      maxLength: (json['maxLength'] as num?)?.toInt(),
      regex: json['regex'] as String?,
      regexMessage: json['regexMessage'] as String?,
      minItems: (json['minItems'] as num?)?.toInt(),
      maxItems: (json['maxItems'] as num?)?.toInt(),
      minDate: json['minDate'] as String?,
      maxDate: json['maxDate'] as String?,
      allowedMimeTypes: json['allowedMimeTypes'] != null
          ? List<String>.from(json['allowedMimeTypes'] as List)
          : null,
      maxFileSize: json['maxFileSize'] as num?,
      custom: json['custom'],
    );
  }

  /// The same rules with another regex message (translated text, see
  /// `form_i18n.dart`). Every other rule is kept.
  FieldValidation withRegexMessage(String message) {
    return FieldValidation(
      min: min,
      max: max,
      minLength: minLength,
      maxLength: maxLength,
      regex: regex,
      regexMessage: message,
      minItems: minItems,
      maxItems: maxItems,
      minDate: minDate,
      maxDate: maxDate,
      allowedMimeTypes: allowedMimeTypes,
      maxFileSize: maxFileSize,
      custom: custom,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'min': min,
      'max': max,
      'minLength': minLength,
      'maxLength': maxLength,
      'regex': regex,
      'regexMessage': regexMessage,
      'minItems': minItems,
      'maxItems': maxItems,
      'minDate': minDate,
      'maxDate': maxDate,
      'allowedMimeTypes': allowedMimeTypes,
      'maxFileSize': maxFileSize,
      'custom': custom,
    };
  }
}

/// Statik seçenek listesindeki tek bir seçenek.
class FieldOption {
  /// Kaydedilen değer
  final dynamic value;

  /// Görünen etiket
  final String label;

  /// Opsiyonel ikon
  final String? icon;

  /// Devre dışı mı?
  final bool disabled;

  const FieldOption({
    required this.value,
    required this.label,
    this.icon,
    this.disabled = false,
  });

  factory FieldOption.fromJson(Map<String, dynamic> json) {
    return FieldOption(
      value: json['value'],
      label: json['label'] as String? ?? json['value']?.toString() ?? '',
      icon: json['icon'] as String?,
      disabled: json['disabled'] as bool? ?? false,
    );
  }

  /// The same option shown with another label; the stored [value] is kept.
  FieldOption withLabel(String label) {
    return FieldOption(
      value: value,
      label: label,
      icon: icon,
      disabled: disabled,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'value': value,
      'label': label,
      'icon': icon,
      'disabled': disabled,
    };
  }
}

/// Bir lookup alanının başka bir alana bağımlılığı (cascading select).
class FieldDependsOn {
  /// Bağımlı olunan kaynak alanın kodu
  final String fieldCode;

  /// Lookup tablosunda filtrelenecek kolon
  final String filterColumn;

  const FieldDependsOn({
    required this.fieldCode,
    required this.filterColumn,
  });

  factory FieldDependsOn.fromJson(Map<String, dynamic> json) {
    return FieldDependsOn(
      fieldCode: json['fieldCode'] as String? ?? '',
      filterColumn: json['filterColumn'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'fieldCode': fieldCode,
      'filterColumn': filterColumn,
    };
  }
}

/// Bir form alanının seçenek yapılandırması (options jsonb).
///
/// [type] 'static' ise [items] doludur; 'lookup' ise [table] üzerinden
/// dinamik sorgu yapılır; 'characteristic' ise [characteristicId] kullanılır.
class FieldOptions {
  /// Seçenek kaynağı tipi: 'static' | 'lookup' | 'characteristic'
  final String type;

  /// Statik seçenekler (type == 'static')
  final List<FieldOption> items;

  /// Lookup tablosu (type == 'lookup')
  final String? table;

  /// Değer kolonu (varsayılan 'id')
  final String? valueField;

  /// Etiket kolonu (varsayılan 'name')
  final String? labelField;

  /// Statik ek filtreler
  final Map<String, dynamic>? filters;

  /// Arama yapılacak kolonlar
  final List<String>? searchFields;

  /// Sıralama kolonu
  final String? orderBy;

  /// Başka bir alana kaskad bağımlılık
  final FieldDependsOn? dependsOn;

  /// Karakteristik listesi kimliği (type == 'characteristic')
  final String? characteristicId;

  /// Liste kategorisi
  final String? listCategory;

  /// Rows of a "one choice per row" matrix (`matrix_input` with `options.rows`
  /// + `options.cols`): `value` is the stored row key, `label` the shown text.
  final List<FieldOption> rows;

  /// Choices of that matrix (`options.cols`).
  final List<FieldOption> cols;

  const FieldOptions({
    this.type = 'static',
    this.items = const [],
    this.table,
    this.valueField,
    this.labelField,
    this.filters,
    this.searchFields,
    this.orderBy,
    this.dependsOn,
    this.characteristicId,
    this.listCategory,
    this.rows = const [],
    this.cols = const [],
  });

  /// `options.rows` / `options.cols` entries: `{label,value}` objects or plain
  /// strings; the value is always a non-empty string (the label when the
  /// object has no value). Entries without any text are left out.
  static List<FieldOption> _matrixItems(dynamic raw) {
    if (raw is! List) return const [];
    final out = <FieldOption>[];
    for (final e in raw) {
      if (e is String && e.isNotEmpty) {
        out.add(FieldOption(value: e, label: e));
      } else if (e is Map) {
        final v = e['value'];
        final l = e['label'];
        final value = v is String && v.isNotEmpty
            ? v
            : (l is String && l.isNotEmpty ? l : '');
        if (value.isEmpty) continue;
        out.add(FieldOption(
            value: value, label: l is String && l.isNotEmpty ? l : value));
      }
    }
    return out;
  }

  /// Bir `items` elemanını [FieldOption]'a çevir. Eleman obje `{value,label}`
  /// VEYA düz string/sayı olabilir (web bazı select alanlarını `["Junior",...]`
  /// olarak saklar — obje-içi string dizisi) → aksi halde `e as Map` crash'liyordu.
  static FieldOption? _optionFrom(dynamic e) {
    if (e is Map) return FieldOption.fromJson(Map<String, dynamic>.from(e));
    if (e is String || e is num || e is bool) {
      return FieldOption(value: e, label: e.toString());
    }
    return null;
  }

  factory FieldOptions.fromJson(Map<String, dynamic> json) {
    return FieldOptions(
      type: json['type'] as String? ?? 'static',
      items: json['items'] is List
          ? (json['items'] as List)
              .map(_optionFrom)
              .whereType<FieldOption>()
              .toList()
          : const [],
      table: json['table'] as String?,
      valueField: json['valueField'] as String?,
      labelField: json['labelField'] as String?,
      filters: json['filters'] as Map<String, dynamic>?,
      searchFields: json['searchFields'] != null
          ? List<String>.from(json['searchFields'] as List)
          : null,
      orderBy: json['orderBy'] as String?,
      dependsOn: json['dependsOn'] != null
          ? FieldDependsOn.fromJson(json['dependsOn'] as Map<String, dynamic>)
          : null,
      characteristicId: json['characteristicId'] as String?,
      listCategory: json['listCategory'] as String?,
      rows: _matrixItems(json['rows']),
      cols: _matrixItems(json['cols']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': type,
      'items': items.map((e) => e.toJson()).toList(),
      'table': table,
      'valueField': valueField,
      'labelField': labelField,
      'filters': filters,
      'searchFields': searchFields,
      'orderBy': orderBy,
      'dependsOn': dependsOn?.toJson(),
      'characteristicId': characteristicId,
      'listCategory': listCategory,
      if (rows.isNotEmpty) 'rows': rows.map((e) => e.toJson()).toList(),
      if (cols.isNotEmpty) 'cols': cols.map((e) => e.toJson()).toList(),
    };
  }

  /// The same configuration with translated matrix rows / choices.
  FieldOptions withMatrix(List<FieldOption> rows, List<FieldOption> cols) {
    return FieldOptions(
      type: type,
      items: items,
      table: table,
      valueField: valueField,
      labelField: labelField,
      filters: filters,
      searchFields: searchFields,
      orderBy: orderBy,
      dependsOn: dependsOn,
      characteristicId: characteristicId,
      listCategory: listCategory,
      rows: rows,
      cols: cols,
    );
  }

  /// The same configuration with another item list (translated labels).
  FieldOptions withItems(List<FieldOption> items) {
    return FieldOptions(
      type: type,
      items: items,
      table: table,
      valueField: valueField,
      labelField: labelField,
      filters: filters,
      searchFields: searchFields,
      orderBy: orderBy,
      dependsOn: dependsOn,
      characteristicId: characteristicId,
      listCategory: listCategory,
      rows: rows,
      cols: cols,
    );
  }

  /// Statik seçenek mi?
  bool get isStatic => type == 'static';

  /// Lookup (dinamik tablo) mı?
  bool get isLookup => type == 'lookup';

  /// Karakteristik listesi mi?
  bool get isCharacteristic => type == 'characteristic';
}

/// Dinamik Form Alanı (Form Field).
///
/// Bir form şablonundaki tek bir girdiyi temsil eder. Alan tipi [fieldType]
/// ile belirlenir (30 tip destekli — text, select, lookup, signature vb.).
class FormField {
  /// Benzersiz ID
  final String id;

  /// Bağlı olduğu bölüm (form_sections) ID
  final String formSectionId;

  /// Şablon içinde benzersiz alan kodu (değer anahtarı)
  final String code;

  /// Görünen etiket
  final String label;

  /// Placeholder metni
  final String? placeholder;

  /// Alan tipi (text, number, select, lookup, ...)
  final String fieldType;

  /// Zorunlu mu?
  final bool isRequired;

  /// Salt-okunur mu?
  final bool isReadonly;

  /// Varsayılan değer
  final String? defaultValue;

  /// Doğrulama kuralları
  final FieldValidation validation;

  /// Seçenek yapılandırması
  final FieldOptions options;

  /// Grid genişliği (1-12)
  final int gridSpan;

  /// Sıralama
  final int sortOrder;

  /// İzin verilen roller (null = herkes)
  final List<String>? allowedRoles;

  /// Yardım metni
  final String? helpText;

  /// `form_fields.metadata` (JSONB) — ek yapılandırma. matrix_input/table_grid
  /// gibi bileşik alanlar kolon/satır tanımlarını (`columns`, `rows`,
  /// `minRows`, `maxRows`, `showTotals`...) buradan okur. Web ile aynı sözleşme.
  final Map<String, dynamic>? metadata;

  const FormField({
    required this.id,
    required this.formSectionId,
    required this.code,
    required this.label,
    this.placeholder,
    this.fieldType = 'text',
    this.isRequired = false,
    this.isReadonly = false,
    this.defaultValue,
    this.validation = const FieldValidation(),
    this.options = const FieldOptions(),
    this.gridSpan = 12,
    this.sortOrder = 0,
    this.allowedRoles,
    this.helpText,
    this.metadata,
  });

  /// `validation_rules` yalnız obje ise ayrıştırılır (dizi/null → boş).
  static FieldValidation _parseValidation(dynamic raw) {
    if (raw is Map) {
      return FieldValidation.fromJson(Map<String, dynamic>.from(raw));
    }
    return const FieldValidation();
  }

  /// `options` iki şekilde gelebilir: obje `{type,items,...}` VEYA ham dizi
  /// `[{label,value},...]` (web bazı select alanlarını doğrudan dizi saklar —
  /// ör. CRM deal `forecast_category`). Her ikisi de güvenli ayrıştırılır;
  /// aksi halde `List<dynamic> is not a subtype of Map` cast hatası oluşuyordu.
  static FieldOptions _parseOptions(dynamic raw) {
    if (raw is Map) {
      return FieldOptions.fromJson(Map<String, dynamic>.from(raw));
    }
    if (raw is List) {
      return FieldOptions(
        type: 'static',
        items: raw
            .whereType<Map>()
            .map((e) => FieldOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
    }
    return const FieldOptions();
  }

  factory FormField.fromJson(Map<String, dynamic> json) {
    return FormField(
      id: json['id'] as String,
      formSectionId: json['form_section_id'] as String? ?? '',
      code: json['code'] as String? ?? '',
      label: json['label'] as String? ?? '',
      placeholder: json['placeholder'] as String?,
      fieldType: json['field_type'] as String? ?? 'text',
      isRequired: json['is_required'] as bool? ?? false,
      isReadonly: json['is_readonly'] as bool? ?? false,
      defaultValue: json['default_value'] as String?,
      validation: _parseValidation(json['validation_rules']),
      options: _parseOptions(json['options']),
      gridSpan: (json['grid_span'] as num?)?.toInt() ?? 12,
      sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
      allowedRoles: json['allowed_roles'] != null
          ? List<String>.from(json['allowed_roles'] as List)
          : null,
      helpText: json['help_text'] as String?,
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'] as Map)
          : null,
    );
  }

  /// The same field with other shown texts. Used by `form_i18n.dart`; the
  /// identity, type and rules of the field never change.
  FormField copyWith({
    String? label,
    String? placeholder,
    String? helpText,
    FieldValidation? validation,
    FieldOptions? options,
    Map<String, dynamic>? metadata,
  }) {
    return FormField(
      id: id,
      formSectionId: formSectionId,
      code: code,
      label: label ?? this.label,
      placeholder: placeholder ?? this.placeholder,
      fieldType: fieldType,
      isRequired: isRequired,
      isReadonly: isReadonly,
      defaultValue: defaultValue,
      validation: validation ?? this.validation,
      options: options ?? this.options,
      gridSpan: gridSpan,
      sortOrder: sortOrder,
      allowedRoles: allowedRoles,
      helpText: helpText ?? this.helpText,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'form_section_id': formSectionId,
      'code': code,
      'label': label,
      'placeholder': placeholder,
      'field_type': fieldType,
      'is_required': isRequired,
      'is_readonly': isReadonly,
      'default_value': defaultValue,
      'validation_rules': validation.toJson(),
      'options': options.toJson(),
      'grid_span': gridSpan,
      'sort_order': sortOrder,
      'allowed_roles': allowedRoles,
      'help_text': helpText,
      'metadata': metadata,
    };
  }

  @override
  String toString() => 'FormField($code, $fieldType)';
}
