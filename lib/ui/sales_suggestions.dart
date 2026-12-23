part of '../main.dart';

String? _productId(Product p) => p.apiStock['product_id']?.toString();

List<({List<Product> choices, String reason, int score})> suggestedProducts(
  Iterable<Product> cart,
  Iterable<Product> stock,
  List<List<String>> baskets,
  DateTime today,
) {
  final selected = cart.map(_productId).whereType<String>().toSet();
  final bought = <String, int>{};
  for (final basket in baskets) {
    if (!basket.any(selected.contains)) continue;
    for (final id in basket.toSet()) bought[id] = (bought[id] ?? 0) + 1;
  }
  final interests = cart
      .map((p) => '${p.name} ${p.categoryName}'.toLowerCase())
      .join(' ');
  final rules = <String, String>{
    'zirconia|циркон': 'glaze|polish|өнгөл|глазур',
    'композит|composite': 'bond|adhesive|etch|бонд|хүчил',
    'impression|хэвний материал|silicone':
        'mixing tip|impression tray|хэвний халбага|холигч',
    '3d resin|printing resin|3д давирхай': 'filter|шүүлтүүр|cleaner',
  };
  final related = rules.entries
      .where((e) => RegExp(e.key).hasMatch(interests))
      .map((e) => RegExp(e.value))
      .toList();
  final available = stock.where((p) {
    if (!_hasOrderIds(p.apiStock) ||
        p.quantity <= 0 ||
        selected.contains(_productId(p)))
      return false;
    final expiry =
        p.apiStock['expiration_date']
            ?.toString()
            .split(RegExp(r'[T ]'))
            .first ??
        '';
    if (expiry.isEmpty || expiry.startsWith('0001-')) return true;
    final date = parseLoanDate(expiry);
    return date != null && !date.isBefore(today);
  });
  final result = <({List<Product> choices, String reason, int score})>[];
  for (final group in _ProductGroup.byProduct(available)) {
    final p = group.product;
    final name = '${p.name} ${p.categoryName}'.toLowerCase();
    final count = bought[_productId(p)] ?? 0;
    final rule = related.any((r) => r.hasMatch(name));
    if (count < 2 && !rule) continue;
    result.add((
      choices: group.lines,
      reason: count >= 2
          ? '$count удаа хамт борлуулсан'
          : 'Нэмэлт бараа · Ангиллаар',
      score: count * 10 + (rule ? 2 : 0),
    ));
  }
  result.sort((a, b) => b.score.compareTo(a.score));
  return result.take(12).toList();
}

extension _Suggestions on _PosShellState {
  File? get _basketFile => activeDraftUser == null || selectedBranchId == null
      ? null
      : _posFile('suggestions', [
          activeDraftUser!,
          selectedBranchId!,
        ], directory: widget.draftDirectory);
  List<List<String>> _pastBaskets() {
    try {
      final f = _basketFile;
      if (f == null || !f.existsSync()) return [];
      return (jsonDecode(f.readAsStringSync())['baskets'] as List)
          .map((b) => List<String>.from(b))
          .toList();
    } catch (_) {
      return [];
    }
  }

  void _rememberBasket() {
    try {
      final file = _basketFile;
      if (file == null) return;
      final ids = cart.keys
          .map((i) => _productId(products[i]))
          .whereType<String>()
          .toSet()
          .toList();
      if (ids.length < 2) return;
      _writeLocal(file, {
        'baskets': [ids, ..._pastBaskets().take(499)],
      });
    } catch (_) {
      /* Recommendation history must never interrupt a saved sale. */
    }
  }

  Future<void> _suggest() async {
    final picks = suggestedProducts(
      cart.keys.map((i) => products[i]),
      products,
      _pastBaskets(),
      loanToday(),
    );
    final choice = await showDialog<List<Product>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Хамт санал болгох бараа'),
        content: SizedBox(
          width: 460,
          child: picks.isEmpty
              ? const Text('Салбарт тохирох нэмэлт бараа алга.')
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Сагсанд нэмэхийн өмнө загвар, хэмжээ, нийцлийг шалгана уу.',
                        style: TextStyle(color: muted),
                      ),
                      for (final pick in picks)
                        ListTile(
                          title: Text(pick.choices.first.name),
                          subtitle: Text(
                            '${pick.reason} · ${pick.choices.length} сонголт',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.pop(ctx, pick.choices),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Хаах'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final product = await showDialog<Product>(
      context: context,
      builder: (_) => _StockOptions(group: _ProductGroup(choice), query: ''),
    );
    if (mounted && product != null && products.contains(product))
      _addToCart(product);
  }
}
