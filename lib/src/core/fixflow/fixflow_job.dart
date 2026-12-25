import '../sla/sla_clock.dart';
import '../utils/url_actions.dart';
import 'fixflow_models.dart';

/// A job of a technician: a ticket or a maintenance, in the words both share.
/// The planning board of the web maps the same columns (`dispatch.model.ts`:
/// `ticketToJob`, `maintenanceToJob`).
class FixflowJob {
  const FixflowJob({
    required this.entityType,
    required this.id,
    required this.title,
    required this.status,
    this.code,
    this.description,
    this.priorityCode,
    this.priorityName,
    this.priorityColor,
    this.siteId,
    this.siteName,
    this.start,
    this.end,
    this.dueDate,
    this.createdAt,
  });

  /// [FixflowConstants.ticketEntity] or [FixflowConstants.maintenanceEntity].
  final String entityType;
  final String id;
  final String? code;
  final String title;
  final String? description;
  final String status;
  final String? priorityCode;
  final String? priorityName;
  final String? priorityColor;
  final String? siteId;
  final String? siteName;

  /// Planned work window; null = not planned yet.
  final DateTime? start;
  final DateTime? end;
  final DateTime? dueDate;
  final DateTime? createdAt;

  bool get isMaintenance => entityType == FixflowConstants.maintenanceEntity;

  String get displayCode =>
      (code ?? '').isNotEmpty ? code! : id.split('-').first;

  factory FixflowJob.ofTicket(FixflowTicket t) => FixflowJob(
        entityType: FixflowConstants.ticketEntity,
        id: t.id,
        code: t.code,
        title: t.subject,
        description: t.description,
        status: t.status,
        priorityCode: t.priorityCode,
        priorityName: t.priorityName,
        priorityColor: t.priorityColor,
        siteId: t.siteId,
        siteName: t.siteName,
        start: t.scheduledStart,
        end: t.scheduledEnd,
        dueDate: t.dueDate,
        createdAt: t.createdAt,
      );

  factory FixflowJob.ofMaintenance(FixflowMaintenance m) => FixflowJob(
        entityType: FixflowConstants.maintenanceEntity,
        id: m.id,
        code: m.code,
        title: m.name,
        description: m.description,
        status: m.status,
        priorityCode: m.priority,
        siteId: m.siteId,
        siteName: m.siteName,
        start: m.scheduledDate,
        end: m.scheduledEnd,
        dueDate: m.dueDate,
        createdAt: m.createdAt,
      );

  /// Where the SLA clock stands; null = no definition applies, or the clock
  /// has not started (a maintenance planned for later).
  SlaStatus? slaAt(
    DateTime now,
    Iterable<SlaDefinition> definitions, {
    required String? tenantId,
  }) {
    final from = slaClockStart(
        isMaintenance: isMaintenance,
        createdAt: createdAt,
        scheduledAt: start,
        now: now);
    if (from == null) return null;
    return SlaDefinition.pick(definitions,
            tenantId: tenantId, entityType: entityType, priority: priorityCode)
        ?.statusAt(from, now);
  }
}

/// Place and contact of a job: the row of its site.
class FixflowPlace {
  const FixflowPlace({
    required this.id,
    this.name,
    this.address,
    this.latitude,
    this.longitude,
    this.contactName,
    this.contactPhone,
    this.contactEmail,
  });

  final String id;
  final String? name;

  /// Street, town, city, country: what is known, in this order.
  final String? address;
  final double? latitude;
  final double? longitude;
  final String? contactName;
  final String? contactPhone;
  final String? contactEmail;

  /// Columns this class reads (`sites`).
  static const String columns =
      'id, name, address, town, city, country, latitude, longitude, '
      'contact_name, contact_phone, contact_email';

  factory FixflowPlace.fromJson(Map<String, dynamic> r) {
    String? text(String k) {
      final v = r[k]?.toString().trim() ?? '';
      return v.isEmpty ? null : v;
    }

    double? number(String k) => double.tryParse('${r[k]}');
    final parts = <String>[];
    for (final k in ['address', 'town', 'city', 'country']) {
      final v = text(k);
      // The address often names the town and the city already.
      if (v == null ||
          parts.any((p) => p.toLowerCase().contains(v.toLowerCase()))) {
        continue;
      }
      parts.add(v);
    }
    final lat = number('latitude'), lng = number('longitude');
    return FixflowPlace(
      id: '${r['id']}',
      name: text('name'),
      address: parts.isEmpty ? null : parts.join(', '),
      // 0/0 is a site nobody has placed, not a point in the Atlantic.
      latitude: lat == 0 && lng == 0 ? null : lat,
      longitude: lat == 0 && lng == 0 ? null : lng,
      contactName: text('contact_name'),
      contactPhone: text('contact_phone'),
      contactEmail: text('contact_email'),
    );
  }

  /// The place in the map app of the phone; null = nothing to look for.
  Uri? get mapUri => MapLink.to(
      latitude: latitude, longitude: longitude, query: address, label: name);

  /// The number as it is dialled; null = none, or not one.
  String? get dialNumber => PhoneLink.dialable(contactPhone);
}
