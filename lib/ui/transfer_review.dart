part of '../main.dart';

String? _field(Map row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value.toString().trim().isNotEmpty)
      return value.toString();
  }
  return null;
}

String? _destinationBranch(Map order, List<Map<String, dynamic>> branches) {
  final explicit = _field(order, [
    'receiving_branch_id',
    'destination_branch_id',
    'to_branch_id',
    'receivingBranchId',
  ]);
  if (explicit != null) return explicit;
  final buyer = _field(order, ['company_id', 'companyId']);
  final name = _field(order, ['company_name'])?.trim().toLowerCase();
  final candidates = branches
      .where(
        (b) =>
            b['id'] != null &&
            b['id'].toString() != order['branch_id']?.toString() &&
            ((buyer != null && b['company_id']?.toString() == buyer) ||
                (name != null && _refName(b).trim().toLowerCase() == name)),
      )
      .toList();
  return candidates.length == 1 ? candidates.single['id'].toString() : null;
}

// The transfer endpoint matches exact names, while older orders use mixed
// legal suffixes and both spelling variants. Never match arbitrary substrings.
String _transferName(String value) {
  final name = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-zа-яёөү0-9]'), '')
      .replaceFirst(RegExp(r'(llc|ххк)$'), '');
  return switch (name) {
    'оюудент' || 'оюдент' => 'oyudent',
    'sentech' || 'сэнтех' || 'центех' => 'centech',
    _ => name,
  };
}

String? _transferTarget(StockRow order, List<StockRow> branches) {
  final direct = _destinationBranch(order, branches);
  if (direct != null) return direct;
  final label = _transferName(
    _field(order, const ['company_name', 'companyName']) ?? '',
  );
  if (label != 'oyudent' && label != 'centech') return null;
  final source = _field(order, const ['branch_id', 'branchId']);
  final matches = branches.where(
    (b) => b['id']?.toString() != source && _transferName(_refName(b)) == label,
  );
  return matches.length == 1 ? matches.single['id']?.toString() : null;
}

bool _internalTransfer(StockRow order, List<StockRow> branches) {
  if (const ['is_internal_transfer', 'isInternalTransfer'].any(
    (key) => const {'true', '1'}.contains(order[key]?.toString().toLowerCase()),
  ))
    return true;
  final source = _field(order, const ['branch_id', 'branchId']);
  final target = _transferTarget(order, branches);
  if (target != null) return target != source;

  // Restricted accounts may only have the source in their branch directory.
  final buyer = _transferName(
    _field(order, const ['company_name', 'companyName']) ?? '',
  );
  if (buyer != 'oyudent' && buyer != 'centech') return false;
  var sender = _field(order, const ['branch_name', 'branchName']);
  if (sender == null && source != null) {
    for (final branch in branches) {
      if (branch['id']?.toString() == source) {
        sender = _refName(branch);
        break;
      }
    }
  }
  return _transferName(sender ?? '') ==
      (buyer == 'oyudent' ? 'centech' : 'oyudent');
}

StockRow _transferLine(StockRow row) {
  final fields = _readDispatchNote(row['note']).fields;
  return {
    for (final key in const [
      'id',
      'product_id',
      'product_name',
      'product_mn_name',
      'product_display_name',
      'variant_id',
      'product_variant_id',
      'variant_name',
      'size_name',
      'color_name',
      'unit_name',
      'unit',
      'warehouse_id',
      'warehouse_name',
      'barcode',
      'quantity',
    ])
      if (row[key] is String || row[key] is num) key: row[key],
    'lot_number': _issuedLot(row),
    'expiration_date': fields.expiry ?? _lotExpiry(row),
  };
}

// Only a minimal, branch-scoped display copy is saved. The complete order
// includes customer payment details which do not belong on this screen.
class _BranchMove {
  _BranchMove(this.header, this.items);
  final StockRow header;
  List<StockRow> items;
  String get id => header['id'];
  String get source => header['branch_id'];
  String get target => header['to_branch_id'];
  String get status => header['status_code'];
  String get number => header['invoice_number'];
  String get route => "${header['branch_name']} → ${header['to_branch_name']}";
  bool get shipped => const {
    'ORDER_STATUS_SHIPPING',
    'ORDER_STATUS_DELIVERED',
    'ORDER_STATUS_FAILED_DELIVERY',
    'ORDER_STATUS_RETURNED',
  }.contains(status);
  bool get missingLots => shipped && items.any((i) => _issuedLot(i).isEmpty);
  // Preserve historical lookups on refresh only for the same order revision
  // and unchanged server line IDs. A new server-provided lot always wins.
  void retainIssuedLots(_BranchMove? prior) {
    if (prior == null ||
        !shipped ||
        source != prior.source ||
        target != prior.target ||
        status != prior.status ||
        number != prior.number ||
        header['updated_at'] == null ||
        header['updated_at'] != prior.header['updated_at'] ||
        items.length != prior.items.length)
      return;
    final old = {for (final item in prior.items) item['id']: item};
    if (old.length != items.length) return;
    for (final item in items) {
      final other = old[item['id']];
      if (item['id'] != null &&
          other != null &&
          _issuedKey(item) != null &&
          _issuedKey(item) == _issuedKey(other) &&
          item['quantity'] == other['quantity']) {
        if (_issuedLot(item).isEmpty) item['lot_number'] = _issuedLot(other);
        if (other['issued_parts'] is List)
          item['issued_parts'] = other['issued_parts'];
      }
    }
  }

  StockRow toJson() => {...header, 'items': items}..remove('events');
  bool includes(String query) =>
      query.isEmpty ||
      '$number $route'.toLowerCase().contains(query) ||
      items.any((i) => i.values.join(' ').toLowerCase().contains(query));
}

List<_BranchMove> _matchingTransfers(
  List<StockRow> orders,
  String branch,
  List<StockRow> branches,
  List<StockRow> companies,
) {
  final names = {for (final b in branches) '${b['id']}': _refName(b)};
  final buyers = {for (final c in companies) '${c['id']}': _refName(c)};
  final result = <_BranchMove>[];
  final seen = <String>{};
  for (final order in orders) {
    final source = _field(order, const ['branch_id', 'branchId']);
    final id = _field(order, const ['id', 'order_id']);
    if (id == null || source == null || names[source] == null) continue;
    final customer =
        _field(order, const ['company_name', 'companyName']) ??
        buyers[_field(order, const ['company_id', 'companyId'])] ??
        _field(order, const ['to_branch_name', 'receiving_branch_name']) ??
        '';
    final to = _transferTarget({...order, 'company_name': customer}, branches);
    if (to == null ||
        to == source ||
        (branch != source && branch != to) ||
        !seen.add(id))
      continue;
    final target = names[to] ?? customer;
    if (target.isEmpty) continue;
    final header = <String, dynamic>{
      'id': id,
      'branch_id': source,
      'branch_name': _field(order, const ['branch_name']) ?? names[source],
      'to_branch_id': to,
      'to_branch_name': target,
      'company_name': customer.isEmpty ? target : customer,
      'company_id': _field(order, const ['company_id', 'companyId']),
      'deadline': _field(order, const [
        'transfer_due_date',
        'delivery_due_date',
        'expected_delivery_at',
      ]),
      'sender': _field(order, const [
        'transferred_by_name',
        'shipped_by_name',
        'sent_by_name',
        'transferred_by',
        'shipped_by',
        'sent_by',
      ]),
      'receiver': _field(order, const ['received_by_name', 'received_by']),
      'confirmer': _field(order, const ['confirmed_by_name', 'confirmed_by']),
      for (final key in const [
        'created_at',
        'created_by',
        'created_by_name',
        'shipped_at',
        'received_at',
        'confirmed_at',
        'due_date',
      ])
        if (order[key] is String) key: order[key],
      'invoice_number':
          _field(order, const ['invoice_number', 'invoiceNumber']) ?? id,
      'status_code': _field(order, const ['status_code', 'statusCode']) ?? '',
      'transfer_state': _field(order, const ['transfer_state']) ?? '',
      'status_name': _field(order, const ['status_name', 'statusName']) ?? '',
      'updated_at': _field(order, const ['updated_at', 'updatedAt']),
      'invoice_date': _field(order, const ['invoice_date', 'created_at']) ?? '',
    };
    result.add(
      _BranchMove(
        header,
        _asMapList(order['items']).map(_transferLine).toList(),
      ),
    );
  }
  return result;
}

// GET /order/internal-transfer/list returns lines in BOTH directions. Pair
// exact source/customer labels observed on order headers, then join on IDs,
// never on the invoice number. The order list supplies the delivery status.
Future<void> _readTransferLines(OyudentApi api, List<_BranchMove> docs) async {
  final empty = {
    for (final d in docs)
      if (d.items.isEmpty) d.id: d,
  };
  final pairs = <(String, String)>{};
  for (final d in empty.values) {
    final a = d.header['branch_name'].toString().trim();
    final b = d.header['company_name'].toString().trim();
    if (a.isEmpty || b.isEmpty) continue;
    pairs.add(a.compareTo(b) < 0 ? (a, b) : (b, a));
  }
  final seen = <(String, String)>{};
  for (final (a, b) in pairs) {
    try {
      final query = Uri(
        queryParameters: {
          'entity_a_name': a,
          'entity_b_name': b,
          'no_paginate': '1',
        },
      ).query;
      final response = await api.get('/order/internal-transfer/list?$query');
      for (final item in _asMapList(response, requiredList: true)) {
        final doc = empty[item['order_id']?.toString()];
        if (doc == null || '${item['branch_id']}' != doc.source) continue;
        final id = _field(item, const ['id']);
        if (id != null && !seen.add((doc.id, id))) continue;
        doc.items.add(_transferLine(item));
      }
    } on OyudentApiException catch (e) {
      if (e.status == 401 || e.status == 403) rethrow;
      // Legacy servers: the order detail can still be opened individually.
    } on Exception {
      // Keep the readable order headers and offer a per-order detail retry.
    }
  }
}
