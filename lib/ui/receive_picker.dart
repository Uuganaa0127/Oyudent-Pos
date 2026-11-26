part of '../main.dart';

typedef _ReceiveChoice = ({
  Map<String, dynamic> product,
  Map<String, dynamic> variant,
  int quantity,
});

class _ReceivePicker extends StatefulWidget {
  const _ReceivePicker(this.products, this.variants);
  final List<Map<String, dynamic>> products, variants;
  @override
  State<_ReceivePicker> createState() => _ReceivePickerState();
}

class _ReceivePickerState extends State<_ReceivePicker> {
  final input = TextEditingController(), focus = FocusNode();
  final basket = <String, _ReceiveChoice>{};
  late final byProduct = {
    for (final p in widget.products) (p['id'] ?? p['code']).toString(): p,
  };
  late final entries = widget.variants
      .where(
        (v) =>
            v['id'] != null &&
            byProduct.containsKey(v['product_id'].toString()),
      )
      .toList();
  String query = '', message = '';
  String label(Map row) => [
    byProduct[row['product_id'].toString()]?['mn_name'] ??
        byProduct[row['product_id'].toString()]?['name'],
    row['sku'],
    row['barcode'] ?? row['barCode'],
    row['size_name'],
    row['color_name'],
    row['unit_name'],
  ].where((e) => e != null && e.toString().isNotEmpty).join(' · ');
  String keyOf(Map row) => jsonEncode([row['product_id'], row['id']]);
  void add(Map<String, dynamic> row) {
    final key = keyOf(row), product = byProduct[row['product_id'].toString()]!;
    setState(() {
      final count = (basket[key]?.quantity ?? 0) + 1;
      basket[key] = (product: product, variant: row, quantity: count);
      message = '${label(row)} × $count';
      query = '';
      input.clear();
    });
    focus.requestFocus();
  }

  void submit(String text) {
    final q = text.trim().toLowerCase();
    if (q.isEmpty) return;
    final hits = entries
        .where(
          (r) => [
            r['barcode'],
            r['barCode'],
            r['sku'],
          ].any((v) => v?.toString().trim().toLowerCase() == q),
        )
        .toList();
    if (hits.length == 1) {
      add(hits.single);
      return;
    }
    setState(
      () => message = hits.isEmpty
          ? 'Жагсаалтаас барааг сонгоно уу.'
          : 'Ижил кодтой хувилбараас сонгоно уу.',
    );
    input.selection = TextSelection(
      baseOffset: 0,
      extentOffset: input.text.length,
    );
    focus.requestFocus();
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = entries
        .where((v) => label(v).toLowerCase().contains(query))
        .toList();
    return AlertDialog(
      title: const Text('Орлогын бараа сонгох'),
      content: SizedBox(
        width: 600,
        height: 430,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              focusNode: focus,
              controller: input,
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
              onSubmitted: submit,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.qr_code_scanner),
                labelText: 'Нэр, SKU эсвэл баркод',
              ),
            ),
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(message),
              ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('Тохирох бараа олдсонгүй.'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final row = rows[i],
                            qty = basket[keyOf(row)]?.quantity ?? 0;
                        return ListTile(
                          title: Text(label(row)),
                          onTap: () => add(row),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (qty > 0)
                                IconButton(
                                  icon: const Icon(Icons.remove),
                                  onPressed: () => setState(() {
                                    final key = keyOf(row), item = basket[key]!;
                                    if (qty == 1) {
                                      basket.remove(key);
                                    } else {
                                      basket[key] = (
                                        product: item.product,
                                        variant: item.variant,
                                        quantity: qty - 1,
                                      );
                                    }
                                    message = '';
                                  }),
                                ),
                              Text('× $qty'),
                              const Icon(Icons.add),
                            ],
                          ),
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
          child: const Text('Болих'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.add),
          onPressed: basket.isEmpty
              ? null
              : () => Navigator.pop(context, basket.values.toList()),
          label: Text(
            'Нэмэх · ${basket.values.fold<int>(0, (sum, x) => sum + x.quantity)} ш',
          ),
        ),
      ],
    );
  }
}
