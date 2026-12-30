part of '../main.dart';

class _BranchStock {
  const _BranchStock(
    this.branch,
    this.label,
    this.products,
    this.date, {
    this.notice,
  });
  final String branch, label;
  final List<Product> products;
  final DateTime? date;
  final String? notice;
}

extension _CompareStock on _PosShellState {
  File _comparisonFile(String account, String branch) => _posFile(
    'warehouse-view',
    [account, branch],
    directory: widget.draftDirectory,
  );

  Future<_BranchStock> _readComparison(
    StockRow b, {
    required bool update,
  }) async {
    final id = '${b['id']}', account = activeDraftUser!;
    final location = SalesWarehouse.forBranch(b);
    final label = location?.label ?? _refName(b);
    final dir = widget.draftDirectory, token = apiToken;
    final file = _comparisonFile(account, id);
    bool current() =>
        mounted &&
        _sessionValid &&
        activeDraftUser == account &&
        apiToken == token &&
        apiBranches.any((other) => other['id'].toString() == id);
    _BranchStock unknown(String reason) =>
        _BranchStock(id, label, const [], null, notice: reason);
    _BranchStock build(List<StockRow> stock, DateTime time, {String? note}) {
      final snap = _SaleSnapshot(
        account: account,
        branch: id,
        downloaded: time,
        branches: apiBranches,
        companies: const [],
        categories: apiCategories,
        catalog: apiCatalog,
        stock: stock,
      );
      return _BranchStock(
        id,
        label,
        snap.available(_queue(account, id).read()),
        time,
        notice: note,
      );
    }

    var failed = false;
    if (update && !_offline) {
      try {
        final stock = await _saleStock(_api, id, location);
        if (!current() || _offline) return unknown('Салбар өөрчлөгдсөн.');
        final now = DateTime.now();
        final result = build(stock, now);
        try {
          _writeLocal(file, {
            'user': account,
            'branch': id,
            'warehouse': label,
            'when': now.toUtc().toIso8601String(),
            'stock': stock,
          });
        } on FileSystemException {
          return _BranchStock(
            id,
            label,
            result.products,
            now,
            notice: 'Хуулбар хадгалагдаагүй.',
          );
        }
        return result;
      } on OyudentApiException catch (e) {
        if (e.status == 401 || e.status == 403) {
          if (current()) _writeLocal(file, {'denied': true});
          return unknown('Хандах эрхгүй.');
        }
        failed = true;
      } on Exception {
        failed = true;
      }
    }
    if (!current()) return unknown('Салбар өөрчлөгдсөн.');
    try {
      final local = _SaleSnapshot.file(account, id, dir);
      final lateCopy = file.existsSync()
          ? jsonDecode(file.readAsStringSync())
          : null;
      final cached = local.existsSync()
          ? _SaleSnapshot.read(account, id, dir)
          : null;
      final notice = failed
          ? 'Татаж чадсангүй · Хадгалсан мэдээлэл'
          : 'Хадгалсан мэдээлэл';
      if (lateCopy is Map &&
          lateCopy['denied'] == true &&
          (cached == null ||
              !cached.downloaded.isAfter(file.lastModifiedSync())))
        return unknown('Хандах эрхгүй.');
      if (lateCopy is Map &&
          lateCopy['user'] == account &&
          lateCopy['branch'] == id &&
          lateCopy['warehouse'] == label) {
        final date = DateTime.parse(lateCopy['when']);
        if (cached == null || date.isAfter(cached.downloaded)) {
          final stock = _asMapList(lateCopy['stock'], requiredList: true);
          if (stock.any(
            (r) =>
                r['branch_id'] != null && r['branch_id'].toString() != id ||
                location != null && !location.matches(r['warehouse_name']),
          ))
            return unknown('Байршил тодорхойгүй.');
          return build(stock, date, note: notice);
        }
      }
      if (cached != null)
        return _BranchStock(
          id,
          label,
          cached.available(_queue(account, id).read()),
          cached.downloaded,
          notice: notice,
        );
    } on Exception {
      return unknown('Хадгалсан мэдээллийг шалгана уу.');
    }
    return unknown('Энэ салбарын бараа татагдаагүй.');
  }

  Future<void> _compareWarehouses() async {
    if (apiBusy || !_hasSales || selectedBranchId == null) return;
    final eligible = apiBranches
        .where(
          (b) =>
              SalesWarehouse.forBranch(b) != null ||
              '${b['id']}' == selectedBranchId,
        )
        .toList();
    await showDialog<void>(
      context: context,
      builder: (_) => _WarehouseComparison(
        query: searchController.text,
        online: !_offline,
        load: () =>
            Future.wait(eligible.map((b) => _readComparison(b, update: true))),
      ),
    );
  }
}

class _WarehouseComparison extends StatefulWidget {
  const _WarehouseComparison({
    required this.query,
    required this.load,
    required this.online,
  });
  final String query;
  final bool online;
  final Future<List<_BranchStock>> Function() load;
  @override
  State<_WarehouseComparison> createState() => _WarehouseComparisonState();
}

class _WarehouseComparisonState extends State<_WarehouseComparison> {
  late final search = TextEditingController(text: widget.query);
  late Future<List<_BranchStock>> source = widget.load();
  List<_BranchStock>? last;
  final groups = <StockIdentity, Map<String, List<Product>>>{};

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget inventory(List<_BranchStock> rows) {
    if (!identical(rows, last)) {
      last = rows;
      groups.clear();
      for (final r in rows) {
        for (final p in r.products) {
          final key = salesItemKey(p.apiStock);
          if (key == null || p.apiStock['quantity'] == null) continue;
          ((groups[key] ??= {})[r.branch] ??= []).add(p);
        }
      }
    }
    final terms = _searchTerms(search.text.trim().toLowerCase());
    final visible = groups.values
        .where(
          (m) =>
              terms.isEmpty ||
              m.values.expand((v) => v).any((p) {
                final text = p.searchText;
                return terms.every(text.contains);
              }),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (final r in rows)
              Text(
                [
                  r.label,
                  if (r.date != null) _syncTime(r.date, full: true),
                  if (r.notice != null) r.notice,
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12,
                  color: r.notice == null ? green : warningInk,
                ),
              ),
          ],
        ),
        if (rows.length < 2)
          const Text(
            'Зөвхөн хандах эрхтэй салбаруудыг харуулна.',
            style: TextStyle(color: muted),
          ),
        const SizedBox(height: 8),
        Expanded(
          child: visible.isEmpty
              ? const Center(child: Text('Тохирох үлдэгдэл олдсонгүй.'))
              : ListView.separated(
                  itemCount: visible.length,
                  separatorBuilder: (_, i) => const Divider(height: 22),
                  itemBuilder: (_, i) {
                    final group = visible[i], p = group.values.first.first;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _productSummary([
                            p.bothNames,
                            p.apiStock['variant_name'],
                            p.apiStock['size_name'],
                            p.apiStock['color_name'],
                            p.barcode,
                          ]),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 6),
                        LayoutBuilder(
                          builder: (_, c) => Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final r in rows)
                                SizedBox(
                                  width: c.maxWidth < 510
                                      ? c.maxWidth
                                      : (c.maxWidth - 8) / 2,
                                  child: column(r, group[r.branch]),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget column(_BranchStock r, List<Product>? stock) {
    final qty = stock?.fold<num>(0, (s, p) => s + p.quantity);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: inputSurface,
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${r.label}  ·  ${qty == null ? "—" : _stockText(qty)}',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: qty == null
                  ? muted
                  : qty <= 0
                  ? errorInk
                  : _checkoutGreen,
            ),
          ),
          if (stock == null)
            Text(
              r.date == null ? 'Мэдээлэл алга' : 'Үлдэгдлийн мөр алга',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
          for (final p in stock ?? const <Product>[])
            Text(
              _productSummary([
                'LOT ${p.lotNumber.isEmpty ? "—" : p.lotNumber}',
                'Хэсэг ${p.sectionName.isEmpty ? "—" : p.sectionName}',
                'Тавиур ${p.shelfLabel.isEmpty ? "—" : p.shelfLabel}',
                _lotExpiry(p.apiStock),
                '${_stockText(p.quantity)} ш',
              ]),
              style: const TextStyle(fontSize: 12, color: muted),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Агуулахын үлдэгдэл харьцуулах'),
    content: SizedBox(
      width: 820,
      height: 540,
      child: Column(
        children: [
          TextField(
            controller: search,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: _ScanButton(
                key: const ValueKey('scan-comparison'),
                onCode: (code) => setState(() => search.text = code),
              ),
              hintText: 'Нэр, баркод, лот, тавиур',
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<_BranchStock>>(
              future: source,
              builder: (_, s) => s.connectionState != ConnectionState.done
                  ? const _BusyBar('Үлдэгдэл татаж байна…')
                  : s.hasData
                  ? inventory(s.data!)
                  : const Center(
                      child: Text('Агуулахын мэдээллийг шалгана уу.'),
                    ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (widget.online)
        TextButton.icon(
          onPressed: () => setState(() => source = widget.load()),
          icon: const Icon(Icons.refresh),
          label: const Text('Шинэчлэх'),
        ),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Хаах'),
      ),
    ],
  );
}

class _ShortageReview extends StatelessWidget {
  const _ShortageReview(this.lines);
  final List<StockRow> lines;
  @override
  Widget build(BuildContext context) {
    final warnings = <String>[];
    for (final l in lines) {
      final have = l['stockAtSale'], qty = l['quantity'];
      if (have is! num || qty is! num || have >= qty) continue;
      final reason = have < 0
          ? 'Үлдэгдэл аль хэдийн сөрөг'
          : have == 0
          ? 'Сонгосон мөрөнд үлдэгдэлгүй'
          : 'Захиалга үлдэгдлээс их';
      final what = _productSummary([
        l['name'],
        l['variant'],
        l['warehouse_name'],
        l['lot'],
      ]);
      warnings.add(
        '$what · $reason · ${_stockText(have)} − ${_stockText(qty)} = ${_stockText(have - qty)}',
      );
    }
    if (warnings.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('shortage-review'),
      width: double.infinity,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .17,
      ),
      color: warningSurface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      child: SingleChildScrollView(
        child: Text(
          [
            'Сөрөг үлдэгдэл · ${warnings.length} мөр. Лот эсвэл тоог өөрчлөх бол сагс руу буцна уу.',
            ...warnings,
          ].join('\n'),
          style: const TextStyle(
            color: warningInk,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
