/// Genel Entity (Generic Entity)
///
/// Dinamik form/entity motorunun ürettiği tek bir kayıt satırını temsil eder.
/// `form_submissions` tablosundaki bir satıra (bağımsız entity) ya da
/// [linkedTable] üzerindeki bir kayda karşılık gelir. Alan değerleri
/// [fieldValues] içinde alan kodu → değer olarak düzleştirilir.
class GenericEntity {
  /// Benzersiz ID
  final String id;

  /// Otomatik üretilen kod
  final String? code;

  /// Entity tipi
  final String? entityType;

  /// Konu / başlık
  final String? subject;

  /// Durum
  final String? status;

  /// Öncelik
  final String? priority;

  /// Atanan kullanıcı ID
  final String? assignedTo;

  /// Atanan kullanıcı adı (ayrı sorgu ile çözülür)
  final String? assignedToName;

  /// Atanan kullanıcının HAM avatar yolu (imzalanmamış; gösterirken
  /// `FileStorageService.getAvatarUrl` ile signed-URL'e çevir).
  final String? assignedToAvatar;

  /// Termin tarihi
  final DateTime? dueDate;

  /// Story point (PPM native kolon)
  final num? storyPoints;

  /// Sprint adı (sprint_id → sprints.name, ayrı sorgu ile çözülür)
  final String? sprintName;

  /// Üst epik/görev konusu (parent_entity_id → subject, ayrı sorgu ile çözülür)
  final String? parentSubject;

  /// Organization ID
  final String? organizationId;

  /// Form şablonu ID
  final String? formTemplateId;

  /// Şablon adı (join ile çözülür)
  final String? formTemplateName;

  /// Oluşturulma tarihi
  final DateTime? createdAt;

  /// `false`: a sent form of a type whose sent forms count as records
  /// (`hr_advance`, `hr_expense`), not a promoted record. Its status cannot be
  /// moved by `status-transition` (the function answers 404 for it).
  final bool isStandalone;

  /// Alan değerleri (alan kodu → değer)
  final Map<String, dynamic> fieldValues;

  const GenericEntity({
    required this.id,
    this.code,
    this.entityType,
    this.subject,
    this.status,
    this.priority,
    this.assignedTo,
    this.assignedToName,
    this.assignedToAvatar,
    this.dueDate,
    this.storyPoints,
    this.sprintName,
    this.parentSubject,
    this.organizationId,
    this.formTemplateId,
    this.formTemplateName,
    this.createdAt,
    this.isStandalone = true,
    this.fieldValues = const {},
  });

  /// `form_submissions` satırından oluştur.
  ///
  /// [fieldValues] çağıran servis tarafından düzleştirilip verilir.
  factory GenericEntity.fromSubmission(
    Map<String, dynamic> json, {
    Map<String, dynamic> fieldValues = const {},
    String? assignedToName,
    String? assignedToAvatar,
    num? storyPoints,
    String? sprintName,
    String? parentSubject,
  }) {
    final template = json['form_templates'];
    final templateName = template is Map<String, dynamic>
        ? template['name'] as String?
        : null;

    return GenericEntity(
      id: json['id'] as String,
      code: json['code'] as String?,
      entityType: json['entity_type'] as String?,
      subject: json['subject'] as String?,
      status: json['status'] as String?,
      priority: json['priority'] as String?,
      assignedTo: json['assigned_to'] as String?,
      assignedToName: assignedToName,
      assignedToAvatar: assignedToAvatar,
      dueDate: _parseDate(json['due_date']),
      storyPoints: storyPoints ?? (json['story_points'] as num?),
      sprintName: sprintName,
      parentSubject: parentSubject,
      organizationId: json['organization_id'] as String?,
      formTemplateId: json['form_template_id'] as String?,
      formTemplateName: templateName,
      createdAt: _parseDate(json['created_at']),
      isStandalone: json['is_standalone'] != false,
      fieldValues: fieldValues,
    );
  }

  /// Bağlı tablo (linked_table) satırından oluştur (best-effort).
  factory GenericEntity.fromLinkedRow(
    Map<String, dynamic> json,
    String entityType,
  ) {
    return GenericEntity(
      id: json['id']?.toString() ?? '',
      code: json['code'] as String?,
      entityType: entityType,
      subject: (json['subject'] ?? json['name'] ?? json['title']) as String?,
      status: json['status'] as String?,
      priority: json['priority'] as String?,
      assignedTo: json['assigned_to'] as String?,
      dueDate: _parseDate(json['due_date']),
      organizationId: json['organization_id'] as String?,
      createdAt: _parseDate(json['created_at']),
      fieldValues: Map<String, dynamic>.from(json),
    );
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }

  /// Görünen başlık (subject → code → id).
  String get displayTitle => subject ?? code ?? id;

  GenericEntity copyWith({
    String? assignedToName,
    String? assignedToAvatar,
    Map<String, dynamic>? fieldValues,
  }) {
    return GenericEntity(
      id: id,
      code: code,
      entityType: entityType,
      subject: subject,
      status: status,
      priority: priority,
      assignedTo: assignedTo,
      assignedToName: assignedToName ?? this.assignedToName,
      assignedToAvatar: assignedToAvatar ?? this.assignedToAvatar,
      dueDate: dueDate,
      storyPoints: storyPoints,
      sprintName: sprintName,
      parentSubject: parentSubject,
      organizationId: organizationId,
      formTemplateId: formTemplateId,
      formTemplateName: formTemplateName,
      createdAt: createdAt,
      isStandalone: isStandalone,
      fieldValues: fieldValues ?? this.fieldValues,
    );
  }

  @override
  String toString() => 'GenericEntity($entityType, $displayTitle)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is GenericEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
