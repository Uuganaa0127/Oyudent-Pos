part of '../main.dart';

class Product {
  final String name, detail;
  final String reference, lotNumber, barcode;
  final String categoryCode, categoryName;
  final String? imageUrl;
  final int price;
  final num quantity;
  final Map<String, dynamic> apiStock;
  // A missing flag leaves the register's VAT selection in control.
  bool get vatExempt {
    final exempt = apiStock['vat_exempt'] ?? apiStock['vatExempt'];
    final applies = apiStock['is_vat'] ?? apiStock['isVat'];
    return const {'true', '1'}.contains('$exempt'.trim().toLowerCase()) ||
        const {'false', '0'}.contains('$applies'.trim().toLowerCase());
  }

  String get searchText {
    final source = apiStock;
    return [
      name,
      detail,
      reference,
      barcode,
      lotNumber,
      categoryName,
      source['name'],
      source['product_name'],
      source['product_display_name'],
      source['product_mn_name'],
      source['mn_name'],
      source['mnName'],
      source['english_name'],
      source['en_name'],
      source['name_en'],
      source['sku'],
      source['code'],
      source['refNumber'],
      source['ref_number'],
      source['reference'],
      source['barCode'],
      source['product_code'],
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
          'sku',
          'barcode',
          'barCode',
        ])
          if (variant[key] is String || variant[key] is num) variant[key],
      source['manufacturer_name'],
      source['supplier_name'],
      source['supplier_code'],
      source['partner_name'],
      source['barcode'],
      source['warehouse_name'],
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
      source['variant_code'],
      source['variantCode'],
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
    final name =
        (stock['product_display_name'] ??
                stock['product_name'] ??
                stock['product_mn_name'] ??
                stock['name'] ??
                stock['mn_name'] ??
                'Бараа')
            .toString();
    final categoryName = (stock['category_name'] ?? stock['category'] ?? '')
        .toString();
    final categoryCode = (stock['category_code'] ?? stock['categoryCode'] ?? '')
        .toString();
    final size = (stock['size_name'] ?? '').toString();
    final unit = (stock['unit_name'] ?? '').toString();
    final warehouse = (stock['warehouse_name'] ?? '').toString();
    final detail = [
      categoryName,
      size,
      unit,
      warehouse,
    ].where((part) => part.trim().isNotEmpty).join(' · ');
    final quantity = num.tryParse('${stock['quantity']}') ?? 0;
    return Product(
      name,
      detail.isEmpty ? 'Бараа' : detail,
      _asInt(stock['unit_price'] ?? stock['base_unit_price'] ?? stock['price']),
      reference:
          [
            stock['sku'],
            stock['product_code'],
            stock['code'],
          ].whereType<String>().where((v) => v.trim().isNotEmpty).firstOrNull ??
          '',
      lotNumber:
          (stock['lot_number'] ??
                  stock['lot_no'] ??
                  stock['batch_number'] ??
                  stock['expiration_date'] ??
                  '')
              .toString(),
      barcode: (stock['barcode'] ?? stock['barCode'] ?? stock['bar_code'] ?? '')
          .toString(),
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
    final name =
        (product['name'] ??
                product['mn_name'] ??
                product['product_display_name'] ??
                'Бараа')
            .toString();
    final categoryName = (product['category_name'] ?? '').toString();
    final description = (product['description'] ?? '').toString();
    return Product(
      name,
      description.trim().isEmpty
          ? (categoryName.isEmpty ? 'Энэ салбарт үлдэгдэлгүй' : categoryName)
          : description,
      0,
      reference: (product['code'] ?? product['sku'] ?? '').toString(),
      lotNumber: '',
      barcode: (product['barcode'] ?? '').toString(),
      quantity: 0,
      categoryCode: (product['category_code'] ?? '').toString(),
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
]);

List<Product> _mergeWarehouseStock(
  List<Map<String, dynamic>> apiCatalog,
  List<Map<String, dynamic>> apiStockRows, {
  bool includeCatalogOnly = true,
}) {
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
    productsWithStock.add(Product.fromApi({...?catalog, ...stock}));
  }
  if (!includeCatalogOnly) return productsWithStock;
  for (final catalog in apiCatalog) {
    final id = (catalog['id'] ?? catalog['product_id'] ?? '').toString();
    if (id.isEmpty || !stockedIds.contains(id)) {
      productsWithStock.add(Product.fromCatalog(catalog));
    }
  }
  return productsWithStock;
}
