part of '../main.dart';

String _syncError(Object e) => switch (e) {
  FormatException error => error.message,
  OyudentApiException error when error.status == 401 || error.status == 403 =>
    'Хандах эрх эсвэл нэвтрэх хугацааг шалгана уу.',
  OyudentApiException error => error.message,
  FileSystemException _ =>
    'Компьютерт хадгалах боломжгүй байна. Диск болон хавтсаа шалгана уу.',
  _ => 'Холболтоо шалгаад дахин оролдоно уу.',
};

bool _canUseCache(Object error) =>
    error is SocketException ||
    error is http.ClientException ||
    error is TimeoutException ||
    error is HandshakeException ||
    (error is OyudentApiException && error.status >= 500);

/// Both the loans screen and the cashier use the same reconciliation rules.
Future<({int contracts, int payments, List<String> issues, bool refreshed})>
_syncLoanChanges(
  LoanBook updated,
  LoanApi server,
  LoanAccess rights,
  List<Loan> selected,
  bool includePayments, {
  required bool Function() active,
  required bool Function(LoanBook) save,
}) async {
  final issues = <String>[];
  var payments = 0, contracts = 0, refreshed = false;
  if (includePayments && rights.mark && active()) {
    final result = await syncLoanPayments(updated, server, save: save);
    updated = result.book;
    payments = result.synced;
    issues.addAll(result.issues);
  }
  if (selected.isNotEmpty && active()) {
    final changed = await pushLoanContracts(
      updated,
      server,
      selected,
      access: rights,
      makeWorkbook: _serverWorkbook,
      save: save,
      active: active,
    );
    updated = changed.book;
    contracts = changed.synced;
    issues.addAll(changed.issues);
  }
  if (active()) {
    try {
      final snapshot = await LoanSnapshot.fetch(server);
      if (active()) {
        refreshed = save(snapshot.merge(updated));
        if (!refreshed) issues.add('Зээлийн өөрчлөлтийг хадгалж чадсангүй.');
        issues.addAll(snapshot.warnings);
      }
    } catch (e) {
      issues.add(
        'Зээлийн мэдээллийг шинэчилж чадсангүй. ${_loanTransferError(e)}',
      );
    }
  }
  return (
    contracts: contracts,
    payments: payments,
    issues: issues,
    refreshed: refreshed,
  );
}

extension _PosSync on _PosShellState {
  Widget _syncButton(bool drawer) {
    final sales = queueCounts.values
        .where((n) => n > 0)
        .fold(0, (v, n) => v + n);
    final count =
        sales +
        loanBook.pending.length +
        loanBook.loans.where((l) => l.serverId == null).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: const ValueKey('sync-all'),
          style: FilledButton.styleFrom(
            foregroundColor: _rail,
            backgroundColor: _mint,
            disabledForegroundColor: _railMuted,
            disabledBackgroundColor: const Color(0xFF20415D),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          icon: Icon(
            localSession ? Icons.lock_open_rounded : Icons.sync_rounded,
            size: 18,
          ),
          label: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              localSession
                  ? _t('Нэвтэрч синк хийх', 'Sign in to sync')
                  : '${_t("Бүгдийг синк хийх", "Sync all")}${count > 0 ? " · $count" : ""}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          onPressed: apiBusy || checkoutBusy || activeDraftUser == null
              ? null
              : () {
                  if (drawer) Navigator.pop(context);
                  if (localSession) {
                    _lockRegister();
                    return;
                  }
                  _syncAll();
                },
        ),
      ),
    );
  }

  Future<void> _syncAll() async {
    final account = activeDraftUser, token = apiToken;
    if (account == null ||
        token.isEmpty ||
        apiBusy ||
        checkoutBusy ||
        localSession)
      return;
    if (loanView.currentState?.busy == true || printedOrder != null) {
      _notice(context, 'Одоогийн үйлдлийг дуусгаад дахин синк хийнэ үү.');
      return;
    }
    bool active() => mounted && account == activeDraftUser && token == apiToken;
    final rights = access;
    final loanEnabled =
        !loanReadError && rights != null && rights.loans && rights.payments;
    final book = loanBook;
    final selected = loanEnabled ? _pendingContracts(book, rights) : <Loan>[];
    final restricted =
        book.loans.where((l) => l.serverId == null).length - selected.length;
    final blockedText =
        'Гэрээ илгээх эрх дутуу байна. Энэ компьютерт үлдэх гэрээ · $restricted';
    final conflicts = loanSyncConflicts(book, selected);
    final work = <String, List<StockRow>>{};
    final issues = <String>[];
    for (final branch in apiBranches) {
      final id = '${branch['id']}';
      try {
        final rows = _queue(account, id).read();
        if (rows.isNotEmpty) work[id] = rows;
      } catch (e) {
        issues.add('${_refName(branch)} · ${_syncError(e)}');
      }
    }
    final count = work.values
        .expand((e) => e)
        .where((e) => e['sent'] != true)
        .length;
    var sendSales = count > 0,
        sendLoans =
            loanEnabled &&
            (selected.isNotEmpty || (rights.mark && book.pending.isNotEmpty));
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: const Text('Бүгдийг синк хийх'),
          content: SizedBox(
            width: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (count > 0) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: sendSales,
                    onChanged: (v) => update(() => sendSales = v == true),
                    title: Text('Борлуулалт, зарлага · $count'),
                  ),
                  for (final b in apiBranches)
                    for (final row in work['${b['id']}'] ?? <StockRow>[])
                      if (row['sent'] != true)
                        Text(
                          '${_refName(b)}  ·  № ${row['body']['invoiceNumber']}  ·  ${row['receipt']['buyer']}  ·  ${_apiMoney(row['body']['total'])}',
                        ),
                ],
                if (restricted > 0 && !loanReadError)
                  Text(blockedText, style: const TextStyle(color: warningInk)),
                if (loanEnabled &&
                    (selected.isNotEmpty ||
                        (rights.mark && book.pending.isNotEmpty))) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: sendLoans,
                    onChanged: (v) => update(() => sendLoans = v == true),
                    title: Text(
                      'Гэрээ · ${selected.length}     Төлөлт · ${rights.mark ? book.pending.length : 0}',
                    ),
                  ),
                  for (final l in selected) ...[
                    Text('${l.name}  ·  ${_loanMoney(l.total)}'),
                    if (conflicts[l] case final warning?)
                      Text(warning, style: const TextStyle(color: warningInk)),
                  ],
                  if (rights.mark)
                    for (final change in book.pending)
                      Text(
                        '${change.name}  ·  ${loanDate(change.original.due)}',
                      ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Бүх салбарын сонгосон өөрчлөлтийг илгээж, бараа, зарлага, зээлийн мэдээллийг шинэчилнэ. Ноорог болон валютын гэрээ энэ компьютерт үлдэнэ.',
                  style: TextStyle(color: muted),
                ),
                if (cart.isNotEmpty)
                  const Text(
                    'Сагсанд байгаа барааг илгээхгүй.',
                    style: TextStyle(color: warningInk),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Болих'),
            ),
            FilledButton(
              key: const ValueKey('sync-all-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                sendSales || sendLoans ? 'Илгээж шинэчлэх' : 'Зөвхөн шинэчлэх',
              ),
            ),
          ],
        ),
      ),
    );
    if (!active() || approved != true || !identical(book, loanBook)) return;
    _updateRegister(() {
      apiBusy = true;
      synchronizing = true;
    });
    var sent = 0, contracts = 0, payments = 0;
    List<StockRow>? downloadedOrders;
    try {
      _preserveForSync(account, issues);
      try {
        if (sendSales) {
          // Use a fresh global list for cross-branch duplicate checks.
          final orders = await _getOrders();
          if (!active()) return;
          final known = {for (final order in orders) order['id']};
          for (final b in apiBranches) {
            final id = '${b['id']}';
            final approvedRows = work[id];
            if (approvedRows == null ||
                !approvedRows.any((e) => e['sent'] != true))
              continue;
            try {
              final queue = _queue(account, id);
              final stock = await _saleStock(
                _api,
                id,
                SalesWarehouse.forBranch(b),
              );
              if (!active()) return;
              final check = _SaleStockCheck(stock, approvedRows);
              if (jsonEncode(queue.read()) != jsonEncode(approvedRows)) {
                issues.add(
                  '${_refName(b)} · Дотоод бүртгэл өөрчлөгдсөн. Дахин синк хийнэ үү.',
                );
                continue;
              }
              await queue.sync(
                _api,
                orders: orders,
                sameOrder: SaleQueue.samePrintedOrder,
                checkStock: check.check,
                active: active,
              );
              if (!active()) return;
              final changed = queue.read();
              sent +=
                  changed.where((e) => e['sent'] == true).length -
                  approvedRows.where((e) => e['sent'] == true).length;
              for (final row in changed) {
                if (row['issue'] != null)
                  issues.add(
                    '№ ${row['body']['invoiceNumber']} · ${row['issue']}',
                  );
                if (row['sent'] == true &&
                    known.add(row['body']['requestId'])) {
                  orders.add({
                    'id': row['body']['requestId'],
                    'invoice_number': row['serverNumber'],
                    'branch_id': id,
                  });
                }
              }
            } catch (e) {
              issues.add('${_refName(b)} · ${_syncError(e)}');
            }
          }
        }
        // Replace the base stock before pruning receipts. If either download
        // fails, keep the old base and its reservations together. Both reads
        // must start after the last write, and can run concurrently.
        late List<StockRow> orders;
        late _SaleSnapshot next;
        await Future.wait<void>([
          _getOrders().then((rows) {
            orders = rows;
          }),
          _fetchCatalog(account, branch: selectedBranchId).then((data) {
            next = data;
          }),
          _readServerSerial(account).then((_) {}),
        ]);
        if (!active()) return;
        _historyRevision++;
        _initialHistory = null;
        final byBranch = await _cacheOrders(
          account,
          orders,
          next.branches,
          active,
        );
        if (!active()) return;
        _numberReady = null;
        _installCatalog(next, cached: false);
        downloadedOrders = orders;
        for (final id in work.keys) {
          final queue = _queue(account, id);
          final entries = queue.read();
          if (!entries.any((r) => r['sent'] == true)) continue;
          try {
            final branchOrders = byBranch[id];
            if (branchOrders == null) continue;
            _invoices(account, id).saveReceipts(orders, entries);
            if (id != next.branch) {
              final branch = apiBranches
                  .where((b) => '${b['id']}' == id)
                  .firstOrNull;
              if (branch == null) continue;
              final stock = await _saleStock(
                _api,
                id,
                SalesWarehouse.forBranch(branch),
              );
              if (!active()) return;
              _SaleSnapshot(
                account: account,
                branch: id,
                downloaded: DateTime.now(),
                branches: apiBranches,
                companies: apiCompanies,
                categories: apiCategories,
                catalog: apiCatalog,
                stock: stock,
              ).save(widget.draftDirectory);
            }
            queue.reconcile(branchOrders);
          } catch (e) {
            issues.add(_syncError(e));
          }
        }
        _writeLocal(_SaleSnapshot.index(account, widget.draftDirectory), {
          'account': account,
          'branch': next.branch,
        });
        if (!active()) return;
        if (!draftReady) await _offerDraft();
      } catch (e) {
        if (_canUseCache(e) && snapshot != null) {
          usingCache = true;
          if (page == _PosPage.finance || page == _PosPage.social)
            page = _PosPage.sales;
        }
        issues.add('Борлуулалт · ${_syncError(e)}');
      }
      if (!active()) return;
      if (loanEnabled && identical(book, loanBook)) {
        final result = await _syncLoanChanges(
          book,
          LoanApi(_api),
          rights,
          sendLoans ? selected : [],
          sendLoans && book.pending.isNotEmpty,
          active: active,
          save: (value) => active() && _storeLoans(value),
        );
        payments = result.payments;
        contracts = result.contracts;
        issues.addAll(result.issues);
      }
      if (loanReadError) issues.add('Хадгалсан зээлийн бүртгэлийг шалгана уу.');
      if (restricted > 0 &&
          !loanReadError &&
          loanBook.loans.any((l) => l.serverId == null)) {
        issues.add('Илгээх эрх дутуу тул зарим гэрээ энэ компьютерт үлдлээ.');
      }
      if (book.pending.isNotEmpty && (!loanEnabled || !rights.mark))
        issues.add('Зээлийн төлөлт илгээх эрх дутуу байна.');
    } catch (e) {
      issues.add(_syncError(e));
    } finally {
      if (active()) {
        try {
          _refreshLocalStock();
        } catch (e) {
          issues.add(_syncError(e));
        }
        // A visible invoice page is rebuilt to include the reconciled
        // receipts. Give that one frame the history we just downloaded.
        if (page == _PosPage.invoices &&
            !_offline &&
            downloadedOrders != null) {
          final initial = Future<List<StockRow>?>.value(downloadedOrders);
          _initialHistory = initial;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (identical(_initialHistory, initial)) _initialHistory = null;
          });
        }
        _recordSync(account, issues);
        _updateRegister(() {
          apiBusy = false;
          synchronizing = false;
          invoiceRevision++;
        });
      }
    }
    if (!active()) return;
    final pending = queueCounts.values
        .where((n) => n > 0)
        .fold(0, (a, b) => a + b);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(issues.isEmpty ? 'Синк дууслаа' : 'Шалгах зүйл байна'),
        content: SizedBox(
          width: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Баталгаажсан борлуулалт $sent  ·  Гэрээ $contracts  ·  Төлөлт $payments',
              ),
              if (pending > 0)
                Text(
                  'Илгээх борлуулалт $pending',
                  style: const TextStyle(color: warningInk),
                ),
              if (loanBook.loans.any((l) => l.serverId == null) ||
                  loanBook.pending.isNotEmpty)
                Text(
                  'Илгээх гэрээ ${loanBook.loans.where((l) => l.serverId == null).length}  ·  Төлөлт ${loanBook.pending.length}',
                  style: const TextStyle(color: warningInk),
                ),
              if (issues.isNotEmpty) ...[
                const SizedBox(height: 12),
                SelectableText(issues.toSet().join('\n')),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Хаах'),
          ),
        ],
      ),
    );
  }
}
