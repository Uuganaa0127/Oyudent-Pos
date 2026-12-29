typedef StockRow = Map<String, dynamic>;

/// Resolve the branch from the directory, not from the buyer or a previous
/// sale. Warehouse IDs remain the opaque IDs supplied by the inventory API.
enum SalesWarehouse {
  riverGarden('River Garden'),
  oimon('Oimon');

  const SalesWarehouse(this.label);
  final String label;

  static SalesWarehouse? forBranch(StockRow? branch) {
    if (branch == null) return null;
    for (final raw in [
      branch['name'],
      branch['branch_name'],
      branch['branchName'],
      branch['mnName'],
      branch['mn_name'],
      branch['code'],
      branch['company_name'],
      branch['companyName'],
      if (branch['company'] is Map) branch['company']['name'],
    ]) {
      final words = _normalize(raw).split(' ');
      if (words.any(
        const {
          'centech',
          'сэнтех',
          'сентех',
          'сентеч',
          'сэнтеч',
          'центех',
          'сентек',
          'сэнтек',
          'центеч',
        }.contains,
      )) {
        return riverGarden;
      }
      if (words.any(const {'oyudent', 'оюудент', 'оюдент'}.contains)) {
        return oimon;
      }
    }
    return null;
  }

  static String _normalize(Object? value) => (value ?? '')
      .toString()
      .toLowerCase()
      .replaceAll('и\u0306', 'й')
      .replaceAll(RegExp(r'[^a-zа-яёөү0-9]+'), ' ')
      .trim();

  bool matches(Object? name) {
    final normalized = _normalize(name);
    return switch (this) {
      riverGarden => RegExp(
        r'(^| )(river ?garden|рив[еэ]р ?г[аэ]рд[еэа]н)( |$)',
      ).hasMatch(normalized),
      oimon => RegExp(
        r'(^| )(oimon|oymon|оймон|оимон|ой мон|ои мон)( |$)',
      ).hasMatch(normalized),
    };
  }

  static String _id(StockRow row) =>
      (row['warehouse_id'] ??
              row['warehouseId'] ??
              (row['warehouse'] is Map ? row['warehouse']['id'] : null) ??
              '')
          .toString()
          .trim();

  static String _name(StockRow row) =>
      [
            row['warehouse_name'],
            row['warehouseName'],
            row['warehouse_mn_name'],
            if (row['warehouse'] is Map) ...[
              row['warehouse']['name'],
              row['warehouse']['mn_name'],
            ] else
              row['warehouse'],
          ]
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .firstOrNull ??
      '';

  /// Prefer a stock row's explicit location. Recover missing labels from
  /// matching warehouse IDs only, never by list order or the available count.
  Future<List<StockRow>> select(
    String branch,
    List<StockRow> rows,
    Future<List<StockRow>> Function() directory,
  ) async {
    bool eligible(StockRow row) {
      final owner = (row['branch_id'] ?? row['branchId'])?.toString();
      return owner == null || owner.isEmpty || owner == branch;
    }

    final stock = rows.where(eligible).where((r) => _id(r).isNotEmpty).toList();
    final found = <String>{};
    final other = <String>{};
    for (final r in stock) {
      final name = _name(r);
      if (name.isNotEmpty) (matches(name) ? found : other).add(_id(r));
    }
    if (stock.any(
      (r) =>
          _name(r).isEmpty &&
          !found.contains(_id(r)) &&
          !other.contains(_id(r)),
    )) {
      for (final ref in (await directory()).where(eligible)) {
        final id =
            // The Go warehouse/ref/list response exposes the UUID as code.
            (ref['id'] ??
                    ref['warehouse_id'] ??
                    ref['warehouseId'] ??
                    ref['code'] ??
                    '')
                .toString()
                .trim();
        if (id.isEmpty) continue;
        final names = [
          ref['name'],
          ref['mnName'],
          ref['mn_name'],
          _name(ref),
          ref['code'],
        ];
        if (names.any(matches)) {
          found.add(id);
        } else if (names.any((n) => _normalize(n).isNotEmpty)) {
          other.add(id);
        }
      }
    }
    found.removeAll(other);
    return [
      for (final r in stock)
        if (found.contains(_id(r)))
          {
            ...r,
            'warehouse_id': r['warehouse_id'] ?? r['warehouseId'] ?? _id(r),
            'warehouse_name': _name(r).isEmpty ? label : _name(r),
          },
    ];
  }
}
