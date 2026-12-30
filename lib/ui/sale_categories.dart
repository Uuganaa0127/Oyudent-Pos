part of '../main.dart';

/// Owned by a single stock snapshot. Replacing the product list or category
/// directory invalidates every derived list together, including search hits.
class _SaleIndex {
  _SaleIndex(this.products, this.apiCategories, this.lowStockThreshold);
  final List<Product> products;
  final List<StockRow> apiCategories;
  final int lowStockThreshold;
  ProductLookup? _lookup;
  List<StockRow>? _catalog;
  ProductLookup lookup(List<StockRow> catalog, String? branch) {
    if (!identical(catalog, _catalog) || _lookup?.branchId != branch) {
      _catalog = catalog;
      _lookup = null;
    }
    return _lookup ??= ProductLookup(
      products,
      catalog: catalog,
      categories: apiCategories,
      branchId: branch,
    );
  }

  late final _groups = _ProductGroup.byProduct(products);
  late final lowStock = _groups
      .where((g) => g.branchQuantity <= lowStockThreshold)
      .toList();
  late final options = _categoryOptions();

  // A scanner supplies an exact code. Keep leading zeros and every lot
  // with that code, then check current cart quantities at scan time.
  late final _byLabel = _labelIndex();
  List<int>? matchBarcode(String code) {
    if (code.isEmpty || _shelfScan(code)) return null;
    final exact = _byLabel[code];
    if (exact != null) return exact;
    // A UPC-A and an EAN-13 with one extra leading zero encode the same
    // bars. Never strip other zeros or reinterpret arbitrary numeric IDs.
    if (!RegExp(r'^0?[0-9]{12}$').hasMatch(code)) return null;
    final upc = code.length == 12 ? code : code.substring(1);
    var checksum = 0;
    for (var i = 0; i < upc.length; i++) {
      checksum += (upc.codeUnitAt(i) - 48) * (i.isEven ? 3 : 1);
    }
    if (checksum % 10 != 0) return null;
    final equivalent = code.length == 12 ? '0$code' : upc;
    // UPC aliases apply to barcodes only, never to a numeric lot or REF.
    final matches = _byLabel[equivalent]
        ?.where((i) => products[i].barcode.trim() == equivalent)
        .toList();
    return matches == null || matches.isEmpty ? null : matches;
  }

  Map<String, List<int>> _labelIndex() {
    final positions = <String, List<int>>{};
    for (final (index, product) in products.indexed) {
      for (final code in product.labelCodes.toSet()) {
        (positions[code] ??= []).add(index);
      }
    }
    return positions;
  }

  List<MapEntry<String, String>> _categoryOptions() {
    final options = <MapEntry<String, String>>[];
    for (final category in apiCategories) {
      final code = (category['code'] ?? category['id'] ?? '').toString();
      final name =
          (category['name'] ??
                  category['mn_name'] ??
                  category['additional'] ??
                  '')
              .toString();
      if (name.trim().isNotEmpty)
        options.add(MapEntry(code.isEmpty ? name : code, name));
    }
    if (options.isEmpty) {
      final seen = <String>{};
      for (final product in products) {
        final name = product.categoryName.trim();
        if (name.isNotEmpty &&
            seen.add(
              product.categoryCode.isEmpty ? name : product.categoryCode,
            )) {
          options.add(
            MapEntry(
              product.categoryCode.isEmpty ? name : product.categoryCode,
              name,
            ),
          );
        }
      }
    }
    return [const MapEntry('Бүх бараа', 'Бүх бараа'), ...options];
  }

  // Some stock responses carry only names, even when the directory has codes.
  late final _byName = {
    for (final entry in Map<String, String>.fromEntries(options).entries)
      entry.value.trim().toLowerCase(): entry.key,
  };

  String _categoryId(Product product) {
    if (product.categoryCode.isNotEmpty) return product.categoryCode;
    final name = product.categoryName.trim();
    return _byName[name.toLowerCase()] ?? name;
  }

  Map<String, List<_ProductGroup>> _byCategory(List<_ProductGroup> groups) {
    final buckets = {_SaleCatalog.all: groups};
    for (final group in groups) {
      final id = _categoryId(group.product);
      if (id != _SaleCatalog.all) (buckets[id] ??= []).add(group);
    }
    return buckets;
  }

  late final _unfiltered = _byCategory(_groups);
  late final _labels = _categoryLabels();

  Map<String, String> _categoryLabels() {
    final labels = Map<String, String>.fromEntries(options);
    labels.removeWhere((id, _) => !_unfiltered.containsKey(id));
    for (final entry in _unfiltered.entries) {
      // Keep categories that have not yet reached the directory.
      labels.putIfAbsent(entry.key, () {
        final name = entry.value.first.product.categoryName.trim();
        return name.isEmpty ? entry.key : name;
      });
    }
    // Only offer "Uncategorized" when it narrows down this branch's stock.
    if (labels.length == 2) labels.remove('');
    return labels;
  }

  // Hold two result sets at most. Clearing the search or changing category,
  // cart or VAT never rescans the warehouse.
  late Map<String, List<_ProductGroup>> _matches = _unfiltered;
  String _query = '';

  _SaleCatalog filter(String query, String selected) {
    final normalized = query.trim().toLowerCase();
    if (_query != normalized) {
      if (normalized.isEmpty) {
        _matches = _unfiltered;
      } else {
        // Appending text can only narrow the matches, including multi-word
        // searches. Backspacing and replacements restart from the full list.
        final candidates = normalized.startsWith(_query)
            ? _matches[_SaleCatalog.all]!
            : _groups;
        final terms = _searchTerms(normalized);
        _matches = _byCategory([
          for (final group in candidates)
            if (group.matchesTerms(terms)) group,
        ]);
      }
      _query = normalized;
    }
    return _SaleCatalog(selected, _labels, _matches);
  }
}

class _SaleCatalog {
  static const all = 'Бүх бараа';
  const _SaleCatalog(this.selected, this.labels, this._matches);
  final String selected;
  final Map<String, String> labels;
  final Map<String, List<_ProductGroup>> _matches;
  List<_ProductGroup> get visible => _matches[selected] ?? const [];
  int count(String id) => _matches[id]?.length ?? 0;
}

class _SaleCategories extends StatelessWidget {
  const _SaleCategories({
    required this.catalog,
    required this.translate,
    required this.onChanged,
  });

  final _SaleCatalog catalog;
  final String Function(String, String) translate;
  final ValueChanged<String> onChanged;

  String label(String id) => switch (id) {
    _SaleCatalog.all => translate('Бүх бараа', 'All items'),
    '' => translate('Ангилалгүй', 'Uncategorized'),
    _ => catalog.labels[id] ?? id,
  };

  String count(String id) {
    final n = catalog.count(id);
    return translate('$n бараа', n == 1 ? '1 product' : '$n products');
  }

  Widget _option(BuildContext context, String id) {
    final active = id == catalog.selected;
    final showCode = id.isNotEmpty && id != _SaleCatalog.all && id != label(id);
    return ListTile(
      selected: active,
      selectedTileColor: activeSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(label(id)),
      subtitle: showCode ? Text(id) : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(count(id)),
          if (active) const Icon(Icons.check_rounded, color: green),
        ],
      ),
      onTap: () => Navigator.pop(context, id),
    );
  }

  Future<void> browse(BuildContext context) async {
    var query = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final ids = catalog.labels.keys
              .where(
                (id) =>
                    label(id).toLowerCase().contains(query) ||
                    id.toLowerCase().contains(query),
              )
              .toList();
          return AlertDialog(
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    translate('Барааны ангилал', 'Product categories'),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: translate('Хаах', 'Close'),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            insetPadding: const EdgeInsets.all(16),
            content: SizedBox(
              width: 460,
              height: 410,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: translate(
                        'Ангиллын нэр эсвэл код',
                        'Category name or code',
                      ),
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (s) =>
                        update(() => query = s.trim().toLowerCase()),
                    onSubmitted: (s) {
                      if (ids.isEmpty) return;
                      final match = ids.firstWhere(
                        (id) =>
                            id.toLowerCase() == query ||
                            label(id).toLowerCase() == query,
                        orElse: () => ids.first,
                      );
                      Navigator.pop(context, match);
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ids.isEmpty
                        ? Center(
                            child: Text(
                              translate(
                                'Ангилал олдсонгүй',
                                'No matching category',
                              ),
                            ),
                          )
                        : ListView.builder(
                            key: ValueKey(query),
                            itemCount: ids.length,
                            itemBuilder: (context, i) =>
                                _option(context, ids[i]),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (context.mounted && result != null) onChanged(result);
  }

  Widget _badge(String id, bool active) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    constraints: BoxConstraints(maxWidth: active ? 100 : 48),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(5),
      color: active ? Colors.white.withValues(alpha: .18) : deepSpaceMid,
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        active ? count(id) : '${catalog.count(id)}',
        style: TextStyle(
          color: active ? Colors.white : muted,
          fontSize: 12,
          fontFeatures: _figures,
        ),
      ),
    ),
  );

  Widget _tab(String id) {
    final active = id == catalog.selected;
    final clear = active && id != _SaleCatalog.all;
    final radius = BorderRadius.circular(9);
    return Flexible(
      flex: active ? 14 : 10,
      child: Semantics(
        selected: active,
        button: true,
        child: Tooltip(
          message: clear
              ? translate(
                  '${label(id)} · Шүүлтүүр арилгах',
                  '${label(id)} · Clear filter',
                )
              : label(id),
          child: Material(
            color: active ? green : panelColor,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: active ? green : lineColor),
            ),
            child: InkWell(
              borderRadius: radius,
              onTap: () => onChanged(clear ? _SaleCatalog.all : id),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (active) ...[
                      Icon(
                        clear ? Icons.close_rounded : Icons.apps_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        label(id),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? Colors.white : ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    _badge(id, active),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Keep the selection and a one-tap reset in view at any register width.
      final wide = constraints.maxWidth >= 620;
      final room = constraints.maxWidth - (wide ? 124 : 52);
      final slots = math.max<int>(1, 1 + ((room - 197) / 145).floor());
      final quick = catalog.labels.keys.take(slots).toList();
      if (!quick.contains(catalog.selected)) quick.last = catalog.selected;
      final title = translate('Ангилал сонгох', 'Select category');
      return Row(
        children: [
          Expanded(
            child: Row(
              children: [
                for (final id in quick) ...[
                  if (id != quick.first) const SizedBox(width: 6),
                  _tab(id),
                ],
              ],
            ),
          ),
          if (catalog.labels.length > 1)
            if (wide)
              Tooltip(
                message: title,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () => browse(context),
                  icon: const Icon(Icons.manage_search_rounded, size: 20),
                  label: Text(translate('Ангилал', 'Browse')),
                ),
              )
            else
              IconButton(
                onPressed: () => browse(context),
                tooltip: title,
                icon: const Icon(Icons.manage_search_rounded, color: green),
              ),
        ],
      );
    },
  );
}
