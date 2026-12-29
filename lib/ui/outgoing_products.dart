part of '../main.dart';

// The order list contains headers. Load products once when Зарлага opens.
// The checkout and the background order sync do not need this download.
class _InvoiceProductIndex {
  final _lines = <String, List<StockRow>>{};
  final _products = <String, List<Product>>{};
  bool loaded = false;
  bool busy = false;
  bool partial = false;

  void reset() {
    _lines.clear();
    _products.clear();
    loaded = false;
    partial = false;
    busy = false;
  }

  void remember(String id, Iterable<StockRow> items) {
    if (id.isEmpty || items.isEmpty) return;
    _lines[id] = items.toList();
    _products.remove(id);
  }

  List<Product> forOrder(StockRow row, ProductLookup? lookup) {
    final id = row['id']?.toString() ?? '';
    if (id.isEmpty) return const [];
    return _products.putIfAbsent(
      id,
      () => [
        for (final item in _lines[id] ?? _asMapList(row['items']))
          lookup?.resolve(item) ?? Product.fromApi(item),
      ],
    );
  }

  List<Product> forLocal(StockRow entry, ProductLookup? lookup) {
    final receipt = entry['receipt'];
    if (receipt is! Map) return const [];
    return [
      for (final item in _asMapList(receipt['lines']))
        lookup?.resolve(item) ?? Product.fromApi(item),
    ];
  }

  bool matches(List<Product> lines, String query) =>
      lines.any((p) => (query.isEmpty || p.searchText.contains(query)));

  void clearResolved() => _products.clear();
}

extension _OutgoingProducts on _ZarlagaInvoicePageState {
  File? get _indexFile {
    final owner = widget.accountId, branch = widget.branchId;
    if (owner == null || owner.isEmpty || branch == null || branch.isEmpty)
      return null;
    return _posFile('invoice-products', [
      owner,
      branch,
    ], directory: widget.directory);
  }

  Future<void> _loadProductIndex() async {
    final owner = widget.accountId, branch = widget.branchId;
    final scope = revision;
    final index = productIndex;
    index.partial = false;
    final file = _indexFile;
    bool active() =>
        mounted && scope == revision && identical(index, productIndex);
    final headers = {
      for (final row in orders)
        if (row['id'] != null) '${row['id']}': row,
    };
    final missing = {
      for (final e in headers.entries)
        if (index.forOrder(e.value, widget.lookup).isEmpty) e.key,
    };
    if (missing.isEmpty) {
      index.loaded = true;
      return;
    }
    final grouped = await _branchLines(
      file: file,
      owner: owner,
      branch: branch,
      headers: headers,
      missing: missing,
      api: readOnly ? null : api,
      active: active,
      onProblem: (message) {
        if (active()) index.partial = true;
      },
    );
    if (!active()) return;
    final store = cache;
    for (final (i, id) in missing.indexed) {
      // An opened order can supply more complete issued lots during the download.
      if (index._lines.containsKey(id)) continue;
      if (grouped[id]?.isNotEmpty == true) {
        index.remember(id, grouped[id]!);
        continue;
      }
      if (i % 50 == 49) {
        await Future<void>.delayed(Duration.zero);
        if (!active()) return;
      }
      try {
        final detail = store?.readDetail(headers[id]!);
        if (detail != null) index.remember(id, _asMapList(detail['items']));
      } on Exception {
        index.partial = true;
      }
      if (index.forOrder(headers[id]!, widget.lookup).isEmpty)
        index.partial = true;
    }
    index.loaded = true;
  }

  Future<void> loadInvoiceProducts() async {
    final scope = revision, index = productIndex;
    if (index.busy || loading) return;
    changeProducts(() => index.busy = true);
    try {
      if (!index.loaded) {
        await _loadProductIndex();
        if (!mounted || scope != revision) return;
      }
    } catch (e) {
      if (mounted && scope == revision)
        _notice(
          context,
          e is FormatException
              ? e.message
              : 'Барааны мөрүүдийг татаж чадсангүй.',
          failed: true,
        );
    } finally {
      if (mounted && scope == revision)
        changeProducts(() => index.busy = false);
    }
  }

  Widget previewProducts(List<Product> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in items.take(2))
            Text(
              _productSummary([
                p.bothNames,
                p.categoryLabel,
                if (p.lotNumber.isNotEmpty) 'LOT ${p.lotNumber}',
                p.location(),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: green),
            ),
          if (items.length > 2)
            Text(
              '+ ${items.length - 2} мөр',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
        ],
      ),
    );
  }
}

// Only store display fields, never cost, profit, payment details or notes.
StockRow _productFields(StockRow row) => {
  for (final k in const [
    'quantity',
    'product_id',
    'product_name',
    'product_display_name',
    'product_mn_name',
    'english_name',
    'category_code',
    'category_name',
    'variant_id',
    'product_variant_id',
    'variant_name',
    'variant_code',
    'barcode',
    'warehouse_id',
    'warehouse_name',
    'in_invoice_id',
    'stock_id',
    'section_name',
    'shelf_label',
    'size_name',
    'color_name',
  ])
    if (row[k] is String || row[k] is num) k: row[k],
  'lot_number': _issuedLot(row),
};

String _lineRevision(StockRow order) => jsonEncode([
  2,
  order['invoice_number'],
  order['company_id'],
  order['invoice_date'],
  order['updated_at'] ?? order['updatedAt'],
  order['status_code'],
  order['total'] ?? order['total_gross'] ?? order['total_amount'],
]);

// Older POS copies did not include quantities. They still identify names
// and lots for offline browsing, but must be refreshed before forecasting.
String _previousLineRevision(StockRow order) => jsonEncode([
  order['invoice_number'],
  order['updated_at'] ?? order['updatedAt'],
  order['status_code'],
  order['total'] ?? order['total_gross'],
]);

Future<Map<String, List<StockRow>>> _branchLines({
  required File? file,
  required String? owner,
  required String? branch,
  required OyudentApi? api,
  required Map<String, StockRow> headers,
  required Set<String> missing,
  required bool Function() active,
  required ValueChanged<String> onProblem,
}) async {
  if (missing.isEmpty) return const {};
  final grouped = <String, List<StockRow>>{};
  var legacy = false;
  if (file != null && file.existsSync()) {
    try {
      final data = jsonDecode(file.readAsStringSync());
      if (data is Map &&
          data['owner'] == owner &&
          data['branch'] == branch &&
          data['orders'] is Map) {
        for (final id in missing) {
          final cached = data['orders'][id];
          if (cached is! Map) continue;
          final oldRevision =
              cached['revision'] == _previousLineRevision(headers[id]!);
          if (oldRevision ||
              cached['revision'] == _lineRevision(headers[id]!)) {
            legacy = legacy || oldRevision;
            final items = _asMapList(cached['items']);
            if (items.isNotEmpty) grouped[id] = items;
          }
        }
      }
    } on Exception {
      grouped.clear();
    }
  }
  final fresh =
      !legacy &&
      grouped.length == missing.length &&
      missing.every(
        (id) => _field(headers[id]!, const ['updated_at', 'updatedAt']) != null,
      );
  if (!fresh && api != null && branch != null && branch.isNotEmpty) {
    try {
      final response = await api.get(
        '/order/item/list?branch_id=${Uri.encodeQueryComponent(branch)}&no_paginate=1',
      );
      if (!active()) return const {};
      final rows = _asMapList(response, requiredList: true);
      final downloaded = <String, List<StockRow>>{};
      for (final (i, row) in rows.indexed) {
        if (i > 0 && i % 1000 == 0) {
          await Future<void>.delayed(Duration.zero);
          if (!active()) return const {};
        }
        final id = row['order_id']?.toString();
        if (id == null ||
            !headers.containsKey(id) ||
            row['branch_id']?.toString() != branch)
          continue;
        (downloaded[id] ??= []).add(_productFields(row));
      }
      grouped
        ..clear()
        ..addAll(downloaded);
      if (file != null && active()) {
        try {
          _writeLocal(file, {
            'owner': owner,
            'branch': branch,
            'orders': {
              for (final e in grouped.entries)
                e.key: {
                  'revision': _lineRevision(headers[e.key]!),
                  'items': e.value,
                },
            },
          });
        } on FileSystemException {
          onProblem('Барааны мөрүүдийг офлайнаар хадгалж чадсангүй.');
        }
      }
    } on OyudentApiException catch (e) {
      if (!active()) return const {};
      if (e.status == 401 || e.status == 403) {
        if (file != null && file.existsSync()) _writeLocal(file, null);
        throw const FormatException('Зарлагын бараа харах эрхээ шалгана уу.');
      }
      onProblem('Хадгалсан барааны мөрүүдийг харуулж байна.');
    } on Exception {
      if (!active()) return const {};
      onProblem('Хадгалсан барааны мөрүүдийг харуулж байна.');
    }
  }

  return grouped;
}
