import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/fixflow/fixflow_services.dart';
import '../../core/fixflow/fixflow_work_order_models.dart';
import '../../core/fixflow/fixflow_work_order_service.dart';
import '../../core/theme/app_spacing.dart';
import 'fixflow_common.dart';

/// Money text: `1,234.50 TRY` (the sheet currency; amounts come from the DB).
String fixflowMoney(double amount, String currency) =>
    '${NumberFormat('#,##0.00').format(amount)} $currency';

/// Parses a typed decimal; accepts a comma as the decimal separator.
double? fixflowParseDecimal(String text) =>
    double.tryParse(text.trim().replaceAll(',', '.'));

String _statusLabel(String status) {
  switch (status) {
    case FixflowWorkOrderStatus.readyToInvoice:
      return ffT('fixflow.mobile.wo_status_ready', 'Ready to invoice');
    case FixflowWorkOrderStatus.invoiced:
      return ffT('fixflow.mobile.wo_status_invoiced', 'Invoiced');
    case FixflowWorkOrderStatus.notBillable:
      return ffT('fixflow.mobile.wo_status_not_billable', 'Not billable');
    default:
      return ffT('fixflow.mobile.wo_status_open', 'Open');
  }
}

String _typeLabel(String type) {
  switch (type) {
    case FixflowLineType.labour:
      return ffT('fixflow.mobile.wo_type_labour', 'Labour');
    case FixflowLineType.service:
      return ffT('fixflow.mobile.wo_type_service', 'Service');
    case FixflowLineType.other:
      return ffT('fixflow.mobile.wo_type_other', 'Other');
    default:
      return ffT('fixflow.mobile.wo_type_part', 'Part');
  }
}

String _invalidMessage(String code) {
  switch (code) {
    case 'description':
      return ffT(
        'fixflow.mobile.wo_invalid_description',
        'Enter a description (up to 500 characters).',
      );
    case 'minutes':
      return ffT(
        'fixflow.mobile.wo_invalid_minutes',
        'Enter a positive number of minutes.',
      );
    case 'quantity':
      return ffT(
        'fixflow.mobile.wo_invalid_quantity',
        'Enter a quantity above zero.',
      );
    case 'discount':
      return ffT(
        'fixflow.mobile.wo_invalid_discount',
        'The discount must be between 0 and 100.',
      );
    case 'tax':
      return ffT(
        'fixflow.mobile.wo_invalid_tax',
        'The tax rate must be between 0 and 100.',
      );
    default:
      return ffT(
        'fixflow.mobile.wo_invalid_price',
        'Enter a price of zero or more.',
      );
  }
}

/// **Parts & labour** section of the ticket detail — the mobile side of the
/// web work-order tab. Lists the lines of the ticket's sheet, adds a line
/// (catalogue search with the price-list price, or free text), changes the
/// quantity, deletes, and shows the totals the database computed.
///
/// Rules mirrored from the web / row rules (the database still decides):
/// - read-only when the sheet is not `open` (ready / invoiced / not billable);
/// - add: `fixflow.workorder.manage` or the ticket assignee;
/// - change / delete: manage or the author of the line;
/// - cost totals only appear when the cost view returns a row
///   (`fixflow.cost.view`).
///
/// Writes are direct table writes like worklogs / photos: not queued, and
/// refused with the offline message when the device is offline. While the
/// work-order tables are not applied (expand-before-apply) the section
/// renders nothing.
class FixflowWorkOrderLinesSection extends StatefulWidget {
  /// The ticket the sheet hangs on.
  final String ticketId;

  /// `tickets.assigned_to` — the assignee may add lines without the
  /// manage permission (row rule `fixflow_wo_lines_ins`).
  final String? assignedTo;

  /// Device offline check (default: the shared FixFlow connectivity check).
  final bool Function()? isOffline;

  const FixflowWorkOrderLinesSection({
    super.key,
    required this.ticketId,
    this.assignedTo,
    this.isOffline,
  });

  @override
  State<FixflowWorkOrderLinesSection> createState() =>
      _FixflowWorkOrderLinesSectionState();
}

class _FixflowWorkOrderLinesSectionState
    extends State<FixflowWorkOrderLinesSection> {
  FixflowWorkOrderSnapshot? _snap;
  bool _canManage = false;
  bool _loading = true;
  bool _hidden = false; // tables not applied yet / service unavailable
  Object? _error;
  bool _busy = false;

  FixflowWorkOrderService get _svc => FixflowServices.workOrders;

  bool get _offline => (widget.isOffline ?? fixflowIsOffline)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FixflowWorkOrderLinesSection old) {
    super.didUpdateWidget(old);
    if (old.ticketId != widget.ticketId) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final svc = _svc;
      final results = await Future.wait<Object?>([
        svc.load(widget.ticketId),
        svc.canManage(),
      ]);
      if (!mounted) return;
      setState(() {
        _snap = results[0] as FixflowWorkOrderSnapshot?;
        _canManage = results[1] == true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _hidden = FixflowWorkOrderService.isPendingError(e);
        _error = _hidden ? null : e;
        _loading = false;
      });
    }
  }

  Future<void> _reloadSnapshot() async {
    final order = _snap?.order;
    if (order == null) return;
    final next = await _svc.snapshot(order);
    if (mounted) setState(() => _snap = next);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Direct writes need a connection (same rule as worklogs / photos).
  bool _blockedOffline() {
    if (_offline) {
      _snack(fixflowOfflineWriteMessage());
      return true;
    }
    return false;
  }

  bool get _isAssignee {
    final uid = _svc.userId;
    return uid != null && widget.assignedTo == uid;
  }

  bool get _canAdd => FixflowWorkOrderRules.canAdd(
        sheetOpen: _snap?.order.isOpen ?? false,
        canManage: _canManage,
        isAssignee: _isAssignee,
      );

  bool _canChange(FixflowWorkOrderLine l) => FixflowWorkOrderRules.canChange(
        sheetOpen: _snap?.order.isOpen ?? false,
        canManage: _canManage,
        lineCreatedBy: l.createdBy,
        userId: _svc.userId,
      );

  String _writeError(Object e) {
    final refused = e is StateError ||
        (e is Exception && '$e'.contains('42501')) ||
        '$e'.contains('row-level security');
    if (refused) {
      return ffT(
        'fixflow.mobile.wo_refused',
        'The sheet is locked or you are not allowed to change this line.',
      );
    }
    return ffT(
      'fixflow.mobile.wo_save_failed',
      'The line could not be saved: {error}',
      params: {'error': e},
    );
  }

  Future<void> _run(Future<void> Function() work, String doneMsg) async {
    setState(() => _busy = true);
    try {
      await work();
      await _reloadSnapshot();
      _snack(doneMsg);
    } catch (e) {
      _snack(_writeError(e));
      // The sheet may have been locked meanwhile: show the real state.
      try {
        await _reloadSnapshot();
      } catch (_) {}
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() async {
    if (_busy || _blockedOffline()) return;
    setState(() => _busy = true);
    try {
      final order = await _svc.openSheet(widget.ticketId);
      if (!mounted) return;
      setState(() => _snap = FixflowWorkOrderSnapshot(order: order));
    } catch (e) {
      _snack(_writeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final snap = _snap;
    if (snap == null || _busy || _blockedOffline()) return;
    final input = await showDialog<FixflowWorkOrderLineInput>(
      context: context,
      builder: (_) => _AddLineDialog(
        service: _svc,
        currency: snap.order.currency,
        sortOrder: snap.lines.length,
      ),
    );
    if (input == null) return;
    await _run(
      () => _svc.addLine(snap.order.id, input),
      ffT('fixflow.mobile.wo_line_added', 'Line added.'),
    );
  }

  Future<void> _editQuantity(FixflowWorkOrderLine line) async {
    if (_busy || _blockedOffline()) return;
    final minutes = line.quantityIsDerived;
    final value = await showDialog<double>(
      context: context,
      builder: (_) => _QuantityDialog(
        initial: minutes ? (line.workedMinutes ?? 0).toDouble() : line.quantity,
        minutes: minutes,
        title: line.description,
      ),
    );
    if (value == null) return;
    await _run(
      () => _svc.updateQuantity(line, value),
      ffT('fixflow.mobile.wo_line_updated', 'Line updated.'),
    );
  }

  Future<void> _delete(FixflowWorkOrderLine line) async {
    if (_busy || _blockedOffline()) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ffT('fixflow.mobile.wo_delete', 'Delete line')),
        content: Text(
          ffT(
            'fixflow.mobile.wo_delete_confirm',
            'Delete "{name}" from the sheet?',
            params: {'name': line.description},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ffT('common.cancel', 'Cancel')),
          ),
          FilledButton(
            key: const Key('fixflow_wo_delete_confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(ffT('common.delete', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(
      () => _svc.removeLine(line.id),
      ffT('fixflow.mobile.wo_line_deleted', 'Line deleted.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final title = ffT('fixflow.mobile.wo_lines', 'Parts & labour');

    Widget header({Widget? trailing}) => Row(
          children: [
            Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            if (trailing != null) trailing,
          ],
        );

    if (_loading) {
      return Padding(
        key: const Key('fixflow_wo_loading'),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: header(
          trailing: const SizedBox(
            width: AppSpacing.md,
            height: AppSpacing.md,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header(),
          _muted(
            ffT('fixflow.mobile.wo_load_failed',
                'The lines could not be loaded.'),
          ),
          TextButton.icon(
            key: const Key('fixflow_wo_retry'),
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: Text(ffT('fixflow.mobile.retry', 'Retry')),
          ),
        ],
      );
    }

    final snap = _snap;
    if (snap == null) {
      final canOpen = _canManage || _isAssignee;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header(
            trailing: canOpen
                ? TextButton.icon(
                    key: const Key('fixflow_wo_start'),
                    onPressed: _busy ? null : _start,
                    icon: const Icon(Icons.add),
                    label: Text(
                      ffT('fixflow.mobile.wo_start', 'Start parts & labour'),
                    ),
                  )
                : null,
          ),
          _muted(
            ffT(
              'fixflow.mobile.wo_not_started',
              'No parts or labour recorded yet.',
            ),
          ),
        ],
      );
    }

    final order = snap.order;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header(
          trailing: _canAdd
              ? TextButton.icon(
                  key: const Key('fixflow_wo_add_line'),
                  onPressed: _busy ? null : _add,
                  icon: const Icon(Icons.add),
                  label: Text(ffT('fixflow.mobile.wo_add_line', 'Add line')),
                )
              : null,
        ),
        if (!order.isOpen)
          _muted(
            ffT(
              'fixflow.mobile.wo_locked',
              'This sheet is locked ({status}). Lines can no longer be changed.',
              params: {'status': _statusLabel(order.status)},
            ),
            key: const Key('fixflow_wo_locked'),
          )
        else if (!_canAdd && snap.lines.isNotEmpty)
          _muted(
            ffT(
              'fixflow.mobile.wo_view_only',
              'You can view the lines but not change them.',
            ),
            key: const Key('fixflow_wo_view_only'),
          ),
        if (snap.lines.isEmpty)
          _muted(ffT('fixflow.mobile.wo_empty', 'No lines yet.'))
        else
          ...snap.lines.map((l) => _lineTile(l, order.currency)),
        if (snap.totals != null) _totals(snap.totals!),
        if (snap.cost != null) _cost(snap.cost!),
      ],
    );
  }

  Widget _lineTile(FixflowWorkOrderLine l, String currency) {
    final theme = Theme.of(context);
    final canChange = _canChange(l);
    final qty = l.quantityIsDerived
        ? fixflowMinutes(l.workedMinutes ?? 0)
        : '${NumberFormat('#,##0.####').format(l.quantity)} ${l.unitCode}';
    final detail = [
      _typeLabel(l.lineType),
      '$qty × ${fixflowMoney(l.unitPrice, currency)}',
      if (l.taxRatePercent > 0)
        '${NumberFormat('#,##.##').format(l.taxRatePercent)}%',
      if (!l.billable) ffT('fixflow.mobile.wo_not_billable', 'Not billable'),
    ].join(' · ');
    return ListTile(
      key: Key('fixflow_wo_line_${l.id}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        l.isLabour ? Icons.engineering_outlined : Icons.build_outlined,
      ),
      title: Text(l.description),
      subtitle: Text(detail),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            fixflowMoney(l.lineTotal, currency),
            style: theme.textTheme.bodyMedium,
          ),
          if (canChange) ...[
            IconButton(
              key: Key('fixflow_wo_edit_${l.id}'),
              tooltip: ffT('fixflow.mobile.wo_edit_qty', 'Change quantity'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: _busy ? null : () => _editQuantity(l),
            ),
            IconButton(
              key: Key('fixflow_wo_delete_${l.id}'),
              tooltip: ffT('fixflow.mobile.wo_delete', 'Delete line'),
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : () => _delete(l),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false, Key? key}) {
    final style = bold
        ? Theme.of(context).textTheme.titleSmall
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }

  Widget _totals(FixflowWorkOrderTotals t) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        children: [
          _row(
            ffT('fixflow.mobile.wo_total_parts', 'Parts (net)'),
            fixflowMoney(t.partsNet, t.currency),
          ),
          _row(
            ffT('fixflow.mobile.wo_total_labour', 'Labour (net)'),
            fixflowMoney(t.labourNet, t.currency),
          ),
          _row(
            ffT('fixflow.mobile.wo_total_minutes', 'Labour time'),
            fixflowMinutes(t.labourMinutes),
          ),
          _row(
            ffT('fixflow.mobile.wo_total_grand', 'Total (incl. tax)'),
            fixflowMoney(t.grandTotal, t.currency),
            bold: true,
            key: const Key('fixflow_wo_grand_total'),
          ),
        ],
      ),
    );
  }

  Widget _cost(FixflowWorkOrderCostTotals c) {
    return Padding(
      key: const Key('fixflow_wo_cost'),
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        children: [
          _row(
            ffT('fixflow.mobile.wo_cost', 'Cost'),
            fixflowMoney(c.costTotal, c.currency),
          ),
          _row(
            ffT('fixflow.mobile.wo_margin', 'Margin'),
            fixflowMoney(c.margin, c.currency),
          ),
          if (c.linesWithoutCost > 0)
            _row(
              ffT('fixflow.mobile.wo_cost_missing', 'Lines without cost'),
              '${c.linesWithoutCost}',
            ),
        ],
      ),
    );
  }

  Widget _muted(String text, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.outline,
              ),
        ),
      );
}

/// Quantity (or minutes) editor of one line.
class _QuantityDialog extends StatefulWidget {
  final double initial;
  final bool minutes;
  final String title;

  const _QuantityDialog({
    required this.initial,
    required this.minutes,
    required this.title,
  });

  @override
  State<_QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<_QuantityDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.minutes
        ? widget.initial.round().toString()
        : NumberFormat('0.####').format(widget.initial),
  );
  String? _err;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    final v = fixflowParseDecimal(_ctrl.text);
    if (v == null || !(v > 0)) {
      setState(
        () => _err = _invalidMessage(widget.minutes ? 'minutes' : 'quantity'),
      );
      return;
    }
    Navigator.of(context).pop(widget.minutes ? v.roundToDouble() : v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: TextField(
        key: const Key('fixflow_wo_qty_field'),
        controller: _ctrl,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: widget.minutes
              ? ffT('fixflow.mobile.wo_minutes', 'Minutes')
              : ffT('fixflow.mobile.wo_quantity', 'Quantity'),
          errorText: _err,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(ffT('common.cancel', 'Cancel')),
        ),
        FilledButton(
          key: const Key('fixflow_wo_qty_save'),
          onPressed: _save,
          child: Text(ffT('common.save', 'Save')),
        ),
      ],
    );
  }
}

/// New-line form: type, catalogue search (fills description / price / tax /
/// unit from the price list) or free text, quantity (minutes for labour).
class _AddLineDialog extends StatefulWidget {
  final FixflowWorkOrderService service;
  final String currency;
  final int sortOrder;

  const _AddLineDialog({
    required this.service,
    required this.currency,
    required this.sortOrder,
  });

  @override
  State<_AddLineDialog> createState() => _AddLineDialogState();
}

class _AddLineDialogState extends State<_AddLineDialog> {
  final _search = TextEditingController();
  final _desc = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _price = TextEditingController();
  final _tax = TextEditingController(text: '0');

  String _type = FixflowLineType.part;
  FixflowCatalogItem? _item;
  FixflowResolvedPrice? _resolved;
  bool _noPrice = false;
  List<FixflowCatalogItem> _results = const [];
  bool _searching = false;
  bool _searchFailed = false;
  String? _err;
  Timer? _debounce;
  int _seq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _desc.dispose();
    _qty.dispose();
    _price.dispose();
    _tax.dispose();
    super.dispose();
  }

  bool get _labour => _type == FixflowLineType.labour;

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) {
      setState(() {
        _results = const [];
        _searching = false;
        _searchFailed = false;
      });
      return;
    }
    _debounce =
        Timer(const Duration(milliseconds: 300), () => _runSearch(text));
  }

  Future<void> _runSearch(String text) async {
    final mine = ++_seq;
    setState(() {
      _searching = true;
      _searchFailed = false;
    });
    try {
      final items = await widget.service.searchItems(text);
      if (!mounted || mine != _seq) return;
      setState(() {
        _results = items;
        _searching = false;
      });
    } catch (_) {
      if (!mounted || mine != _seq) return;
      setState(() {
        _results = const [];
        _searching = false;
        _searchFailed = true;
      });
    }
  }

  Future<void> _pick(FixflowCatalogItem item) async {
    setState(() {
      _item = item;
      _type = item.lineType;
      _desc.text = item.name;
      _results = const [];
      _search.clear();
      _err = null;
    });
    final qty = _quantityForPrice();
    final price = await widget.service.resolvePrice(
      item.id,
      currency: widget.currency,
      quantity: qty,
    );
    if (!mounted || _item?.id != item.id) return;
    setState(() {
      _resolved = price;
      // Price list first; labour falls back to the list price like the web;
      // otherwise the person types the price.
      final unit = price?.unitPrice ??
          (_labour && item.currency == widget.currency ? item.listPrice : null);
      _noPrice = unit == null;
      _price.text = unit == null ? '' : NumberFormat('0.####').format(unit);
      _tax.text = NumberFormat('0.##').format(price?.taxRatePercent ?? 0);
    });
  }

  double _quantityForPrice() =>
      _labour ? 1 : (fixflowParseDecimal(_qty.text) ?? 1);

  void _clearItem() => setState(() {
        _item = null;
        _resolved = null;
        _noPrice = false;
      });

  void _save() {
    final description = _desc.text;
    final price = fixflowParseDecimal(_price.text) ?? 0;
    final tax = fixflowParseDecimal(_tax.text) ?? 0;
    final amount = fixflowParseDecimal(_qty.text) ?? 0;
    final minutes = _labour ? amount.round() : null;
    final problem = FixflowWorkOrderRules.validate(
      description: description,
      quantity: amount,
      unitPrice: price,
      taxRatePercent: tax,
      minutes: minutes,
      labour: _labour,
    );
    if (problem != null) {
      setState(() => _err = _invalidMessage(problem));
      return;
    }
    final FixflowWorkOrderLineInput input;
    if (_labour) {
      input = FixflowWorkOrderLineInput.labour(
        description: description.trim(),
        minutes: minutes!,
        hourlyRate: price,
        itemId: _item?.id,
        taxRatePercent: tax,
        sortOrder: widget.sortOrder,
      );
    } else {
      input = FixflowWorkOrderLineInput(
        lineType: _type,
        itemId: _item?.id,
        description: description.trim(),
        unitCode: _resolved?.unitCode ?? 'piece',
        unitUnece: _resolved?.unitUnece ?? 'C62',
        quantity: amount,
        unitPrice: price,
        taxRatePercent: tax,
        sortOrder: widget.sortOrder,
      );
    }
    Navigator.of(context).pop(input);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(ffT('fixflow.mobile.wo_add_line', 'Add line')),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                key: const Key('fixflow_wo_type'),
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: ffT('fixflow.mobile.wo_type', 'Type'),
                ),
                items: FixflowLineType.addable
                    .map(
                      (t) => DropdownMenuItem(
                        value: t,
                        child: Text(_typeLabel(t)),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _type = v);
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const Key('fixflow_wo_search'),
                controller: _search,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  labelText: ffT(
                    'fixflow.mobile.wo_search',
                    'Search the catalogue',
                  ),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searching
                      ? const Padding(
                          padding: EdgeInsets.all(AppSpacing.sm),
                          child: SizedBox(
                            width: AppSpacing.md,
                            height: AppSpacing.md,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                ),
              ),
              if (_searchFailed)
                _hint(
                  ffT(
                    'fixflow.mobile.wo_search_failed',
                    'The catalogue could not be searched. Enter the line as free text.',
                  ),
                )
              else if (_results.isEmpty &&
                  !_searching &&
                  _search.text.trim().isNotEmpty)
                _hint(
                  ffT(
                    'fixflow.mobile.wo_search_empty',
                    'No items found. Enter the line as free text.',
                  ),
                ),
              ..._results.map(
                (i) => ListTile(
                  key: Key('fixflow_wo_result_${i.id}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(i.name),
                  subtitle: i.code.isEmpty ? null : Text(i.code),
                  onTap: () => _pick(i),
                ),
              ),
              if (_item != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: InputChip(
                    key: const Key('fixflow_wo_item_chip'),
                    label:
                        Text(_item!.code.isEmpty ? _item!.name : _item!.code),
                    onDeleted: _clearItem,
                  ),
                ),
              if (_noPrice)
                _hint(
                  ffT(
                    'fixflow.mobile.wo_no_price',
                    'No price list entry for this item — enter the price.',
                  ),
                  key: const Key('fixflow_wo_no_price'),
                ),
              TextField(
                key: const Key('fixflow_wo_desc'),
                controller: _desc,
                maxLength: FixflowWorkOrderRules.maxDescription,
                decoration: InputDecoration(
                  labelText:
                      ffT('fixflow.mobile.wo_description', 'Description'),
                ),
              ),
              TextField(
                key: const Key('fixflow_wo_qty'),
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _labour
                      ? ffT('fixflow.mobile.wo_minutes', 'Minutes')
                      : ffT('fixflow.mobile.wo_quantity', 'Quantity'),
                ),
              ),
              TextField(
                key: const Key('fixflow_wo_price'),
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _labour
                      ? ffT(
                          'fixflow.mobile.wo_hourly_rate', 'Hourly rate (net)')
                      : ffT('fixflow.mobile.wo_unit_price', 'Unit price (net)'),
                  suffixText: widget.currency,
                ),
              ),
              TextField(
                key: const Key('fixflow_wo_tax'),
                controller: _tax,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: ffT('fixflow.mobile.wo_tax_rate', 'Tax rate (%)'),
                ),
              ),
              if (_err != null)
                Padding(
                  key: const Key('fixflow_wo_error'),
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    _err!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(ffT('common.cancel', 'Cancel')),
        ),
        FilledButton(
          key: const Key('fixflow_wo_save'),
          onPressed: _save,
          child: Text(ffT('common.save', 'Save')),
        ),
      ],
    );
  }

  Widget _hint(String text, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.outline,
              ),
        ),
      );
}
