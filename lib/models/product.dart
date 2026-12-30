part of '../main.dart';

// A blank Go string is common when the corresponding field lives only in
// the catalogue, so null coalescing alone misses useful labels.
String _productValue(Map row, List<String> keys) {
  for (final key in keys) {
    final v = row[key];
    if (v is! String && v is! num) continue;
    final text = v.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

String _productCategoryCode(Map row) =>
    _productValue(row, const ['category_code', 'categoryCode']);
String _productCategoryName(Map row) =>
    _productValue(row, const ['category_name', 'categoryName', 'category']);
String _productLot(Map row) => _productValue(row, const [
  'lot_number',
  'lot_no',
  'batch_number',
  'lotNumber',
  'batchNumber',
  'lot',
]);

const _barcodeFields = [
  'barcode',
  'barCode',
  'bar_code',
  'variant_barcode',
  'variantBarcode',
];

// Warehouse QR labels contain the lot, the variant barcode or the REF
// printed on the package. A stock row must never inherit a sibling's REF.
const _labelFields = [
  'ref',
  'ref_number',
  'refNumber',
  'reference',
  'sku',
  'product_variant_code',
  'variant_code',
  'variantCode',
  'product_code',
  'code',
  'qr_code',
  'qrCode',
];

Iterable<Map> _labelVariants(Map row) sync* {
  final id = _productValue(row, const ['variant_id', 'variantId']);
  if (id.isEmpty) return;
  for (final v in [
    if (row['variant'] is Map) row['variant'] as Map,
    ..._searchVariants(row['variants']),
  ]) {
    if (_productValue(v, const ['variant_id', 'variantId', 'id']) != id)
      continue;
    if (const ['branch_id', 'warehouse_id'].any(
      (key) =>
          row[key] != null &&
          v[key] != null &&
          row[key].toString() != v[key].toString(),
    ))
      continue;
    yield v;
  }
}

const _englishNames = ['english_name', 'product_en_name', 'en_name', 'name_en'];
const _mongolianNames = [
  'product_mn_name',
  'mn_name',
  'mnName',
  'mongolian_name',
  'name_mn',
];
const _warehouses = ['warehouse_name', 'warehouseName', 'warehouse'];
const _sectionNames = [
  'section_name',
  'section_code',
  'section',
  'warehouse_section',
  'sectionName',
];
const _shelfLabels = [
  'shelf_label',
  'shelfLabel',
  'shelf_code',
  'shelf_number',
  'shelf_name',
  'location_code',
  'shelf',
];
const _displayNames = [
  'product_display_name',
  ..._mongolianNames,
  'product_name',
  'name',
  ..._englishNames,
];

class Product {
  final String name, detail;
  final String reference, lotNumber, barcode;
  final String categoryCode, categoryName;
  final String? imageUrl;
  final int price;
  final num quantity;
  final Map<String, dynamic> apiStock;

  String get englishName =>
      _productValue(apiStock, const [..._englishNames, 'product_name', 'name']);
  String get mongolianName => _productValue(apiStock, _mongolianNames);
  String get warehouseName => _productValue(apiStock, _warehouses);
  String get sectionName => _productValue(apiStock, _sectionNames);

  // The backend aggregates all shelf allocations on the actual stock ID.
  // Keep the associations, counts and any unassigned remainder intact.
  String get shelfLabel => _productValue(apiStock, _shelfLabels);

  String get locationLabel => [
    warehouseName,
    sectionName,
    shelfLabel,
  ].where((s) => s.isNotEmpty).join(' · ');
  // A missing flag leaves the register's VAT selection in control.
  bool get vatExempt {
    final exempt = apiStock['vat_exempt'] ?? apiStock['vatExempt'];
    final applies = apiStock['is_vat'] ?? apiStock['isVat'];
    return const {'true', '1'}.contains('$exempt'.trim().toLowerCase()) ||
        const {'false', '0'}.contains('$applies'.trim().toLowerCase());
  }

  Iterable<String> get labelCodes sync* {
    if (barcode.isNotEmpty) yield barcode;
    if (lotNumber.isNotEmpty) yield lotNumber;
    for (final row in [apiStock, ..._labelVariants(apiStock)]) {
      for (final key in _labelFields) {
        final value = row[key];
        if (value is! String && value is! num) continue;
        final code = value.toString().trim();
        if (code.isNotEmpty && code != '-' && code != '—') yield code;
      }
    }
  }

  String get searchText {
    final source = apiStock;
    return [
      name,
      detail,
      reference,
      barcode,
      lotNumber,
      categoryCode,
      categoryName,
      for (final key in _displayNames) source[key],
      warehouseName,
      sectionName,
      shelfLabel,
      for (final key in _labelFields) source[key],
      source['barCode'],
      // Nested variants may carry their own labels and scan codes.
      for (final variant in _searchVariants(source['variants']))
        for (final key in const [
          'variant_name',
          'variantName',
          'name',
          'size_name',
          'sizeName',
          'size',
          'sizeCode',
          'size_code',
          'color_name',
          'colorName',
          'color',
          'colorCode',
          'color_code',
          'unit_name',
          'unitName',
          'unit',
          'unitCode',
          'unit_code',
          'weight',
          ..._labelFields,
          'barcode',
          'barCode',
        ])
          if (variant[key] is String || variant[key] is num) variant[key],
      source['manufacturer_name'],
      source['supplier_name'],
      source['supplier_code'],
      source['partner_name'],
      source['barcode'],
      source['invoice_number'],
      source['lot_no'],
      source['batch_number'],
      source['note'],
      source['expiration_date'],
      source['size'],
      source['size_name'],
      source['color'],
      source['color_name'],
      source['unit'],
      source['unit_name'],
      source['unitOfMeasure'],
      source['unit_of_measure'],
      source['variant_size'],
      source['variant_name'],
      source['variantName'],
      source['lot_number'],
      source['serial_number'],
      source['serialNumber'],
      source['variant_color'],
      source['variant_unit'],
    ].whereType<Object>().join(' ').toLowerCase();
  }

  const Product(
    this.name,
    this.detail,
    this.price, {
    required this.reference,
    required this.lotNumber,
    required this.barcode,
    required this.quantity,
    this.categoryCode = '',
    this.categoryName = '',
    this.imageUrl,
    required this.apiStock,
  });

  factory Product.fromApi(Map<String, dynamic> stock) {
    final name = _productValue(stock, _displayNames);
    final categoryName = _productCategoryName(stock);
    final categoryCode = _productCategoryCode(stock);
    final size = (stock['size_name'] ?? '').toString();
    final unit = (stock['unit_name'] ?? '').toString();
    final warehouse = _productValue(stock, _warehouses);
    final detail = [
      categoryName,
      size,
      unit,
      warehouse,
    ].where((part) => part.trim().isNotEmpty).join(' · ');
    final quantity = num.tryParse('${stock['quantity']}') ?? 0;
    return Product(
      name.isEmpty ? 'Бараа' : name,
      detail.isEmpty ? 'Бараа' : detail,
      _asInt(stock['unit_price'] ?? stock['base_unit_price'] ?? stock['price']),
      reference:
          [
            stock['sku'],
            stock['product_code'],
            stock['code'],
          ].whereType<String>().where((v) => v.trim().isNotEmpty).firstOrNull ??
          '',
      lotNumber: _productLot(stock),
      barcode: _productValue(stock, _barcodeFields),
      quantity: quantity.isFinite ? quantity : 0,
      categoryCode: categoryCode,
      categoryName: categoryName,
      imageUrl: _productImageUrl(
        stock['images'] ??
            stock['image'] ??
            stock['image_path'] ??
            stock['main_image'],
      ),
      apiStock: stock,
    );
  }

  factory Product.fromCatalog(Map<String, dynamic> product) {
    final name = _productValue(product, _displayNames);
    final categoryName = _productCategoryName(product);
    final description = (product['description'] ?? '').toString();
    return Product(
      name.isEmpty ? 'Бараа' : name,
      description.trim().isEmpty
          ? (categoryName.isEmpty ? 'Энэ салбарт үлдэгдэлгүй' : categoryName)
          : description,
      0,
      reference: (product['code'] ?? product['sku'] ?? '').toString(),
      lotNumber: '',
      barcode: _productValue(product, _barcodeFields),
      quantity: 0,
      categoryCode: _productCategoryCode(product),
      categoryName: categoryName,
      imageUrl: _productImageUrl(
        product['images'] ??
            product['image'] ??
            product['image_path'] ??
            product['main_image'],
      ),
      apiStock: product,
    );
  }
}

String? _productImageUrl(dynamic value) {
  if (value is List) {
    for (final image in value) {
      final resolved = _productImageUrl(image);
      if (resolved != null) return resolved;
    }
    return null;
  }
  if (value is Map) {
    return _productImageUrl(
      value['url'] ??
          value['image_url'] ??
          value['imageUrl'] ??
          value['path'] ??
          value['image_path'] ??
          value['src'],
    );
  }
  final path = value?.toString().trim() ?? '';
  if (path.isEmpty) return null;
  if (path.startsWith('https://') || path.startsWith('http://')) return path;
  if (path.startsWith('//')) return 'https:$path';
  return Uri.parse('https://admin.oyudent.com').resolve(path).toString();
}

int _asInt(dynamic value) => value is num
    ? value.toInt()
    : int.tryParse('$value') ?? (double.tryParse('$value')?.round() ?? 0);

List<Map<String, dynamic>> _asMapList(
  dynamic value, {
  bool requiredList = false,
}) {
  if (value is List) {
    return value
        .whereType<Map>()
        .map(
          (item) => requiredList && item is Map<String, dynamic>
              ? item
              : Map<String, dynamic>.from(item),
        )
        .toList();
  }
  if (value is Map) {
    for (final key in ['items', 'data', 'rows']) {
      if (value.containsKey(key))
        return _asMapList(value[key], requiredList: requiredList);
    }
  }
  if (requiredList)
    throw const FormatException('Серверийн жагсаалт дутуу байна.');
  return <Map<String, dynamic>>[];
}

Map<String, dynamic> _decodeResponse(http.Response response) {
  try {
    final decoded = jsonDecode(response.body);
    return decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : {'data': decoded};
  } catch (_) {
    return {'message': response.body};
  }
}

String _apiMessage(Map<String, dynamic> body, int statusCode) {
  final errors = body['errors'];
  if (errors is List && errors.isNotEmpty) return errors.first.toString();
  return (body['message'] ??
          body['error'] ??
          'Системийн хүсэлт амжилтгүй ($statusCode)')
      .toString();
}

String _refName(Map<String, dynamic> value) =>
    (value['name'] ??
            value['mnName'] ??
            value['mn_name'] ??
            value['title'] ??
            value['code'] ??
            value['id'] ??
            'Сонголт')
        .toString();

String _formatInvoiceDate(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
}

Object? _orderInvoiceId(Map<String, dynamic> stock) =>
    stock['in_invoice_id'] == '00000000-0000-0000-0000-000000000000'
    ? ''
    : stock['in_invoice_id'];

bool _hasOrderIds(Map<String, dynamic> row) => [
  'product_id',
  'variant_id',
  'warehouse_id',
].every((field) => row[field]?.toString().trim().isNotEmpty == true);

// Search only reads the nested rows. Avoid copying each variant map once
// for every lot of the same catalogue product.
Iterable<Map> _searchVariants(dynamic value) {
  if (value is List) return value.whereType<Map>();
  if (value is Map) {
    for (final key in ['items', 'data', 'rows']) {
      if (value.containsKey(key)) return _searchVariants(value[key]);
    }
  }
  return const [];
}

final _termSeparator = RegExp(r'\s+');
List<String> _searchTerms(String text) => text
    .toLowerCase()
    .trim()
    .split(_termSeparator)
    .where((s) => s.isNotEmpty)
    .toList();

class _ProductGroup {
  _ProductGroup(this.lines);
  final List<Product> lines;
  Product get product => lines.first;
  bool get multiple => lines.length > 1;
  late final branchQuantity = lines.fold<num>(0, (sum, p) => sum + p.quantity);
  late final _search = List<String?>.filled(lines.length, null);

  bool _matchesLine(int index, List<String> terms) {
    final text = _search[index] ??= lines[index].searchText;
    for (final term in terms) {
      if (!text.contains(term)) return false;
    }
    return true;
  }

  bool matchesTerms(List<String> terms) {
    for (var i = 0; i < lines.length; i++) {
      // Match all terms on one stock line. Once a card qualifies, leave its
      // remaining lots unindexed until another query or the picker needs them.
      if (_matchesLine(i, terms)) return true;
    }
    return false;
  }

  List<Product> choices(String query) {
    final terms = _searchTerms(query);
    return terms.isEmpty
        ? lines
        : [
            for (var i = 0; i < lines.length; i++)
              if (_matchesLine(i, terms)) lines[i],
          ];
  }

  static Object variantKey(Product p) {
    final id = p.apiStock['variant_id']?.toString();
    return id == null || id.isEmpty ? p : id;
  }

  static Object warehouseKey(Product p) {
    final row = p.apiStock;
    final id = row['warehouse_id'] ?? row['warehouse_name'];
    return id == null ? p : (row['branch_id']?.toString(), id.toString());
  }

  late final String optionsLabel =
      '${lines.map(variantKey).toSet().length} хувилбар · ${lines.map(warehouseKey).toSet().length} агуулах';

  static List<_ProductGroup> byProduct(Iterable<Product> rows) =>
      groupRows(rows, (p) {
        final id = p.apiStock['product_id'] ?? p.apiStock['id'];
        return id == null || id.toString().isEmpty ? p : id.toString();
      }).values.map(_ProductGroup.new).toList();

  static Map<Object, List<Product>> groupRows(
    Iterable<Product> rows,
    Object Function(Product) key,
  ) {
    final grouped = <Object, List<Product>>{};
    for (final row in rows) {
      (grouped[key(row)] ??= []).add(row);
    }
    return grouped;
  }
}

String _stockLineKey(Map<String, dynamic> stock) => jsonEncode([
  for (final field in ['product_id', 'variant_id', 'warehouse_id'])
    stock[field]?.toString(),
  _orderInvoiceId(stock)?.toString() ?? '',
  if ((_orderInvoiceId(stock)?.toString() ?? '').isEmpty)
    (stock['lot_number'] ?? stock['lot_no'] ?? '').toString(),
  if (stock['lot_key'] is String) stock['lot_key'],
]);

/// One receipt can hold several lots of the same variant. Only those rows get
/// the lot in their key, so drafts and queued sales keep the keys they stored.
void _markReceiptLots(List<StockRow> rows) {
  final groups = <String, List<StockRow>>{};
  for (final row in rows) {
    if (row.containsKey('lot_key')) row.remove('lot_key');
    if ((_orderInvoiceId(row)?.toString() ?? '').isNotEmpty)
      (groups[_stockLineKey(row)] ??= []).add(row);
  }
  for (final group in groups.values) {
    final lots = group.map(_productLot).toSet();
    if (group.length < 2 || lots.length != group.length || lots.contains(''))
      continue;
    for (final row in group) {
      row['lot_key'] = _productLot(row);
    }
  }
}

/// The exact stock row to issue from. Rows without a receipt are virtual:
/// their ID is not a stock ID on the server.
String? _orderStockId(StockRow stock) =>
    (_orderInvoiceId(stock)?.toString() ?? '').isEmpty
    ? null
    : _SaleStockCheck.rowId(stock);

Map<String, String> _categoryDirectory(Iterable<StockRow> categories) {
  final byCode = <String, String>{};
  for (final c in categories) {
    final code = _productValue(c, const ['code', 'id']);
    final name = _productValue(c, const ['name', 'mn_name', 'additional']);
    if (code.isNotEmpty && name.isNotEmpty) byCode[code] = name;
  }
  return byCode;
}

// StockListItem in the admin API omits category_code from JSON. Resolve the
// category once by product ID against the catalogue in the same download.
void _fillCategory(
  StockRow result,
  Map<String, String> categories, {
  StockRow? stock,
  StockRow? catalog,
  Product? product,
}) {
  final row = stock ?? result;
  var code = _productCategoryCode(row);
  var name = _productCategoryName(row);
  if (catalog != null) {
    final key = _productCategoryCode(catalog);
    if (code.isEmpty) code = key;
    if (name.isEmpty && key == code) name = _productCategoryName(catalog);
  }
  if (product != null) {
    if (code.isEmpty) code = product.categoryCode;
    if (name.isEmpty && code == product.categoryCode)
      name = product.categoryName;
  }
  if (code.isNotEmpty) result['category_code'] = code;
  if (name.isEmpty) name = categories[code] ?? '';
  if (name.isNotEmpty) {
    result['category_name'] = name;
  } else if (catalog != null && stock != null) {
    // A stock-specific code must not inherit an unrelated catalogue label.
    result.remove('category_name');
  }
}

Product _cataloguedStock(
  StockRow stock,
  StockRow? catalog,
  Map<String, String> categories,
) {
  final merged = {...?catalog, ...stock};
  // Some branches send a blank barcode on the lot and the actual value
  // on its catalog variant. A sibling variant must never identify this lot.
  var code = _productValue(stock, _barcodeFields);
  if (code.isEmpty) {
    for (final v in _labelVariants(merged)) {
      code = _productValue(v, _barcodeFields);
      if (code.isNotEmpty) break;
    }
  }
  if (code.isEmpty && catalog != null)
    code = _productValue(catalog, _barcodeFields);
  if (code.isNotEmpty) merged['barcode'] = code;
  _fillCategory(merged, categories, stock: stock, catalog: catalog);
  return Product.fromApi(merged);
}

List<Product> _mergeWarehouseStock(
  List<Map<String, dynamic>> apiCatalog,
  List<Map<String, dynamic>> apiStockRows, {
  bool includeCatalogOnly = true,
  Iterable<StockRow> categories = const [],
}) {
  final directory = _categoryDirectory(categories);
  final catalogById = <String, Map<String, dynamic>>{};
  for (final item in apiCatalog) {
    final id = (item['id'] ?? item['product_id'] ?? '').toString();
    if (id.isNotEmpty) catalogById[id] = item;
  }
  final productsWithStock = <Product>[];
  final stockedIds = <String>{};
  for (final stock in apiStockRows) {
    final productId = (stock['product_id'] ?? stock['id'] ?? '').toString();
    final catalog = catalogById[productId];
    if (productId.isNotEmpty) stockedIds.add(productId);
    productsWithStock.add(_cataloguedStock(stock, catalog, directory));
  }
  if (!includeCatalogOnly) return productsWithStock;
  for (final catalog in apiCatalog) {
    final id = (catalog['id'] ?? catalog['product_id'] ?? '').toString();
    if (id.isEmpty || !stockedIds.contains(id)) {
      final row = {...catalog};
      _fillCategory(row, directory);
      productsWithStock.add(Product.fromCatalog(row));
    }
  }
  return productsWithStock;
}

/// Display metadata for outgoing invoice rows, scoped to the downloaded
/// register. A historical invoice line's id identifies the line, not a stock.
/// Never use the available quantity, matching expiry or the only remaining
/// batch as evidence of which lot was sold.
class ProductLookup {
  ProductLookup(
    Iterable<Product> products, {
    Iterable<StockRow> catalog = const [],
    Iterable<StockRow> categories = const [],
    this.branchId,
  }) : _categories = _categoryDirectory(categories) {
    for (final item in catalog) {
      final id = _productValue(item, const ['id', 'product_id']);
      if (id.isNotEmpty) _catalog[id] = item;
    }
    for (final p in products) {
      final row = p.apiStock;
      final id = _productValue(row, const ['product_id', 'productId']);
      if (id.isEmpty) {
        if (row['id'] != null && !row.containsKey('variant_id')) {
          _catalog.putIfAbsent(row['id'].toString(), () => row);
        }
        continue;
      }
      final branch = _productValue(row, const ['branch_id', 'branchId']);
      if (branchId != null && branch.isNotEmpty && branch != branchId) continue;
      (_products[id] ??= []).add(p);
      final stock = _SaleStockCheck.rowId(row);
      if (stock != null) _stock[stock] = _stock.containsKey(stock) ? null : p;
    }
  }

  final String? branchId;
  final Map<String, String> _categories;
  final _catalog = <String, StockRow>{};
  final _products = <String, List<Product>>{};
  final _stock = <String, Product?>{};

  /// A new stock download is authoritative, even for an empty shelf or lot.
  /// Join only the catalogue; do not reintroduce old allocations or prices.
  Product forStock(StockRow row) {
    final branch = _productValue(row, const ['branch_id', 'branchId']);
    if (branchId != null && branch.isNotEmpty && branch != branchId) {
      return Product.fromApi(row);
    }
    final id = _productValue(row, const ['product_id', 'productId']);
    return _cataloguedStock(row, _catalog[id], _categories);
  }

  Product resolve(Map row, {String? branchId}) {
    final result = Map<String, dynamic>.from(row);
    final lot = _readDispatchNote(row['note']).fields.lot ?? _productLot(row);
    if (lot.isNotEmpty) result['lot_number'] = lot;
    final branches = {
      this.branchId,
      branchId,
      _productValue(row, const ['branch_id', 'branchId']),
    }.whereType<String>().where((b) => b.isNotEmpty).toSet();
    if (branches.length > 1) return Product.fromApi(result);
    final branch = branches.firstOrNull;
    final sid = _productValue(row, const ['stock_id', 'stockRowId', 'stockId']);
    final selected = _stock[sid];
    var id = _productValue(row, const ['product_id', 'productId']);
    if (id.isEmpty && selected != null) {
      id = _productValue(selected.apiStock, const ['product_id', 'productId']);
    }
    final variant = _productValue(row, const [
      'variant_id',
      'product_variant_id',
      'variantId',
      'productVariantId',
    ]);
    final warehouse = _productValue(row, const ['warehouse_id', 'warehouseId']);
    final source = _productValue(row, const ['in_invoice_id', 'inInvoiceId']);
    final hasSource =
        source.isNotEmpty && source != '00000000-0000-0000-0000-000000000000';
    final candidates = (_products[id] ?? const <Product>[]).where((p) {
      final owner = _productValue(p.apiStock, const ['branch_id', 'branchId']);
      return branch == null || owner.isEmpty || branch == owner;
    });

    final master = _catalog[id];
    final product = candidates.firstOrNull;
    final mn = master == null ? '' : _productValue(master, _mongolianNames);
    final en = master == null
        ? ''
        : _productValue(master, const ['name', ..._englishNames]);
    final name = _productValue(row, const ['product_name', 'name']);
    final mnName = mn.isEmpty ? product?.mongolianName ?? '' : mn;
    final enName = en.isEmpty ? product?.englishName ?? '' : en;
    if (mnName.isNotEmpty && _productValue(row, _mongolianNames).isEmpty) {
      result['product_mn_name'] = mnName;
    }
    if (enName.isNotEmpty && _productValue(row, _englishNames).isEmpty) {
      result['english_name'] = enName;
    }
    // The sales API sends product_name in Mongolian where available.
    if (name.isNotEmpty &&
        _productValue(row, const ['product_display_name']).isEmpty) {
      result['product_display_name'] = name;
    }
    _fillCategory(result, _categories, catalog: master, product: product);

    if (sid.isNotEmpty ||
        (variant.isNotEmpty &&
            warehouse.isNotEmpty &&
            (lot.isNotEmpty || hasSource))) {
      final exact = candidates
          .where((p) {
            final stock = p.apiStock;
            return (sid.isEmpty || identical(p, selected)) &&
                (warehouse.isEmpty ||
                    warehouse == stock['warehouse_id']?.toString()) &&
                (variant.isEmpty ||
                    variant == stock['variant_id']?.toString()) &&
                (!hasSource || source == _orderInvoiceId(stock)?.toString()) &&
                (lot.isEmpty || p.lotNumber == lot);
          })
          .take(2)
          .toList();
      if (exact.length == 1) {
        final matched = exact.single;
        if (lot.isEmpty) result['lot_number'] = matched.lotNumber;
        if (_productValue(row, _warehouses).isEmpty)
          result['warehouse_name'] = matched.warehouseName;
        if (_productValue(row, _shelfLabels).isEmpty &&
            _productValue(row, _sectionNames).isEmpty) {
          result['section_name'] = matched.sectionName;
          result['shelf_label'] = matched.shelfLabel;
        }
      }
    }
    return Product.fromApi(result);
  }
}
