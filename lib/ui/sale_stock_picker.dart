part of '../main.dart';

/// Checkout and returned-order edits use the same branch and lot rules.
Future<List<StockRow>> _saleStock(
  OyudentApi api,
  String branch,
  SalesWarehouse? location,
) async {
  final response = await api.get(
    '/order/get-available-stocks?branch_id=${Uri.encodeQueryComponent(branch)}',
  );
  final rows = _asMapList(response, requiredList: true)
      .where(
        (r) => r['branch_id'] == null || r['branch_id'].toString() == branch,
      )
      .toList();
  _markReceiptLots(rows);
  if (location == null) return rows;
  return location.select(branch, rows, () async {
    try {
      return _asMapList(
        await api.get('/warehouse/ref/list'),
        requiredList: true,
      );
    } on Exception {
      // Only already labelled rows can be matched when the directory is down.
      return <StockRow>[];
    }
  });
}

/// Select a sale line from the order's stock. Zero-stock variants can still
/// be ordered. Each choice preserves its original lot and inventory IDs.
class _SaleStockPicker extends StatefulWidget {
  const _SaleStockPicker(this.stocks, {this.lookup});
  final List<StockRow> stocks;
  final ProductLookup? lookup;
  @override
  State<_SaleStockPicker> createState() => _SaleStockPickerState();
}

class _SaleStockPickerState extends State<_SaleStockPicker> {
  String query = '', maker = '';
  late final products = widget.stocks
      .where(_hasOrderIds)
      .map((row) => widget.lookup?.forStock(row) ?? Product.fromApi(row))
      .toList();

  String normalize(String value) => value
      .toLowerCase()
      .replaceAll('besmile', 'bsm')
      .replaceAll('циркон', 'zirconia')
      .replaceAll('0m', 'om')
      .trim();

  Future<void> select(_ProductGroup group) async {
    final choice = group.multiple
        ? await showDialog<Product>(
            context: context,
            builder: (_) => _StockOptions(group: group, query: ''),
          )
        : group.product;
    if (mounted && choice != null) Navigator.pop(context, choice.apiStock);
  }

  @override
  Widget build(BuildContext context) {
    final words = _searchTerms(normalize(query));
    final manufacturer = normalize(maker);
    final groups = _ProductGroup.byProduct(
      products.where((product) {
        final row = product.apiStock;
        if (manufacturer.isNotEmpty &&
            !['supplier_name', 'manufacturer_name', 'partner_name'].any(
              (key) =>
                  normalize(row[key]?.toString() ?? '').contains(manufacturer),
            ))
          return false;
        return words.isEmpty ||
            words.every(normalize(product.searchText).contains);
      }),
    );
    return AlertDialog(
      title: const Text('Захиалгад бараа нэмэх'),
      content: SizedBox(
        width: 680,
        height: 480,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(labelText: 'Үйлдвэрлэгч'),
              onChanged: (s) => setState(() => maker = s),
            ),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Барааны нэр, лавлах дугаар, хэмжээ эсвэл өнгө',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (s) => setState(() => query = s),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: groups.isEmpty
                  ? const Center(child: Text('Тохирох бараа олдсонгүй.'))
                  : ListView.builder(
                      itemCount: groups.length,
                      itemBuilder: (_, i) {
                        final group = groups[i];
                        return ListTile(
                          title: Text(group.product.name),
                          subtitle: Text(
                            _productSummary([
                              group.product.secondName,
                              if (group.multiple) group.product.categoryLabel,
                              group.multiple
                                  ? group.optionsLabel
                                  : _optionDescription(group.product),
                            ]),
                          ),
                          trailing: Text(
                            'Үлдэгдэл: ${_stockText(group.branchQuantity)}',
                          ),
                          onTap: () => select(group),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Хаах'),
        ),
      ],
    );
  }
}
