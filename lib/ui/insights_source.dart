part of '../main.dart';

class _ShopReport {
  _ShopReport(this.summary, this.loans, this.inventory, this.low);
  final SalesInsights summary;
  final List<Loan>? loans;
  final List<Product> inventory;
  final List<_ProductGroup> low;
  final notices = <String>{};
  final locations = <(String, List<Product>)>[];
  late final demand = summary.restock(_stockTotals());

  Map<StockIdentity, ({String name, num stock})> _stockTotals() {
    final result = <StockIdentity, ({String name, num stock})>{};
    for (final product in inventory) {
      final stock = product.apiStock;
      final key = salesItemKey(stock);
      if (key == null || stock['quantity'] == null) continue;
      final label = _productSummary([
        product.name,
        stock['variant_name'],
        stock['size_name'],
        stock['color_name'],
        stock['variant_code'],
      ]);
      result[key] = (
        name: label,
        stock: (result[key]?.stock ?? 0) + product.quantity,
      );
    }
    return result;
  }

  int get overdue =>
      loans?.where((l) => l.overdue(summary.today) > 0).length ?? 0;
  int get checks =>
      loans
          ?.where(
            (l) => l.rows.any(
              (r) => r.due.isBefore(summary.today) && r.received == null,
            ),
          )
          .length ??
      0;
  int get arrears =>
      loans?.fold<int>(0, (s, l) => s + l.overdue(summary.today)) ?? 0;
  String get coverage => summary.complete
      ? ''
      : 'Мэдээлэл дутуу · ${summary.missing} баримтын бараа, ${summary.incompleteInvoices} дүн эсвэл огноо тодорхойгүй.';

  String purchase(CustomerPurchases c) => [
    '${c.name} · ${c.invoices} баримт · ${_mnt(c.total)}',
    'Сүүлд ${c.last}',
    if (c.favorite.isNotEmpty) 'Их авсан · ${c.favorite}',
    if (c.due > 0) 'Авлага ${_mnt(c.due)}',
    if (c.unknown > 0) 'Тулгах ${c.unknown}',
  ].join('  ·  ');

  String answer(String value) {
    final q = ShopQuestion(value);
    final s = summary.selected;
    final lines = <String>[];
    switch (q.intent) {
      case ShopIntent.warehouse:
        if (q.terms.isEmpty)
          return 'Барааны нэр, код эсвэл лотын дугаар оруулна уу.';
        for (final (branch, products) in locations) {
          var count = 0;
          for (final p in products) {
            if (!q.matches(p.searchText)) continue;
            if (count++ >= 6) break;
            lines.add(
              _productSummary([
                branch,
                p.bothNames,
                p.apiStock['variant_name'],
                p.apiStock['size_name'],
                p.apiStock['color_name'],
                if (p.lotNumber.isNotEmpty) 'LOT ${p.lotNumber}',
                p.location(),
                'Үлдэгдэл ${_stockText(p.quantity)}',
              ]),
            );
          }
        }
        if (lines.isEmpty) return 'Татсан үлдэгдэлд тохирох бараа олдсонгүй.';
        lines.insert(
          0,
          'Хадгалсан агуулахын үлдэгдэл · Салбар тус бүрийн эхний 6 мөр',
        );
      case ShopIntent.bestseller:
        final ranked = summary.top(days: q.days, offset: q.offset);
        lines.add(
          '${q.offset > 0
              ? "Өчигдөр"
              : q.days == 1
              ? "Өнөөдөр"
              : "Сүүлийн ${q.days} хоног"} · Хүргэгдсэн бараа',
        );
        if (coverage.isNotEmpty) lines.add(coverage);
        if (ranked.isEmpty) lines.add('Тооцох барааны мөр алга.');
        for (final e in ranked.take(5))
          lines.add('${e.key} · ${_stockText(e.value)}');
      case ShopIntent.buyer:
        final matches = summary.buyers.where((c) => q.matches(c.name)).take(6);
        if (matches.isEmpty)
          return 'Сүүлийн 30 хоногт тохирох худалдан авалт алга.';
        lines.add('Сүүлийн 30 хоног · ${s.name}');
        lines.addAll(matches.map(purchase));
      case ShopIntent.forecast:
        lines.add('Дараагийн 7 хоног · 30 хоногийн дундаж');
        if (coverage.isNotEmpty) lines.add(coverage);
        if (demand.isEmpty)
          lines.add('Борлуулалтыг баталгаатай үлдэгдэлтэй тулгах боломжгүй.');
        for (final d in demand.take(8))
          lines.add(
            '${d.name} · Тооцоо ${d.forecast} · Үлдэгдэл ${_stockText(d.stock)} · Нөхөх ${d.suggested}',
          );
      case ShopIntent.sales:
        var total = 0;
        for (var i = q.offset; i < q.days + q.offset; i++) {
          total +=
              summary.revenue[loanDate(
                summary.today.subtract(Duration(days: i)),
              )] ??
              0;
        }
        lines.add(
          '${s.name} · ${q.offset > 0
              ? "Өчигдөр"
              : q.days == 1
              ? summary.day
              : "Сүүлийн ${q.days} хоног"} · Хүргэгдсэн борлуулалт ${s.available ? _mnt(total) : "—"}',
        );
      case ShopIntent.collection:
        lines.add(
          '${summary.day} · ${s.name} · Бүртгэсэн төлбөр ${_mnt(s.collected)}',
        );
      case ShopIntent.outstanding:
        lines.add(
          '${s.name} · Хүргэгдсэн баримтын авлага ${s.available ? _mnt(s.outstanding) : "—"} · Тулгах ${s.unknown}',
        );
      case ShopIntent.overdue:
        if (loans == null) return 'Гэрээний мэдээлэл олдсонгүй.';
        lines.add(
          'Бүх гэрээ · Хугацаа хэтэрсэн $overdue · ${_mnt(arrears)} · Тулгах $checks',
        );
        for (final l
            in loans!.where((l) => l.overdue(summary.today) > 0).take(6)) {
          lines.add('${l.name} · ${_mnt(l.overdue(summary.today))}');
        }
    }
    return lines.join('\n');
  }
}

// The order list includes is_paid=false even after a partial payment. Cache
// the reconciled balance only for this exact revision and source of funds.
// A newer header, a reversal, or an explicit server balance takes precedence.
String _balanceStamp(StockRow row) => fingerprint([
  invoiceStamp(row),
  row['updated_at'] ?? row['updatedAt'],
  row['payment_source'],
  row['is_loan'],
  for (final key in InvoicePayment.fields) row[key],
]);

InvoicePayment? _savedBalance(Object? value, StockRow row) {
  if (value is! List || value.length != 2 || value.last is! int) return null;
  final amount = value.last as int;
  final total = invoiceTotal(row);
  if (total == null || amount < 0 || amount > total) return null;
  final state = amount == 0
      ? PaymentState.paid
      : amount == total
      ? PaymentState.unpaid
      : PaymentState.partial;
  if (state.name != value.first) return null;
  return InvoicePayment(state, remaining: amount);
}

extension _InsightsSource on _PosShellState {
  Future<_ShopReport> _shopReport(bool refresh) async {
    final account = activeDraftUser!,
        branch = selectedBranchId!,
        revision = invoiceRevision;
    final offline = _offline,
        token = apiToken,
        branches = apiBranches,
        dir = widget.draftDirectory;
    final records = SalesInsights(
      ulaanbaatarClock(widget.reportClock()),
      branch,
    );
    final api = offline ? null : _api;
    bool active() =>
        mounted &&
        activeDraftUser == account &&
        selectedBranchId == branch &&
        revision == invoiceRevision &&
        _offline == offline &&
        apiToken == token &&
        page == _PosPage.overview &&
        _sessionValid;
    final canSeeLoans =
        !loanReadError && (!localSession || widget.offlineGrant!.includeLoans);
    final report = _ShopReport(
      records,
      canSeeLoans &&
              (loanBook.loans.isNotEmpty || loanBook.lastSyncedAt != null)
          ? loanBook.loans
          : null,
      products,
      lowStockProducts,
    );
    final buyers = {for (final b in apiCompanies) '${b['id']}': _refName(b)};
    final byBranch = <String, List<StockRow>>{};
    final registered = _InvoicePayments([], account, dir);
    if (api != null) {
      await Future.wait([
        registered.readRegister(account, dir, api),
        () async {
          try {
            if (refresh) {
              final rows = await _getOrders();
              if (active()) await _cacheOrders(account, rows, branches, active);
            } else {
              await _initialHistory;
            }
          } on OyudentApiException catch (e) {
            if (e.status == 401 || e.status == 403) rethrow;
            report.notices.add('Зарлагын хадгалсан жагсаалтыг харуулж байна.');
          } on Exception {
            report.notices.add('Зарлагын хадгалсан жагсаалтыг харуулж байна.');
          }
        }(),
      ]);
    }
    if (!active()) throw const FormatException('Салбар өөрчлөгдсөн.');
    if (registered.registerUnavailable)
      report.notices.add('Төлбөрийн бүртгэл холбогдоогүй.');
    if (offline)
      report.notices.add('Офлайн · Сүүлд хадгалсан баримт, үлдэгдэл');
    for (final b in branches) {
      final id = '${b['id']}';
      final figures = records.branches[id] = BranchFigures(id, _refName(b));
      figures.queued = queueCounts[id] ?? 0;
      if (id == branch) {
        report.locations.insert(0, (figures.name, products));
      } else {
        try {
          final saved = await _readComparison(b, update: false);
          if (saved.date != null)
            report.locations.add((
              '${figures.name} · ${_syncTime(saved.date, full: true)}',
              saved.products,
            ));
        } on Exception {
          report.notices.add('${figures.name} · Үлдэгдэл дутуу.');
        }
      }
      final file = _invoices(account, id);
      if (file.exists) {
        try {
          byBranch[id] = await file.readResponsive();
          figures.updated = file.updatedAt;
          figures.available = true;
        } on Exception {
          report.notices.add('${figures.name} · Баримтыг дахин татна уу.');
        }
      }
      if (!active()) throw const FormatException('Салбар өөрчлөгдсөн.');
    }
    if (!records.branches.containsKey(branch))
      throw const FormatException('Салбар олдсонгүй.');
    if (!records.selected.available)
      report.notices.add('Зарлага хадгалагдаагүй. Серверээс шинэчилнэ үү.');
    if (report.locations.length < branches.length)
      report.notices.add('Зөвхөн татсан агуулахын үлдэгдлээр хайна.');
    final list = byBranch[branch] ?? const <StockRow>[];
    final headers = {for (final r in list) '${r['id']}': r};
    final missing = {
      for (final e in headers.entries)
        if (_delivered(e.value) &&
            _asMapList(e.value['items']).isEmpty &&
            (reportInvoiceDay(e.value) ?? '').compareTo(records.first) >= 0)
          e.key,
    };
    final items = await _branchLines(
      file: _posFile('invoice-products', [account, branch], directory: dir),
      owner: account,
      branch: branch,
      headers: headers,
      missing: missing,
      api: api,
      active: active,
      onProblem: report.notices.add,
    );
    if (!active()) throw const FormatException('Салбар өөрчлөгдсөн.');
    // Order loans have a separate schedule. Read once across all branches,
    // join strictly on order_id, and never infer a full debt from is_paid.
    Map<String, InvoicePayment>? loanStates;
    if (api != null &&
        byBranch.values.any(
          (rows) => rows.any((r) => _delivered(r) && r['is_loan'] == true),
        )) {
      try {
        loanStates = paymentsByOrder(await LoanApi(api).orderList());
      } on Exception {
        report.notices.add('Захиалгын зээлийн үлдэгдлийг тулгаж чадсангүй.');
      }
      if (!active()) throw const FormatException('Салбар өөрчлөгдсөн.');
    }
    for (final e in records.branches.entries) {
      final id = e.key, figures = e.value;
      final orders = byBranch[id] ?? const <StockRow>[];
      final payments =
          _InvoicePayments(orders.where(_delivered).toList(), account, dir)
            ..register = registered.register
            ..shared = registered.shared
            ..registerUnavailable = registered.registerUnavailable;
      final journal = registered.register;
      final summaryFile = _posFile('insights-totals', [
        account,
        id,
      ], directory: dir);
      Map saved = {};
      if (journal != null) {
        figures.collected = journal
            .totals(id, records.day)
            .values
            .fold<int>(0, (a, b) => a + b);
      } else if (offline && summaryFile.existsSync()) {
        try {
          final data = jsonDecode(summaryFile.readAsStringSync());
          if (data is Map &&
              data['account'] == account &&
              data['branch'] == id &&
              data['states'] is Map) {
            saved = data['states'];
            if (data['day'] == records.day && data['total'] is int)
              figures.collected = data['total'];
          }
        } on Exception {
          report.notices.add('Төлбөрийн офлайн мэдээлэл дутуу.');
        }
      }
      final states = <String, List<Object?>>{};
      for (final (n, r) in orders.indexed) {
        if (n > 0 && n % 400 == 0) {
          await Future<void>.delayed(Duration.zero);
          if (!active()) throw const FormatException('Салбар өөрчлөгдсөн.');
        }
        final buyer = buyers['${r['company_id']}'];
        if (buyer != null && _field(r, ['company_name']) == null)
          r['company_name'] = buyer;
        final transfer = _internalTransfer(r, branches);
        var payment = payments.payment(r);
        if (_delivered(r) && !transfer) {
          final loan = r['is_loan'] == true;
          final ledger = r['payment_source'] == 'ledger';
          final recorded = journal != null && journal.records(r).isNotEmpty;
          final explicit = InvoicePayment.hasExplicitPayment(r);
          if (explicit && !(recorded && !loan)) {
            payment = InvoicePayment.read(r);
          } else if (offline) {
            final cached = (loan && !canSeeLoans) || saved.isEmpty
                ? null
                : _savedBalance(saved[_balanceStamp(r)], r);
            payment =
                cached ?? (loan || ledger ? InvoicePayment.unknown : payment);
          } else if (loan || ledger || recorded) {
            if (loan) {
              payment = loanStates?['${r['id']}'] ?? InvoicePayment.unknown;
            } else if (!recorded) {
              payment = InvoicePayment.unknown;
            }
            if (payment.state != PaymentState.unknown &&
                payment.remaining != null) {
              states[_balanceStamp(r)] = [
                payment.state.name,
                payment.remaining,
              ];
            }
          }
        }
        records.include(
          r,
          payment,
          id == branch
              ? items['${r['id']}'] ?? _asMapList(r['items'])
              : const [],
          transfer: transfer,
        );
      }
      if ((journal != null || loanStates != null) &&
          figures.available &&
          active()) {
        try {
          _writeLocal(summaryFile, {
            'account': account,
            'branch': id,
            'day': records.day,
            'total': figures.collected,
            'states': states,
          });
        } on FileSystemException {
          report.notices.add('Төлбөрийн дүнг хадгалж чадсангүй.');
        }
      }
    }
    return report;
  }
}
