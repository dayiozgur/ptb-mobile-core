import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixflow_session.dart';
import 'fixflow_work_order_models.dart';

/// FixFlow work-order lines (parts / labour / services) for the technician —
/// mirror of the web `WorkOrderRepository` + `WorkOrderService`
/// (`libs/domains/fixflow-core/.../work-order`), same tables and rules:
///
/// - Sheet: `fixflow_work_orders` (one per ticket), lines:
///   `fixflow_work_order_lines`, totals: view `fixflow_work_order_totals`,
///   cost: view `fixflow_work_order_cost_totals` (no row without
///   `fixflow.cost.view`, so it is simply read and shown when present).
/// - Catalogue: `catalog_items` (active) + `fn_catalog_resolve_price`
///   (price list of the sheet currency); the person can also type a free-text
///   line.
/// - Rules the DATABASE enforces and this service only mirrors for the UI:
///   lines change only while the sheet is `open`; add = `fixflow.workorder.manage`
///   or the ticket assignee; change / delete = manage or the line's author.
/// - Writes are DIRECT table writes (like worklogs and photos): they are not
///   queued offline; the screen refuses them with the offline message.
/// - Expand-before-apply: while the tables do not exist, [isPendingError] is
///   true and the screen hides the section.
class FixflowWorkOrderService {
  final SupabaseClient _supabase;
  final FixflowSession _session;

  /// "Table / function does not exist (yet)": undefined_table, schema-cache
  /// miss, PostgREST unknown function, undefined_function.
  static const List<String> _missingCodes = [
    '42P01',
    'PGRST205',
    'PGRST202',
    '42883',
  ];

  /// Item search page size (the picker never loads the whole catalogue).
  static const int searchLimit = 25;

  FixflowWorkOrderService({
    required SupabaseClient supabase,
    FixflowSession? session,
  })  : _supabase = supabase,
        _session = session ?? AppFixflowSession(supabase);

  /// The signed-in user (for the "author of the line" rule).
  String? get userId => _session.userId;

  /// True when the failure only says the tables are not applied yet. Any
  /// other error (network, 5xx, permission) is real and is never read as
  /// "pending".
  static bool isPendingError(Object? error) =>
      error is PostgrestException &&
      error.code != null &&
      _missingCodes.contains(error.code);

  /// `fn_has_permission('fixflow.workorder.manage')` — the SAME check the row
  /// rules use (admin / manager / dispatcher). Any failure → false (the
  /// assignee / author branches and the database still decide).
  Future<bool> canManage() async {
    try {
      final res = await _supabase.rpc<dynamic>(
        'fn_has_permission',
        params: {'p_code': 'fixflow.workorder.manage'},
      );
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// The sheet of a ticket with its lines and totals; null when no sheet
  /// exists yet. Throws on any error (see [isPendingError]).
  Future<FixflowWorkOrderSnapshot?> load(String ticketId) async {
    final raw = await _supabase
        .from('fixflow_work_orders')
        .select('*')
        .eq('ticket_id', ticketId)
        .maybeSingle();
    if (raw == null) return null;
    final order = FixflowWorkOrder.tryParse(raw);
    if (order == null) throw StateError('work order: unreadable row');
    return snapshot(order);
  }

  Future<FixflowWorkOrderSnapshot> snapshot(FixflowWorkOrder order) async {
    final results = await Future.wait<Object?>([
      listLines(order.id),
      _totals(order.id),
      _costTotals(order.id),
    ]);
    return FixflowWorkOrderSnapshot(
      order: order,
      lines: results[0]! as List<FixflowWorkOrderLine>,
      totals: results[1] as FixflowWorkOrderTotals?,
      cost: results[2] as FixflowWorkOrderCostTotals?,
    );
  }

  Future<List<FixflowWorkOrderLine>> listLines(String workOrderId) async {
    final res = await _supabase
        .from('fixflow_work_order_lines')
        .select('*')
        .eq('work_order_id', workOrderId)
        .order('sort_order', ascending: true)
        .order('created_at', ascending: true);
    return (res as List)
        .map(FixflowWorkOrderLine.tryParse)
        .whereType<FixflowWorkOrderLine>()
        .toList();
  }

  Future<FixflowWorkOrderTotals?> _totals(String workOrderId) async {
    final raw = await _supabase
        .from('fixflow_work_order_totals')
        .select('*')
        .eq('work_order_id', workOrderId)
        .maybeSingle();
    return raw == null ? null : FixflowWorkOrderTotals.tryParse(raw);
  }

  /// Null without `fixflow.cost.view` (the view returns no row) — and null on
  /// any failure: cost is a bonus, it never blocks the lines.
  Future<FixflowWorkOrderCostTotals?> _costTotals(String workOrderId) async {
    try {
      final raw = await _supabase
          .from('fixflow_work_order_cost_totals')
          .select('*')
          .eq('work_order_id', workOrderId)
          .maybeSingle();
      return raw == null ? null : FixflowWorkOrderCostTotals.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  /// The tenant currency a new sheet is opened in (`tenants.default_currency`,
  /// the web `tenantCurrency()`); `TRY` only when the tenant has none.
  Future<String> tenantCurrency() async {
    final tenantId = _session.tenantId;
    if (tenantId == null) return 'TRY';
    try {
      final row = await _supabase
          .from('tenants')
          .select('default_currency')
          .eq('id', tenantId)
          .maybeSingle();
      final c = row?['default_currency'];
      return c is String && c.isNotEmpty ? c : 'TRY';
    } catch (_) {
      return 'TRY';
    }
  }

  /// Opens the sheet of a ticket in the tenant currency. The database sets
  /// tenant and state (`tenant_id` comes from the ticket, the client never
  /// sends it). Rejects when the caller is not allowed.
  Future<FixflowWorkOrder> openSheet(String ticketId) async {
    final currency = await tenantCurrency();
    final raw = await _supabase
        .from('fixflow_work_orders')
        .insert({'ticket_id': ticketId, 'currency': currency})
        .select('*')
        .single();
    final order = FixflowWorkOrder.tryParse(raw);
    if (order == null) throw StateError('work order: unreadable answer');
    return order;
  }

  // ─── Catalogue ──────────────────────────────────────────────────────────

  /// Characters that would change the meaning of a PostgREST `or(...)` value.
  static String filterSafe(String text) =>
      text.replaceAll(RegExp(r'[,()%*\\]'), ' ').trim();

  /// Name / code search (active items, 25 rows, server side).
  Future<List<FixflowCatalogItem>> searchItems(String text) async {
    var query = _supabase.from('catalog_items').select('*').eq('active', true);
    final term = filterSafe(text);
    if (term.isNotEmpty) {
      query = query.or('name.ilike.%$term%,code.ilike.%$term%');
    }
    final res = await query.order('name', ascending: true).limit(searchLimit);
    return (res as List)
        .map(FixflowCatalogItem.tryParse)
        .whereType<FixflowCatalogItem>()
        .toList();
  }

  /// The one price rule (`fn_catalog_resolve_price`) in the sheet currency.
  /// Null when the lookup fails — the person then types the price (the row
  /// is still added, like the web picker).
  Future<FixflowResolvedPrice?> resolvePrice(
    String itemId, {
    required String currency,
    double quantity = 1,
  }) async {
    try {
      final res = await _supabase.rpc<dynamic>(
        'fn_catalog_resolve_price',
        params: {
          'p_item_id': itemId,
          'p_quantity': quantity,
          'p_currency': currency,
        },
      );
      return FixflowResolvedPrice.tryParse(res);
    } catch (_) {
      return null;
    }
  }

  // ─── Line writes ────────────────────────────────────────────────────────

  /// Adds a line. Tenant, author and totals come from the database.
  Future<FixflowWorkOrderLine> addLine(
    String workOrderId,
    FixflowWorkOrderLineInput line,
  ) async {
    final raw = await _supabase
        .from('fixflow_work_order_lines')
        .insert({
          'work_order_id': workOrderId,
          'line_type': line.lineType,
          'item_id': line.itemId,
          'description': line.description.trim(),
          'unit_code': line.unitCode,
          'unit_unece': line.unitUnece,
          'quantity': line.quantity,
          'unit_price': line.unitPrice,
          'discount_pct': line.discountPct,
          'tax_rate_percent': line.taxRatePercent,
          'billable': true,
          'worked_minutes': line.lineType == FixflowLineType.labour
              ? line.workedMinutes
              : null,
          'sort_order': line.sortOrder,
        })
        .select('*')
        .single();
    final saved = FixflowWorkOrderLine.tryParse(raw);
    if (saved == null) throw StateError('work order: unreadable line answer');
    return saved;
  }

  /// Changes the amount of a line: [value] is the quantity, or the MINUTES
  /// of a labour line with worked minutes (the database derives the hours).
  /// A refused write (locked sheet, not the author) comes back as no row →
  /// rejects.
  Future<FixflowWorkOrderLine> updateQuantity(
    FixflowWorkOrderLine line,
    double value,
  ) async {
    final patch = line.quantityIsDerived
        ? {'worked_minutes': value.round()}
        : {'quantity': value};
    final res = await _supabase
        .from('fixflow_work_order_lines')
        .update(patch)
        .eq('id', line.id)
        .select('*');
    final rows = res as List;
    final saved = rows.isEmpty ? null : FixflowWorkOrderLine.tryParse(rows[0]);
    if (saved == null) {
      throw StateError('work order line not found or not permitted');
    }
    return saved;
  }

  /// Deletes one line; a line that is not visible / not allowed (RLS,
  /// locked sheet) deletes nothing → rejects.
  Future<void> removeLine(String id) async {
    final res = await _supabase
        .from('fixflow_work_order_lines')
        .delete()
        .eq('id', id)
        .select('id');
    if ((res as List).isEmpty) {
      throw StateError('work order line not found or not permitted');
    }
  }
}
