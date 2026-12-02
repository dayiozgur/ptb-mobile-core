import '../../core/di/service_locator.dart';
import '../../core/entity/entity_data_service.dart';
import 'dyn_record_helpers.dart';

/// Pure part of the W3 widgets (kanban, record tree, step indicator, QR code):
/// config reading and row shaping. Port of the web `w3-widgets.model`; nothing
/// here hard-codes a status or a colour.

final RegExp _columnRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_.:-]{0,119}$');
final RegExp _entityRe = RegExp(r'^[a-z][a-z0-9_]{0,119}$');

String _str(dynamic v) => v is String ? v.trim() : '';
String _column(dynamic v) {
  final s = _str(v);
  return _columnRe.hasMatch(s) ? s : '';
}

String _entity(dynamic v) {
  final s = _str(v);
  return _entityRe.hasMatch(s) ? s : '';
}

/// Most rows the web widgets take from a data source.
const int dynW3MaxRows = 500;

/// One `status_definitions` row as the W3 widgets need it.
class DynStatus {
  final String code;
  final String name;
  final String? color;
  final int sortOrder;

  /// `metadata.outcome == 'cancel'`: ends the process off the happy path.
  final bool isCancel;

  const DynStatus({
    required this.code,
    required this.name,
    this.color,
    this.sortOrder = 0,
    this.isCancel = false,
  });

  factory DynStatus.fromRow(Map<String, dynamic> row) {
    final code = (row['code'] ?? '').toString();
    final name = (row['name'] ?? '').toString().trim();
    final color = (row['color'] ?? '').toString().trim();
    final meta = row['metadata'];
    final order = row['sort_order'];
    return DynStatus(
      code: code,
      name: name.isEmpty ? code : name,
      color: color.isEmpty ? null : color,
      sortOrder: order is num ? order.toInt() : 0,
      isCancel: meta is Map && meta['outcome'] == 'cancel',
    );
  }

  /// Statuses sorted by order, then code.
  static List<DynStatus> sorted(Iterable<DynStatus> list) =>
      [...list]..sort((a, b) {
          final c = a.sortOrder.compareTo(b.sortOrder);
          return c != 0 ? c : a.code.compareTo(b.code);
        });
}

/// Loads the statuses of a record type (seam for tests; default =
/// `EntityDataService.loadStatusDefinitions`, which never throws).
class DynStatusSource {
  DynStatusSource._();

  static Future<List<DynStatus>> Function(String entityType)? override;

  static Future<List<DynStatus>> load(String entityType) async {
    final custom = override;
    if (custom != null) return custom(entityType);
    if (!sl.isRegistered<EntityDataService>()) return const [];
    final rows =
        await sl<EntityDataService>().loadStatusDefinitions(entityType);
    return rows.map(DynStatus.fromRow).where((s) => s.code.isNotEmpty).toList();
  }
}

// ─── Kanban (read-only, data-source mode) ──────────────────────────────────

class DynBoardConfig {
  final String columnField;
  final String titleField;
  final String detailField;
  final String statusEntityType;
  final int pageSize;
  final bool openRecord;

  const DynBoardConfig({
    required this.columnField,
    required this.titleField,
    required this.detailField,
    required this.statusEntityType,
    required this.pageSize,
    required this.openRecord,
  });

  factory DynBoardConfig.read(Map<String, dynamic> cfg) {
    final size = cfg['pageSize'];
    final n = size is num ? size.floor() : int.tryParse('$size') ?? 20;
    return DynBoardConfig(
      columnField: _column(cfg['columnField']),
      titleField: _column(cfg['cardTitleField']),
      detailField: _column(cfg['cardDetailField']),
      statusEntityType: _entity(cfg['entityType']),
      pageSize: n.clamp(5, 100),
      openRecord: cfg['openRecord'] != false,
    );
  }
}

class DynBoardColumn {
  final String id;
  final String title;
  final String? color;
  const DynBoardColumn(this.id, this.title, this.color);
}

class DynBoardCard {
  final String id;
  final String title;
  final String detail;
  final Map<String, dynamic> row;
  const DynBoardCard(this.id, this.title, this.detail, this.row);
}

class DynBoard {
  final List<DynBoardColumn> columns;
  final Map<String, List<DynBoardCard>> cards;
  final Map<String, int> totals;
  final int outside;
  const DynBoard(this.columns, this.cards, this.totals, this.outside);

  /// Status definitions in their order when there are any (rows matching none
  /// are counted as outside), else the distinct values in first-seen order.
  static DynBoard build(
    List<Map<String, dynamic>> rows,
    DynBoardConfig cfg,
    List<DynStatus>? statuses,
  ) {
    final List<DynBoardColumn> columns;
    if (statuses != null && statuses.isNotEmpty) {
      columns = DynStatus.sorted(statuses)
          .map((s) => DynBoardColumn(s.code, s.name, s.color))
          .toList();
    } else {
      final values = <String>[];
      for (final r in rows.take(dynW3MaxRows)) {
        final v = DynRecord.text(DynRecord.value(r, cfg.columnField));
        if (v.isNotEmpty && !values.contains(v)) values.add(v);
      }
      columns = values.map((v) => DynBoardColumn(v, v, null)).toList();
    }
    final cards = {for (final c in columns) c.id: <DynBoardCard>[]};
    final totals = {for (final c in columns) c.id: 0};
    var outside = 0;
    final shown = rows.take(dynW3MaxRows).toList();
    for (var i = 0; i < shown.length; i++) {
      final row = shown[i];
      final value = DynRecord.text(DynRecord.value(row, cfg.columnField));
      final list = cards[value];
      if (list == null) {
        outside++;
        continue;
      }
      totals[value] = (totals[value] ?? 0) + 1;
      if (list.length >= cfg.pageSize) continue;
      var title = DynRecord.text(DynRecord.value(row, cfg.titleField));
      if (title.isEmpty) title = _firstText(row, cfg.columnField);
      if (title.isEmpty) title = '#${i + 1}';
      final id = DynRecord.text(row['id']);
      list.add(DynBoardCard(id.isEmpty ? 'row-$i' : id, title,
          DynRecord.text(DynRecord.value(row, cfg.detailField)), row));
    }
    return DynBoard(columns, cards, totals, outside);
  }

  static String _firstText(Map<String, dynamic> row, String skip) {
    for (final e in row.entries) {
      if (e.key == skip || e.value is! String) continue;
      final t = (e.value as String).trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }
}

// ─── Record tree ───────────────────────────────────────────────────────────

class DynTreeConfig {
  final String idField;
  final String parentField;
  final String labelField;
  final bool openRecord;
  const DynTreeConfig(
      this.idField, this.parentField, this.labelField, this.openRecord);

  factory DynTreeConfig.read(Map<String, dynamic> cfg) => DynTreeConfig(
        _column(cfg['nodeIdField']),
        _column(cfg['nodeParentField']),
        _column(cfg['nodeLabelField']),
        cfg['openRecord'] != false,
      );

  bool get configured =>
      idField.isNotEmpty && parentField.isNotEmpty && labelField.isNotEmpty;
}

class DynTreeNode {
  final String id;
  final String label;
  final Map<String, dynamic> row;
  final List<DynTreeNode> children = [];
  DynTreeNode(this.id, this.label, this.row);
}

class DynTree {
  final List<DynTreeNode> roots;
  final int loose;
  final int skipped;
  const DynTree(this.roots, this.loose, this.skipped);

  /// A row with an empty parent is a root; a row whose parent is not in the
  /// data, or that sits in a loop of parents, goes to the top level and counts
  /// as loose. Rows without an id and repeated ids are skipped.
  static DynTree build(List<Map<String, dynamic>> rows, DynTreeConfig cfg) {
    final nodes = <String, DynTreeNode>{};
    final parentOf = <String, String>{};
    var skipped = 0;
    for (final row in rows.take(dynW3MaxRows)) {
      final id = DynRecord.text(DynRecord.value(row, cfg.idField));
      if (id.isEmpty || nodes.containsKey(id)) {
        skipped++;
        continue;
      }
      final label = DynRecord.text(DynRecord.value(row, cfg.labelField));
      nodes[id] = DynTreeNode(id, label.isEmpty ? id : label, row);
      parentOf[id] = DynRecord.text(DynRecord.value(row, cfg.parentField));
    }
    final roots = <DynTreeNode>[];
    var loose = 0;
    nodes.forEach((id, node) {
      final parent = parentOf[id] ?? '';
      if (parent.isEmpty || parent == id) {
        if (parent == id) loose++;
        roots.add(node);
        return;
      }
      if (!nodes.containsKey(parent) || _inLoop(id, parentOf)) {
        loose++;
        roots.add(node);
        return;
      }
      nodes[parent]!.children.add(node);
    });
    return DynTree(roots, loose, skipped);
  }

  static bool _inLoop(String id, Map<String, String> parentOf) {
    final seen = <String>{id};
    var cur = parentOf[id] ?? '';
    while (cur.isNotEmpty) {
      if (seen.contains(cur)) return cur == id;
      seen.add(cur);
      cur = parentOf[cur] ?? '';
    }
    return false;
  }
}

// ─── Step indicator ────────────────────────────────────────────────────────

const int dynMaxSteps = 12;

enum DynStepState { done, current, todo }

class DynStepView {
  final String value;
  final String label;
  final DynStepState state;
  final String? color;
  const DynStepView(this.value, this.label, this.state, this.color);
}

class DynStepConfig {
  final List<({String value, String label})> steps;
  final String entityType;
  final String currentField;
  final String current;
  final bool vertical;

  const DynStepConfig(this.steps, this.entityType, this.currentField,
      this.current, this.vertical);

  factory DynStepConfig.read(Map<String, dynamic> cfg) => DynStepConfig(
        parseSteps(cfg['steps']),
        _entity(cfg['entityType']),
        _column(cfg['currentField']),
        _str(cfg['current']),
        cfg['orientation'] == 'vertical',
      );

  /// `value | label` per line (label optional), no repeated values, at most 12.
  static List<({String value, String label})> parseSteps(dynamic text) {
    final out = <({String value, String label})>[];
    for (final line in _str(text).split(RegExp(r'\r?\n'))) {
      final parts = line.split('|');
      final value = parts.first.trim();
      if (value.isEmpty || out.any((s) => s.value == value)) continue;
      final label = parts.skip(1).join('|').trim();
      out.add((value: value, label: label.isEmpty ? value : label));
      if (out.length >= dynMaxSteps) break;
    }
    return out;
  }

  /// Steps with their state: the typed ones, else the statuses in order
  /// (cancelling ones left out). Current is matched by value, then by label
  /// (case-insensitive); unknown/empty leaves every step "not reached".
  ({List<DynStepView> steps, bool unknownCurrent}) views(
    List<DynStatus>? statuses,
    String currentValue,
  ) {
    final base = steps.isNotEmpty
        ? steps
            .map(
                (s) => (value: s.value, label: s.label, color: null as String?))
            .toList()
        : DynStatus.sorted((statuses ?? const []).where((s) => !s.isCancel))
            .take(dynMaxSteps)
            .map((s) => (value: s.code, label: s.name, color: s.color))
            .toList();
    final cur = currentValue.trim();
    final lower = cur.toLowerCase();
    var index = cur.isEmpty ? -1 : base.indexWhere((s) => s.value == cur);
    if (index < 0 && cur.isNotEmpty) {
      index = base.indexWhere((s) =>
          s.value.toLowerCase() == lower || s.label.toLowerCase() == lower);
    }
    final views = <DynStepView>[
      for (var i = 0; i < base.length; i++)
        DynStepView(
          base[i].value,
          base[i].label,
          index < 0
              ? DynStepState.todo
              : i < index
                  ? DynStepState.done
                  : i == index
                      ? DynStepState.current
                      : DynStepState.todo,
          base[i].color,
        ),
    ];
    return (steps: views, unknownCurrent: cur.isNotEmpty && index < 0);
  }
}

// ─── QR code ───────────────────────────────────────────────────────────────

/// Longest text the barcode service takes for a QR code.
const int dynQrMaxLength = 512;

class DynQrConfig {
  final String text;
  final String textField;
  final String size; // sm | md | lg
  final String caption;
  final bool showText;
  const DynQrConfig(
      this.text, this.textField, this.size, this.caption, this.showText);

  factory DynQrConfig.read(Map<String, dynamic> cfg) {
    final size = _str(cfg['size']);
    return DynQrConfig(
      cfg['text'] is String ? cfg['text'] as String : '',
      _column(cfg['textField']),
      size == 'sm' || size == 'lg' ? size : 'md',
      _str(cfg['caption']),
      cfg['showText'] == true,
    );
  }

  /// Logical pixels of the drawn code (web: 6 / 10 / 14 rem).
  double get pixels => size == 'sm'
      ? 96
      : size == 'lg'
          ? 224
          : 160;
}
