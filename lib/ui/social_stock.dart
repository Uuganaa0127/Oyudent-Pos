part of '../main.dart';

// Use exactly the orderable rows returned by the branch stock query. Never
// read customer, order, cost, lot or supplier details into the AI prompt.
List<SocialItem> socialStock(List<Product> products, DateTime now) {
  final day = now
      .toUtc()
      .add(const Duration(hours: 8))
      .toIso8601String()
      .substring(0, 10);
  final groups = <Object, List<Product>>{};
  for (final p in products) {
    final row = p.apiStock;
    if (!_hasOrderIds(row)) continue;
    final expiry = _lotExpiry(row);
    if (expiry.isNotEmpty &&
        (_normalizedExpiry(expiry) == null ||
            expiry.compareTo(day.substring(0, expiry.length)) < 0))
      continue;
    final key = (row['product_id'].toString(), row['variant_id'].toString());
    (groups[key] ??= []).add(p);
  }
  return groups.values.map((lots) {
    final first = lots.first;
    final row = first.apiStock;
    String fields(Iterable<Object?> values, String separator) => values
        .where((v) => v is String || v is num)
        .map((v) => v.toString().trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .join(separator);
    final variant = fields([
      row['variant_name'] ?? row['variantName'],
      row['color_name'] ?? row['variant_color'] ?? row['color'],
      row['size_name'] ?? row['variant_size'] ?? row['size'],
      row['weight'],
      row['unit_name'] ?? row['variant_unit'],
    ], ' · ');
    final prices = lots
        .where((p) => p.quantity > 0)
        .map((p) => p.price)
        .toSet();
    final sku =
        [
              row['variant_code'],
              row['variantCode'],
              first.reference,
              first.barcode,
            ]
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .firstOrNull;
    final group = (row['comparison_group'] ?? row['alternative_group'] ?? '')
        .toString()
        .trim();
    final name = first.name.toLowerCase();
    // Allow comparisons within explicit groups or a narrow product type.
    // An entire category (e.g. restorative) is never a comparison group.
    final kind = group.isNotEmpty
        ? 'api:$group'
        : RegExp(
            r'\b(flowable composite|filtek flowable|estelite flow quick)\b|урсамтгай композит',
          ).hasMatch(name)
        ? 'flowable'
        : RegExp(r'\bnitrile gloves?\b|нитрил бээлий').hasMatch(name)
        ? 'nitrile'
        : '';
    return SocialItem(
      photoKey: jsonEncode([
        row['product_id'].toString(),
        row['variant_id'].toString(),
      ]),
      imageUrl: first.imageUrl,
      barcodes: lots
          .map((p) => p.barcode.trim())
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList(),
      name: first.name,
      sku: sku ?? '',
      barcode: first.barcode,
      variant: variant,
      category: first.categoryName,
      scanLabels: lots.expand((lot) => lot.labelCodes).toSet().toList(),
      aliases: fields([
        first.reference,
        for (final key in [
          'product_name',
          'product_mn_name',
          'mn_name',
          'mnName',
          'english_name',
          'en_name',
          'name_en',
          'ref_number',
          'refNumber',
          'product_code',
        ])
          row[key],
      ], '|'),
      comparisonGroup: variant.isEmpty ? '' : kind,
      stock: lots
          .fold<num>(0, (total, p) => total + p.quantity)
          .clamp(0, double.infinity),
      price: prices.length == 1 ? prices.single : 0,
    );
  }).toList();
}
