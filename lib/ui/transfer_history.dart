part of '../main.dart';

// Older servers create a TR-<order id> opening at shipment time. Its original
// quantities are the stock posting, not proof of human delivery. Current stock
// can change later and must never be substituted for first_quantity.
Future<StockRow?> _postedTransfer(OyudentApi api, _BranchMove doc) async {
  try {
    Future<List<StockRow>> get(String path, Map<String, String> args) async {
      final query = Uri(
        queryParameters: {...args, 'branch_id': doc.target, 'no_paginate': '1'},
      ).query;
      final body = await api.get(
        '/in-invoice/$path?$query',
        limit: const Duration(seconds: 5),
      );
      final rows = _asMapList(body, requiredList: true);
      if (body['total'] != null && _asInt(body['total']) != rows.length)
        throw const FormatException();
      return rows;
    }

    final number = 'TR-${doc.id}';
    final headers = (await get('list', {'invoice_number': number})).where(
      (s) =>
          s['branch_id'] == doc.target &&
          s['invoice_number'] == number &&
          _field(s, ['id']) != null,
    );
    if (headers.length != 1) return null;
    final receipt = headers.single;
    final rows = await get('stock-detail/list', {
      'in_invoice_id': receipt['id'].toString(),
    });
    if (rows.isEmpty ||
        rows.any(
          (s) =>
              s['branch_id'] != doc.target ||
              s['in_invoice_id'] != receipt['id'] ||
              _amount1000(s['first_quantity']) == null,
        ))
      return null;
    final expected = int.tryParse('${receipt['product_line_count']}');
    if (expected != null && expected > 0 && expected != rows.length)
      return null;
    return {
      'at': _field(receipt, ['created_at', 'invoice_date']),
      'number': number,
      'actor': _field(receipt, ['created_by_name', 'created_by']),
      'items': [
        for (final s in rows)
          {..._transferLine(s), 'quantity': s['first_quantity']},
      ],
    };
  } catch (_) {
    return null;
  }
}

int? _amount1000(Object? raw) {
  final value = num.tryParse('$raw');
  if (value == null || !value.isFinite || value < 0 || value > 1e12)
    return null;
  final units = value * 1000;
  return (units - units.round()).abs() < 0.00001 ? units.round() : null;
}

String _moveQty(int value) => _stockText(value / 1000);

class _TransferComparison {
  final String name;
  _TransferComparison(this.name);
  int sent = 0, received = 0;
  final sourceLots = <String, int>{}, targetLots = <String, int>{};
  bool unlabelled = false;
  void add(StockRow row, bool source, int qty) {
    if (source) {
      sent += qty;
    } else {
      received += qty;
    }
    final lots = source ? sourceLots : targetLots;
    final lot = _issuedLot(row);
    if (qty == 0) return;
    if (lot.isEmpty || lot.contains(', ')) {
      unlabelled = true;
      return;
    }
    lots[lot] = (lots[lot] ?? 0) + qty;
  }

  bool get mismatch =>
      !unlabelled &&
      sent > 0 &&
      received > 0 &&
      (sourceLots.keys.toSet().difference(targetLots.keys.toSet()).isNotEmpty ||
          targetLots.keys
              .toSet()
              .difference(sourceLots.keys.toSet())
              .isNotEmpty ||
          sent == received &&
              sourceLots.entries.any((kv) => targetLots[kv.key] != kv.value));
  bool get issue => mismatch || sent != received;
}

// Compare product + variant, aggregating repeated lines. Different shelves
// or warehouse assignments at destination do not change product identity.
List<_TransferComparison>? _compareTransfer(
  List<StockRow> items,
  List<StockRow>? received,
) {
  if (received == null || items.isEmpty) return null;
  final results = <(String, String), _TransferComparison>{};
  for (final source in [true, false]) {
    for (final row in source ? items : received) {
      final product = _field(row, ['product_id']),
          variant = _field(row, ['product_variant_id', 'variant_id']);
      final qty = _amount1000(row['quantity']);
      if (product == null || variant == null || qty == null) return null;
      final key = (product, variant);
      final name = [
        _field(row, ['product_name', 'product_mn_name']) ?? product,
        _field(row, ['variant_name', 'size_name']),
        _field(row, ['color_name']),
      ].whereType<String>().join(' · ');
      (results[key] ??= _TransferComparison(name)).add(row, source, qty);
    }
  }
  return results.values.toList();
}

extension _TransferAudit on _BranchMove {
  bool get mutable =>
      status == 'ORDER_STATUS_PENDING' || status == 'ORDER_STATUS_PROCESSING';
  List<StockRow> get history => _asMapList(header['history']);
  List<StockRow> get events => _asMapList(header['events']);
  StockRow? lastEvent(String action) =>
      events.where((e) => e['action'] == action).lastOrNull;

  // A server that keeps goods in transit reports the state of each dispatched
  // transfer. It is empty when the receipt was posted at dispatch.
  String get state => header['transfer_state']?.toString() ?? '';
  bool get inTransit => state == 'IN_TRANSIT';
  List<StockRow>? get serverLines {
    final data = header['transfer'];
    return state.isNotEmpty && data is Map && data['lines'] is List
        ? _asMapList(data['lines'])
        : null;
  }

  static StockRow _serverLine(StockRow line, bool received) {
    final other = received ? _field(line, ['received_batch_number']) : null;
    return {
      'id': line['id'],
      'product_id': line['product_id'],
      'variant_id': line['variant_id'],
      'product_name': line['product_name'],
      'lot_number': other ?? line['batch_number'] ?? '',
      'expiration_date': line['expiration_date'],
      'quantity': received ? line['received'] : line['sent'],
    };
  }

  String get identity => jsonEncode([id, source, target, number]);
  String get shipmentRevision {
    final lineKeys =
        items
            .map(
              (i) => jsonEncode([
                i['id'],
                i['product_id'],
                i['variant_id'] ?? i['product_variant_id'],
                i['warehouse_id'],
                _amount1000(i['quantity']),
              ]),
            )
            .toList()
          ..sort();
    return jsonEncode(lineKeys);
  }

  StockRow? get physical {
    final event = lastEvent('count');
    return event != null && event['revision'] == shipmentRevision
        ? event
        : null;
  }

  // FIFO can draw a single order line from multiple lots. The lot reader
  // saves parts only for an unambiguous match with the full ordered quantity.
  List<StockRow> get sentLines => [
    if (serverLines case final lines?)
      for (final line in lines) _serverLine(line, false)
    else
      for (final item in items)
        if (item['issued_parts'] is List)
          for (final part in _asMapList(item['issued_parts']))
            {...item, ...part}
        else
          item,
  ];
  bool get dispatchMismatch =>
      items.any((i) => i['issued_parts'] != null) &&
      _compareTransfer(items, sentLines)?.any((c) => c.mismatch) == true;
  List<_TransferComparison>? get posting {
    if (serverLines case final lines?) {
      return inTransit
          ? null
          : _compareTransfer(sentLines, [
              for (final line in lines) _serverLine(line, true),
            ]);
    }
    final data = header['receipt'];
    return data is Map && data['items'] is List
        ? _compareTransfer(sentLines, _asMapList(data['items']))
        : null;
  }

  List<_TransferComparison>? get comparison =>
      physical == null || state.isNotEmpty
      ? null
      : _compareTransfer(sentLines, _asMapList(physical?['items']));
  bool get hasIssue =>
      state == 'DIFFERENT' ||
      comparison?.any((c) => c.issue) == true ||
      posting?.any((c) => c.issue) == true ||
      dispatchMismatch;
  bool get checked =>
      state == 'RECEIVED' ||
      physical?['confirmed'] == true &&
          comparison?.every((c) => !c.issue && !c.unlabelled) == true;
  DateTime? get deadline {
    // due_date is the financial due date. Delivery has a separate deadline.
    final d = DateTime.tryParse(
      '${header['deadline'] ?? lastEvent('deadline')?['date']}',
    );
    return d != null && d.year >= 2000 ? d : null;
  }

  bool get overdue {
    final d = deadline;
    if (d == null ||
        checked ||
        const {
          'ORDER_STATUS_DELIVERED',
          'ORDER_STATUS_CANCELLED',
          'ORDER_STATUS_RETURNED',
        }.contains(status))
      return false;
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final day = d.isUtc ? d.add(const Duration(hours: 8)) : d;
    return DateTime.utc(day.year, day.month, day.day + 1).isBefore(now);
  }

  void recordStatus(_BranchMove? previous) {
    final same = previous != null && previous.identity == identity;
    final track = same ? previous.history : <StockRow>[];
    if (track.isEmpty || track.last['status'] != status) {
      track.add({'status': status, 'at': DateTime.now().toIso8601String()});
    }
    header['history'] = track;
    if (same &&
        previous.status == status &&
        previous.state == state &&
        previous.header['updated_at'] == header['updated_at'] &&
        previous.shipmentRevision == shipmentRevision) {
      for (final key in ['receipt', 'transfer', 'movements', 'checkedAt']) {
        if (previous.header[key] != null) header[key] = previous.header[key];
      }
    }
  }
}

// Preserve staff-entered checks separately from the replaceable order list.
// Only display records to the same account and exact transfer identity.
class _TransferJournal {
  _TransferJournal(this.account, this.directory);
  final String account;
  final Directory? directory;
  File get file => _posFile('transfer-events', [account], directory: directory);
  StockRow read() {
    if (!file.existsSync()) return {};
    final raw = jsonDecode(file.readAsStringSync());
    if (raw is! StockRow ||
        raw['owner'] != account ||
        raw['entries'] is! StockRow)
      throw const FormatException();
    return raw['entries'] as StockRow;
  }

  void attach(List<_BranchMove> docs) {
    final all = read();
    for (final doc in docs) {
      doc.header['events'] = _asMapList(all[doc.identity]);
    }
  }

  void append(_BranchMove doc, StockRow data) {
    final all = read();
    final entries = _asMapList(all[doc.identity]);
    entries.add({...data, 'at': DateTime.now().toIso8601String()});
    all[doc.identity] = entries;
    _writeLocal(file, {'owner': account, 'entries': all});
    doc.header['events'] = entries;
  }
}
