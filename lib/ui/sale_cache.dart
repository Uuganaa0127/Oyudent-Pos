part of '../main.dart';

/// The downloaded stock is immutable. Reapply each local reservation once
/// whenever a branch is opened, a receipt is saved, or a download completes.
class _SaleSnapshot {
  _SaleSnapshot({
    required this.account,
    required this.branch,
    required this.downloaded,
    required this.branches,
    required this.companies,
    required this.categories,
    required this.catalog,
    required this.stock,
  });

  final String account, branch;
  final DateTime downloaded;
  final List<StockRow> branches, companies, categories, catalog, stock;

  StockRow get selected => branches.singleWhere((b) => '${b['id']}' == branch);

  static File file(String account, String branch, Directory? dir) =>
      _posFile('sale-cache', [account, branch], directory: dir);
  static File index(String account, Directory? dir) =>
      _posFile('sale-branch', [account], directory: dir);

  static String? last(String account, Directory? dir) {
    final saved = index(account, dir);
    if (!saved.existsSync()) return null;
    final data = jsonDecode(saved.readAsStringSync());
    return data['account'] == account ? data['branch'] as String? : null;
  }

  static _SaleSnapshot read(String account, String branch, Directory? dir) {
    final data = jsonDecode(file(account, branch, dir).readAsStringSync());
    if (data['version'] != 1 ||
        data['account'] != account ||
        data['branch'] != branch) {
      throw const FormatException(
        'Салбарын хадгалсан мэдээлэл тохирохгүй байна.',
      );
    }
    List<StockRow> rows(String key) =>
        (data[key] as List).cast<StockRow>().toList();
    final result = _SaleSnapshot(
      account: account,
      branch: branch,
      downloaded: DateTime.parse(data['downloaded']),
      branches: rows('branches'),
      companies: rows('companies'),
      categories: rows('categories'),
      catalog: rows('catalog'),
      stock: rows('stock'),
    );
    final location = SalesWarehouse.forBranch(result.selected);
    if (result.stock.any(
      (r) =>
          (r['branch_id'] != null && '${r['branch_id']}' != branch) ||
          (location != null && !location.matches(r['warehouse_name'])),
    )) {
      throw const FormatException(
        'Хадгалсан агуулахын мэдээлэл тохирохгүй байна.',
      );
    }
    return result;
  }

  void save(Directory? dir) {
    _writeLocal(file(account, branch, dir), {
      'version': 1,
      'account': account,
      'branch': branch,
      'downloaded': downloaded.toIso8601String(),
      'branches': branches,
      'companies': companies,
      'categories': categories,
      'catalog': catalog,
      'stock': stock,
    });
    _writeLocal(index(account, dir), {'account': account, 'branch': branch});
  }

  // Stock rows precede catalog-only products in the merged list. Build
  // product descriptions and the lot lookup once per downloaded snapshot.
  late final _base = _mergeWarehouseStock(
    catalog,
    stock,
    includeCatalogOnly: SalesWarehouse.forBranch(selected) == null,
  );
  late final _positions = <String, int>{
    // Preserve the original first-row rule for repeated keys.
    for (int i = stock.length - 1; i >= 0; i--) _stockLineKey(stock[i]): i,
  };

  List<Product> available(List<StockRow> queue) {
    if (queue.isEmpty) return _base;
    final reserved = <String, int>{};
    for (final entry in queue) {
      final receipt = entry['receipt'] as Map;
      final items = entry['body']['items'] as List;
      for (final (i, item) in items.indexed) {
        // Keep the original lot, even if the cashier edited the printed lot.
        final key = receipt['lines'][i]['stockKey'] as String;
        reserved[key] = (reserved[key] ?? 0) + (item['quantity'] as int);
      }
    }
    final adjusted = List<Product>.of(_base);
    for (final entry in reserved.entries) {
      final index = _positions[entry.key];
      if (index == null) continue;
      final original = _base[index];
      adjusted[index] = Product.fromApi({
        ...original.apiStock,
        'quantity': original.quantity - entry.value,
      });
    }
    return adjusted;
  }
}

class _SaleStockCheck {
  _SaleStockCheck(List<StockRow> stock, List<StockRow> queue) {
    final keys = <String>{};
    for (final entry in queue) {
      final receipt = (entry['receipt']['lines'] as List).cast<StockRow>();
      lines[entry['body']['requestId']] = receipt;
      for (final line in receipt) {
        keys.add(line['stockKey'] as String);
      }
    }
    for (final row in stock) {
      final key = _stockLineKey(row);
      if (!keys.contains(key)) continue;
      if (remaining.containsKey(key)) ambiguous.add(key);
      final quantity = num.tryParse('${row['quantity']}');
      if (quantity == null || !quantity.isFinite) {
        ambiguous.add(key);
        continue;
      }
      remaining[key] = quantity;
      stockRows[key] = row;
    }
  }

  final remaining = <String, num>{};
  final stockRows = <String, StockRow>{};
  final ambiguous = <String>{};
  final lines = <String, List<StockRow>>{};

  // A catalog-only merge may supply the product ID in place of a stock ID.
  static String? rowId(StockRow row) {
    final id = (row['stock_id'] ?? row['id'])?.toString();
    return id == null || id.isEmpty || id == row['product_id']?.toString()
        ? null
        : id;
  }

  static bool _matches(StockRow row, StockRow item, StockRow line) =>
      row['product_id'].toString() == item['productId'].toString() &&
      row['variant_id'].toString() == item['variantId'].toString() &&
      row['warehouse_id'].toString() == item['warehouseId'].toString() &&
      (_orderInvoiceId(row)?.toString() ?? '') ==
          (item['inInvoiceId']?.toString() ?? '') &&
      (line['stockRowId'] == null || line['stockRowId'] == rowId(row)) &&
      (line['quantity'] == null || line['quantity'] == item['quantity']);

  static bool _approved(StockRow line, StockRow item, num available) {
    if (line['backorder'] != true) return false;
    final printed = line['stockAtSale'];
    // Old receipts marked only virtual lines as backorders. An older
    // physical receipt has no evidence that a shortage was intentional.
    if (!line.containsKey('stockAtSale')) {
      return (item['inInvoiceId']?.toString() ?? '').isEmpty;
    }
    return printed is num &&
        printed.isFinite &&
        printed < item['quantity'] &&
        available >= printed;
  }

  String? check(StockRow body) {
    final source = lines[body['requestId']];
    final items = body['items'] as List;
    if (source == null || items.length != source.length)
      return 'Баримтын мөр дутуу байна.';
    final needed = <String, int>{};
    for (final (i, row) in source.indexed) {
      final key = row['stockKey'] as String;
      final item = items[i] as StockRow;
      final previous = needed[key] ?? 0;
      final amount = needed[key] = previous + (item['quantity'] as int);
      final qty = remaining[key];
      final live = stockRows[key];
      if (qty == null ||
          live == null ||
          ambiguous.contains(key) ||
          !_matches(live, item, row)) {
        return '${row['name']} · Агуулах, хувилбар эсвэл лотыг тулгана уу.';
      }
      // The cashier may intentionally sell below zero. Never allow a
      // deeper shortage than the one shown for this exact line at checkout.
      if (qty < amount && !_approved(row, item, qty - previous)) {
        return '${row['name']} · Үлдэгдэл $qty, шаардлагатай $amount.';
      }
    }
    for (final e in needed.entries) {
      remaining[e.key] = remaining[e.key]! - e.value;
    }
    return null;
  }
}

extension _SaleStorage on _PosShellState {
  void _refreshLocalStock([List<StockRow>? committed]) {
    final saved = snapshot;
    if (saved == null) return;
    localOrders = committed ?? _queue(saved.account, saved.branch).read();
    apiProducts = saved.available(localOrders);
    recentScan = null;
    _readQueueCounts();
  }

  void _finishLocalSale() {
    if (!_sessionValid) return;
    final body = printedOrder!;
    final committed = _queue(
      activeDraftUser!,
      selectedBranchId!,
    ).enqueue(body, printedReceipt!);
    _refreshLocalStock(committed);
    _writeLocal(_draftFile!, null);
    _updateRegister(() {
      printedOrder = null;
      printedReceipt = null;
      recoveredDraft = false;
      _clearCart();
      noteController.clear();
      _showCompactOrder = false;
    });
    _notice(
      context,
      'Захиалга хадгалагдлаа · № ${body['invoiceNumber']} · Энэ компьютерт. «Бүгдийг синк хийх» дарж илгээнэ.',
    );
  }

  void _openLocalReceipt(StockRow entry) {
    try {
      final receipt = _Receipt.local(entry['receipt'] as StockRow);
      showDialog<bool>(
        context: context,
        builder: (_) => _ReceiptPreview(receipt),
      );
    } catch (_) {
      _notice(context, 'Хадгалсан баримтыг нээж чадсангүй.', failed: true);
    }
  }

  SaleQueue _queue(String account, String branch) => SaleQueue(
    _posFile('sale-queue', [account, branch], directory: widget.draftDirectory),
    account,
    branch,
  );

  InvoiceCache _invoices(String account, String branch) => InvoiceCache(
    _posFile('invoice-cache', [
      account,
      branch,
    ], directory: widget.draftDirectory),
    account,
    branch,
  );

  Future<List<StockRow>> _getOrders() async => _asMapList(
    await _api.get('/order/list?no_paginate=1&sort=-created_at,-id'),
    requiredList: true,
  );

  // Attach the error handler immediately. Catalog installation can finish
  // before or after this independent, optional history request.
  Future<List<StockRow>?> _tryOrders() async {
    try {
      return await _getOrders();
    } catch (_) {
      return null;
    }
  }

  void _warmHistory(
    _SaleSnapshot data,
    Future<List<StockRow>?> request,
    Future<bool> serial,
    int revision,
  ) {
    bool active() =>
        mounted &&
        revision == _historyRevision &&
        activeDraftUser == data.account &&
        !_offline;
    final history = request.then((orders) async {
      if (!active()) return null;
      try {
        if (orders != null) {
          await _cacheOrders(data.account, orders, data.branches, active);
          return active() ? orders : null;
        }
      } catch (_) {
        // A failed refresh must not disable checkout or erase local sales.
      }
      if (!active()) return null;
      _notice(
        context,
        'Зарлагын жагсаалт шинэчлэгдсэнгүй. Борлуулалт дээр «Серверээс авах» дарж дахин үзнэ үү.',
        failed: true,
      );
      return null;
    });
    _initialHistory = history;
    // Browsing and scanning can start immediately. Only invoice preview
    // depends on numbering, with a list fallback for older deployments.
    _numberReady = serial.then((ok) async {
      if (!ok) await history;
    });
    unawaited(
      history.then((_) {
        if (identical(_initialHistory, history)) _initialHistory = null;
      }),
    );
  }

  // Includes reserved numbers and soft-deleted orders. Never reserves
  // anything on the server, even if checkout happens while loading.
  Future<bool> _readServerSerial(String account) async {
    final client = _api;
    try {
      final data = (await client.get(
        '/pos/invoice-number',
        limit: const Duration(seconds: 5),
      ))['data'];
      if (!mounted ||
          activeDraftUser != account ||
          !identical(client, _sessionApi) ||
          data is! Map)
        return false;
      final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
      if (data['year'] != year || data['serial'] is! int || data['serial'] < 1)
        return false;
      final file = _posFile('sale-sequence', [
        account,
      ], directory: widget.draftDirectory);
      final last = file.existsSync()
          ? jsonDecode(file.readAsStringSync())
          : null;
      if (last?['year'] != year || last['next'] < data['serial']) {
        _writeLocal(file, {'year': year, 'next': data['serial']});
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<_SaleSnapshot> _fetchCatalog(String account, {String? branch}) async {
    final api = _api;
    late List<StockRow> companies, branches, categories, catalog, stock;
    late String id;
    Future<List<StockRow>> rows(String path) async =>
        _asMapList(await api.get(path), requiredList: true);
    Future<void> branchStock() async {
      final seen = <String>{};
      branches = (await rows('/branch/ref')).where((b) {
        final key = _field(b, ['id']);
        return key != null && seen.add(key);
      }).toList();
      if (branches.isEmpty) return;
      final selected = branch == null
          ? branches.first
          : branches.where((b) => '${b['id']}' == branch).firstOrNull;
      if (selected == null) {
        throw const FormatException('Салбарын эрхийг шалгана уу.');
      }
      id = '${selected['id']}';
      stock = await _saleStock(api, id, SalesWarehouse.forBranch(selected));
    }

    // Only the stock request depends on branches. Future.wait preserves
    // the original transport errors used to decide on offline fallback.
    await Future.wait<void>([
      branchStock(),
      rows('/company/ref').then((r) {
        companies = r;
      }),
      rows('/ref-data/PRODUCT_CATEGORY').then((r) {
        categories = r;
      }),
      rows('/product/list?no_paginate=1&sort=-created_at,-id').then((r) {
        catalog = r;
      }),
    ]);
    if (branches.isEmpty) {
      // Loan-only accounts can still link a customer without POS inventory.
      if (mounted && activeDraftUser == account && snapshot == null) {
        apiCompanies = companies;
      }
      throw const FormatException('Салбар олдсонгүй.');
    }
    return _SaleSnapshot(
      account: account,
      branch: id,
      downloaded: DateTime.now(),
      companies: companies,
      branches: branches,
      categories: categories,
      catalog: catalog,
      stock: stock,
    );
  }

  Future<Map<String, List<StockRow>>> _cacheOrders(
    String account,
    List<StockRow> orders,
    List<StockRow> branches,
    bool Function() active,
  ) async {
    final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
    final serial = _posFile('sale-sequence', [
      account,
    ], directory: widget.draftDirectory);
    final highest = OutgoingInvoiceNumber.highestIssued(orders, year);
    final old = serial.existsSync()
        ? jsonDecode(serial.readAsStringSync()) as Map
        : null;
    final previous = old?['year'] == year ? old!['next'] as int : 0;
    _writeLocal(serial, {
      'year': year,
      'next': math.max(highest + 1, previous),
    });
    final byBranch = {
      for (final branch in branches) '${branch['id']}': <StockRow>[],
    };
    for (final order in orders) {
      byBranch[_field(order, ['branch_id', 'branchId'])]?.add(order);
    }
    for (final group in byBranch.entries) {
      if (!active()) break;
      await _invoices(
        account,
        group.key,
      ).saveResponsive(group.value, active: active);
    }
    return byBranch;
  }

  void _installCatalog(
    _SaleSnapshot next, {
    required bool cached,
    bool selectBuyer = false,
  }) {
    final queue = _queue(next.account, next.branch).read();
    final refreshed = next.available(queue);
    // Product positions change when the warehouse adds products. Rebind all
    // cart state to an exact variant + warehouse + inbound lot before swapping.
    final positions = <int, int>{};
    if (cart.isNotEmpty) {
      final indices = <String, List<int>>{};
      for (final (i, product) in refreshed.indexed) {
        (indices[_stockLineKey(product.apiStock)] ??= []).add(i);
      }
      for (final i in cart.keys) {
        final matches = indices[_stockLineKey(products[i].apiStock)];
        if (matches == null ||
            matches.length != 1 ||
            refreshed[matches.single].price != products[i].price) {
          throw FormatException(
            '${products[i].name} · Үнэ эсвэл лот өөрчлөгдсөн байна. Сагсаа шалгаад дахин татна уу.',
          );
        }
        positions[i] = matches.single;
      }
      if (selectedApiCompanyId != null &&
          !next.companies.any((c) => '${c['id']}' == selectedApiCompanyId)) {
        throw const FormatException(
          'Сагсны харилцагчийн мэдээллийг шалгана уу.',
        );
      }
    }
    if (!cached) next.save(widget.draftDirectory);
    void move<T>(Map<int, T> source) {
      final copy = {
        for (final e in source.entries)
          if (positions.containsKey(e.key)) positions[e.key]!: e.value,
      };
      source
        ..clear()
        ..addAll(copy);
    }

    move(cart);
    move(lineNotes);
    move(lineDispatchFields);
    move(salePrices);
    recentScan = null;
    snapshot = next;
    localOrders = queue;
    final resume = usingCache && !cached && !localSession;
    usingCache = cached;
    apiCatalog = next.catalog;
    apiCategories = next.categories;
    apiBranches = next.branches;
    apiCompanies = next.companies;
    apiProducts = refreshed;
    selectedBranchId = next.branch;
    if (selectBuyer ||
        !apiCompanies.any((c) => '${c['id']}' == selectedApiCompanyId)) {
      selectedApiCompanyId = selectBuyer && apiCompanies.isNotEmpty
          ? apiCompanies.first['id']?.toString()
          : null;
    }
    if (!categoryOptions.any((c) => c.key == selectedCategory))
      selectedCategory = 'Бүх бараа';
    _readQueueCounts();
    if (resume) {
      if (_daily == null) _startDaily();
      if (_alerts == null) _startMessenger();
    }
  }

  void _readQueueCounts() {
    final account = activeDraftUser;
    if (account == null) return;
    final result = <String, int>{};
    for (final b in apiBranches) {
      final id = '${b['id']}';
      try {
        final entries = id == selectedBranchId
            ? localOrders
            : _queue(account, id).read();
        result[id] = entries.where((e) => e['sent'] != true).length;
      } catch (_) {
        result[id] = -1;
      }
    }
    queueCounts = result;
  }

  Future<void> _downloadSales() async {
    final account = activeDraftUser;
    if (apiBusy ||
        checkoutBusy ||
        printedOrder != null ||
        account == null ||
        localSession)
      return;
    _updateRegister(() => apiBusy = true);
    final client = _api;
    bool active() =>
        mounted && activeDraftUser == account && identical(client, _sessionApi);
    try {
      final history = _tryOrders();
      final serial = _readServerSerial(account);
      final next = await _fetchCatalog(account, branch: selectedBranchId);
      if (!active()) return;
      final initial = snapshot == null;
      _installCatalog(next, cached: false, selectBuyer: initial);
      final receipts = _refreshKnownIncoming();
      if (initial) await _offerDraft();
      await receipts;
      if (!active()) return;
      try {
        final orders = await history;
        if (!active()) return;
        if (orders == null)
          throw const FormatException('Зарлагыг татаж чадсангүй.');
        _historyRevision++;
        _initialHistory = null;
        await _cacheOrders(account, orders, next.branches, active);
        await serial;
        if (!active()) return;
        _numberReady = null;
        _notice(
          context,
          '${products.length} мөр бараа, харилцагч болон зарлагыг шинэчиллээ.',
        );
      } catch (_) {
        if (active())
          _notice(
            context,
            'Бараа шинэчлэгдлээ. Зарлагыг татаж чадсангүй. Хадгалсан жагсаалт хэвээр байна.',
            failed: true,
          );
      }
    } catch (e) {
      if (active()) {
        if (_canUseCache(e) && snapshot != null) usingCache = true;
        _notice(context, 'Шинэчилж чадсангүй. ${_syncError(e)}', failed: true);
      }
    } finally {
      if (active()) _updateRegister(() => apiBusy = false);
    }
  }
}
