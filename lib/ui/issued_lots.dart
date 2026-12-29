part of '../main.dart';

// An explicitly printed dispatch label takes precedence when reprinting.
String _issuedLot(Map row) =>
    (_readDispatchNote(row['note']).fields.lot ?? _stockLot(row)).trim();

typedef _IssuedKey = (String, String, String);

_IssuedKey? _issuedKey(Map row) {
  final product = _field(row, const ['product_id', 'productId']);
  final variant = _field(row, const [
    'variant_id',
    'product_variant_id',
    'variantId',
  ]);
  final warehouse = _field(row, const ['warehouse_id', 'warehouseId']);
  if (product == null || variant == null || warehouse == null) return null;
  return (product, variant, warehouse);
}

bool _outboundMovement(StockRow row) {
  final code = _field(row, const ['direction_code', 'move_dir'])?.toUpperCase();
  return code == 'VARIANT_STOCK_TXN_DIRECTION_OUT' || code == 'OUT';
}

// Older orders omit the lot. Look up actual outbound transactions only for
// an opened order. Never infer it from current stock, expiry or a barcode.
Future<List<StockRow>> _loadIssuedLots(
  OyudentApi api, {
  required String orderId,
  required String branchId,
  required List<StockRow> items,
  void Function(List<StockRow>)? onMovements,
}) async {
  if (orderId.isEmpty || branchId.isEmpty) return items;
  final counts = <_IssuedKey, int>{};
  for (final item in items) {
    final key = _issuedKey(item);
    if (key != null) counts[key] = (counts[key] ?? 0) + 1;
  }
  final needed = onMovements != null
      ? counts.keys.toSet()
      : {
          for (final row in items)
            if (_issuedLot(row).isEmpty && counts[_issuedKey(row)] == 1)
              _issuedKey(row)!,
        };
  if (needed.isEmpty && onMovements == null) return items;
  final branch = Uri.encodeQueryComponent(branchId);
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  Future<List<StockRow>> read(String path) async {
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) throw TimeoutException('Stock detail');
    final result = await api
        .get('/in-invoice/$path&branch_id=$branch&no_paginate=1', limit: left)
        .timeout(left);
    return _asMapList(result, requiredList: true);
  }

  try {
    final movements = await read(
      'stock-txn/list?order_id=${Uri.encodeQueryComponent(orderId)}',
    );
    final stock = <(String, _IssuedKey), List<StockRow>>{};
    String lot(StockRow move) {
      final label = _issuedLot(move);
      if (label.isNotEmpty) return label;
      final key = _issuedKey(move),
          receipt = _field(move, const ['in_invoice_id']);
      if (key == null || receipt == null) return '';
      final stockId = _field(move, const ['in_invoice_stock_id', 'stock_id']);
      final matches = stock[(receipt, key)]?.where(
        (s) => stockId == null || s['id']?.toString() == stockId,
      );
      return matches != null && matches.length == 1
          ? _issuedLot(matches.single)
          : '';
    }

    void report() => onMovements?.call([
      for (final m in movements)
        if (m['order_id']?.toString() == orderId &&
            m['branch_id']?.toString() == branchId)
          {
            ..._transferLine(m),
            'lot_number': lot(m),
            'at': m['created_at'],
            'actor': _field(m, const ['created_by_name', 'created_by']),
            'quantity': m['moved_qty'] ?? m['quantity'],
            'origin': m['in_invoice_no'],
            'outbound': _outboundMovement(m),
            'direction': _field(m, const [
              'direction_name',
              'move_dir',
              'direction_code',
            ]),
          },
    ]);
    report();
    if (needed.isEmpty) return items;
    final byKey = <_IssuedKey, List<StockRow>>{};
    final receipts = <String>{};
    for (final move in movements) {
      final key = _issuedKey(move);
      if (key == null ||
          !needed.contains(key) ||
          !_outboundMovement(move) ||
          move['order_id']?.toString() != orderId ||
          move['branch_id']?.toString() != branchId)
        continue;
      (byKey[key] ??= []).add(move);
      final receipt = _field(move, const ['in_invoice_id']);
      if (receipt != null && _issuedLot(move).isEmpty) receipts.add(receipt);
    }
    // Group requests by original receipt. A receipt can contain multiple
    // batches of the same variant, so skip any unresolved ambiguities.
    final pending = receipts.iterator;
    Future<void> lookup() async {
      while (pending.moveNext()) {
        final receipt = pending.current;
        final rows = await read(
          'stock-detail/list?in_invoice_id=${Uri.encodeQueryComponent(receipt)}',
        );
        for (final row in rows) {
          final key = _issuedKey(row);
          if (key == null ||
              !needed.contains(key) ||
              row['branch_id']?.toString() != branchId ||
              row['in_invoice_id']?.toString() != receipt)
            continue;
          (stock[(receipt, key)] ??= []).add(row);
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < math.min(receipts.length, 3); i++) lookup(),
    ]);
    if (receipts.isNotEmpty) report();
    StockRow enrich(StockRow item) {
      final key = _issuedKey(item);
      final moves = byKey[key];
      if (moves == null ||
          key == null ||
          counts[key] != 1 ||
          onMovements == null && _issuedLot(item).isNotEmpty)
        return item;
      final expected = num.tryParse('${item['quantity']}');
      if (expected == null || !expected.isFinite || expected <= 0) return item;
      var qty = 0.0;
      final lots = <String, num>{};
      for (final move in moves) {
        final delta = num.tryParse('${move['moved_qty'] ?? move['quantity']}');
        if (delta == null || !delta.isFinite || delta == 0) return item;
        qty += delta.abs();
        final label = lot(move);
        if (label.isEmpty) return item;
        lots[label] = (lots[label] ?? 0) + delta.abs();
      }
      if ((qty - expected).abs() > 0.000001) return item;
      return {
        ...item,
        if (_issuedLot(item).isEmpty) 'lot_number': lots.keys.join(', '),
        if (onMovements != null)
          'issued_parts': [
            for (final part in lots.entries)
              {'lot_number': part.key, 'quantity': part.value},
          ],
      };
    }

    return items.map(enrich).toList();
  } catch (_) {
    // A cashier with order access need not have read access to stock history.
    return items;
  }
}
