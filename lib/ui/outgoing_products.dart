part of '../main.dart';

// The order list contains headers. Load products once when Зарлага opens.
// The checkout and the background order sync do not need this download.
class _InvoiceProductIndex {
  final _lines = <String, List<StockRow>>{};
  final _products = <String, List<Product>>{};
  _InvoiceCategories? categories;
  bool loaded = false;
  bool busy = false;
  bool partial = false;

  void reset() {
    _lines.clear();
    clearResolved();
    loaded = false;
    partial = false;
    busy = false;
  }

  void remember(String id, Iterable<StockRow> items) {
    if (id.isEmpty || items.isEmpty) return;
    _lines[id] = items.toList();
    _products.remove(id);
    categories = null;
  }

  List<Product> forOrder(StockRow row, ProductLookup? lookup) {
    final id = row['id']?.toString() ?? '';
    if (id.isEmpty) return const [];
    final branch = _field(row, const ['branch_id', 'branchId']);
    return _products.putIfAbsent(
      id,
      () => [
        for (final item in _lines[id] ?? _asMapList(row['items']))
          if ((_field(item, const ['order_id', 'orderId']) ?? id) == id &&
              _inBranch(item, branch))
            lookup?.resolve(item, branchId: branch) ?? Product.fromApi(item),
      ],
    );
  }

  bool _inBranch(StockRow item, String? branch) =>
      branch == null ||
      (_field(item, const ['branch_id', 'branchId']) ?? branch) == branch;

  List<Product> forLocal(StockRow entry, ProductLookup? lookup) {
    final receipt = entry['receipt'];
    if (receipt is! Map) return const [];
    final branch = entry['body']?['branchId']?.toString();
    return [
      for (final item in _asMapList(receipt['lines']))
        if (_inBranch(item, branch))
          lookup?.resolve(item, branchId: branch) ?? Product.fromApi(item),
    ];
  }

  void clearResolved() {
    _products.clear();
    categories = null;
  }
}

// A queued receipt can have just the category name. Match it to a code
// only if that name identifies a single category in this branch's invoices.
class _InvoiceCategories {
  _InvoiceCategories(Iterable<Product> lines) {
    final codes = <String, String>{};
    final names = <String, String>{};
    for (final p in lines) {
      final name = p.categoryName.toLowerCase();
      final code = p.categoryCode;
      if (code.isEmpty) {
        names[name] = p.categoryName.isEmpty ? 'Ангилалгүй' : p.categoryName;
      } else {
        if (name.isNotEmpty) {
          _byName.update(
            name,
            (old) => old == code ? code : null,
            ifAbsent: () => code,
          );
          codes[code] = p.categoryName;
        } else {
          codes.putIfAbsent(code, () => code);
        }
      }
    }
    final entries =
        <String, String>{
          for (final e in codes.entries)
            'code:${e.key}':
                _byName[e.value.toLowerCase()] == null && e.value != e.key
                ? '${e.value} · ${e.key}'
                : e.value,
          for (final e in names.entries)
            if (_byName[e.key] == null) 'name:${e.key}': e.value,
        }.entries.toList()..sort(
          (a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()),
        );
    options.addEntries(entries);
  }

  final _byName = <String, String?>{};
  final options = <String, String>{'all': 'Бүх ангилал'};

  String id(Product p) {
    final name = p.categoryName.toLowerCase();
    final code = p.categoryCode.isEmpty ? _byName[name] : p.categoryCode;
    return code == null ? 'name:$name' : 'code:$code';
  }
}

extension _OutgoingProducts on _ZarlagaInvoicePageState {
  _InvoiceCategories get invoiceCategories =>
      productIndex.categories ??= _InvoiceCategories(
        orders
            .expand((order) => productIndex.forOrder(order, widget.lookup))
            .followedBy(
              branchReceipts.expand(
                (entry) => productIndex.forLocal(entry, widget.lookup),
              ),
            ),
      );

  bool _inCategory(Product p) =>
      selectedCategory == null || invoiceCategories.id(p) == selectedCategory;

  // When a search describes a product, it must match the same line as
  // the category. A header match (customer, number) still covers the order.
  bool matchesLines(List<Product> lines, String query) => lines.any(
    (p) => _inCategory(p) && (query.isEmpty || p.searchText.contains(query)),
  );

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
    if (selectedCategory != null) {
      final selected = items.where(_inCategory).toList();
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        width: double.infinity,
        decoration: BoxDecoration(
          color: activeSurface,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${selected.length}/${items.length} мөр · Дүн нь бүтэн баримтынх',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
            for (final p in selected) ...[
              const SizedBox(height: 6),
              Text(
                _productSummary([
                  p.bothNames,
                  _productValue(p.apiStock, const ['variant_name', 'variant']),
                  if (p.lotNumber.isNotEmpty) 'LOT ${p.lotNumber}',
                  if (p.quantity > 0) '× ${_stockText(p.quantity)}',
                ]),
                style: const TextStyle(
                  color: ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.place_outlined, size: 16, color: green),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      p.location().isEmpty
                          ? 'Байршил тодорхойгүй'
                          : p.location(),
                      style: const TextStyle(fontSize: 12, color: green),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }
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
    'variant_id',
    'product_variant_id',
    'variant_name',
    'variant_code',
    'barcode',
    'warehouse_id',
    'in_invoice_id',
    'stock_id',
    'size_name',
    'color_name',
  ])
    if (row[k] is String || row[k] is num) k: row[k],
  'category_code': _productCategoryCode(row),
  'category_name': _productCategoryName(row),
  'warehouse_name': _productValue(row, _warehouses),
  'section_name': _productValue(row, _sectionNames),
  'shelf_label': _productValue(row, _shelfLabels),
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
