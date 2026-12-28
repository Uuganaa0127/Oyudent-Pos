part of '../main.dart';

String _orderListPath(String? branch) {
  const path = '/order/list?no_paginate=1&sort=-created_at,-id';
  return branch == null
      ? path
      : '$path&branch_id=${Uri.encodeQueryComponent(branch)}';
}

class ZarlagaInvoicePage extends StatefulWidget {
  final String apiToken;
  final OyudentApi? sessionApi;
  final Future<List<StockRow>?>? initialHistory;
  final String? accountId;
  final String? branchId;
  final Directory? directory;
  final List<Map<String, dynamic>> branches;
  final bool offline;
  final List<Map<String, dynamic>> localOrders;
  final ValueChanged<Map<String, dynamic>>? onLocalOpen;
  const ZarlagaInvoicePage({
    super.key,
    required this.apiToken,
    this.sessionApi,
    this.initialHistory,
    this.accountId,
    this.branchId,
    this.directory,
    this.branches = const [],
    this.offline = false,
    this.localOrders = const [],
    this.onLocalOpen,
  });

  @override
  State<ZarlagaInvoicePage> createState() => _ZarlagaInvoicePageState();
}

class _ZarlagaInvoicePageState extends State<ZarlagaInvoicePage> {
  OyudentApi get api => widget.sessionApi?.token == widget.apiToken
      ? widget.sessionApi!
      : OyudentApi(widget.apiToken);
  static const labels = <String, String>{
    'ORDER_STATUS_PENDING': 'Хүлээгдэж буй',
    'ORDER_STATUS_PROCESSING': 'Бэлтгэж байна',
    'ORDER_STATUS_SHIPPING': 'Хүргэлтэд гарсан',
    'ORDER_STATUS_DELIVERED': 'Хүргэгдсэн',
    'ORDER_STATUS_CANCELLED': 'Цуцлагдсан',
    'ORDER_STATUS_RETURNED': 'Буцаагдсан',
    'ORDER_STATUS_FAILED_DELIVERY': 'Хүргэлт амжилтгүй',
  };
  static const transitions = <String, List<String>>{
    'ORDER_STATUS_PENDING': [
      'ORDER_STATUS_PROCESSING',
      'ORDER_STATUS_CANCELLED',
    ],
    'ORDER_STATUS_PROCESSING': [
      'ORDER_STATUS_SHIPPING',
      'ORDER_STATUS_CANCELLED',
    ],
    'ORDER_STATUS_SHIPPING': [
      'ORDER_STATUS_DELIVERED',
      'ORDER_STATUS_FAILED_DELIVERY',
      'ORDER_STATUS_RETURNED',
      'ORDER_STATUS_CANCELLED',
    ],
    'ORDER_STATUS_FAILED_DELIVERY': [
      'ORDER_STATUS_SHIPPING',
      'ORDER_STATUS_CANCELLED',
    ],
    'ORDER_STATUS_DELIVERED': [],
    'ORDER_STATUS_CANCELLED': ['ORDER_STATUS_PROCESSING'],
    'ORDER_STATUS_RETURNED': ['ORDER_STATUS_PROCESSING'],
  };

  final searchController = TextEditingController();
  List<Map<String, dynamic>> orders = [];
  var payments = _InvoicePayments([], null, null);
  bool deliveredOnly = false;
  PaymentState? filter;
  bool loading = true;
  String? error;
  String? cacheNotice;
  DateTime? cachedAt;
  bool showingCache = false;
  bool get offline => widget.offline || widget.apiToken.isEmpty;
  bool get readOnly => offline || showingCache || loading;
  static const _missingDetail =
      'Барааны мөр хадгалагдаагүй. Холбогдоод захиалгыг нээнэ үү.';
  final _detailAvailability = <LoanRow, bool>{};
  int revision = 0;
  InvoiceCache? get cache {
    final account = widget.accountId;
    final branch = widget.branchId;
    if (account == null ||
        account.trim().isEmpty ||
        branch == null ||
        branch.trim().isEmpty)
      return null;
    return InvoiceCache(
      _posFile('invoice-cache', [account, branch], directory: widget.directory),
      account,
      branch,
    );
  }

  String search = '';
  final Set<String> busyOrderIds = {};

  @override
  void initState() {
    super.initState();
    _start(initialHistory: widget.initialHistory);
  }

  @override
  void didUpdateWidget(ZarlagaInvoicePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountId != widget.accountId ||
        oldWidget.branchId != widget.branchId ||
        oldWidget.directory?.path != widget.directory?.path ||
        oldWidget.apiToken != widget.apiToken ||
        oldWidget.offline != widget.offline) {
      _start();
    }
  }

  Future<void> _start({Future<List<StockRow>?>? initialHistory}) async {
    final scope = ++revision;
    _detailAvailability.clear();
    pending.clear();
    busyOrderIds.clear();
    orders = [];
    payments = _InvoicePayments([], null, null);
    cachedAt = null;
    showingCache = false;
    cacheNotice = null;
    loading = !offline;
    error = offline ? 'Энэ салбарын зарлагыг эхлээд серверээс татна уу.' : null;
    try {
      final source = cache;
      if (source != null && source.exists) {
        loading = true;
        error = null;
        final saved = await source.readResponsive();
        if (!mounted || scope != revision) return;
        orders = saved;
        cachedAt = source.updatedAt;
        payments = _InvoicePayments(
          orders.where(_delivered).toList(),
          widget.accountId,
          widget.directory,
        )..loading = false;
        showingCache = true;
        error = null;
      }
    } catch (_) {
      if (!mounted || scope != revision) return;
      cacheNotice = 'Хадгалсан зарлагыг уншиж чадсангүй. Дахин татна уу.';
      if (offline) error = cacheNotice;
    }
    if (offline) {
      setState(() => loading = false);
    } else {
      await _loadOrders(initialHistory: initialHistory);
    }
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get filteredOrders {
    final query = search.toLowerCase();
    final source = deliveredOnly ? payments.rows : orders;
    if (query.isEmpty) return source;
    return source.where((order) {
      return [
        order['invoice_number'],
        order['company_name'],
        order['company_register_number'],
        labels[order['status_code']?.toString()],
      ].any((value) => (value ?? '').toString().toLowerCase().contains(query));
    }).toList();
  }

  Future<void> _loadOrders({Future<List<StockRow>?>? initialHistory}) async {
    if (!mounted || offline) return;
    final load = ++revision;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      // Use the in-flight sign-in request once. Later refreshes must see
      // orders created or edited after the screen opened.
      List<StockRow>? initial;
      if (initialHistory != null) {
        try {
          initial = await initialHistory;
        } on Exception {
          // Retry with the narrower branch request below.
        }
        if (!mounted || load != revision) return;
      }
      final history =
          initial ??
          _asMapList(
            await api.get(_orderListPath(widget.branchId)),
            requiredList: true,
          );
      if (mounted && revision == load) {
        final rows = history
            .where(
              (order) =>
                  widget.branchId == null ||
                  _field(order, ['branch_id', 'branchId']) == widget.branchId,
            )
            .toList();
        try {
          final source = cache;
          // A successful initialHistory is published only after the shell
          // has persisted every branch. Avoid writing this branch twice.
          if (source != null && (initial == null || !source.exists)) {
            await source.saveResponsive(
              rows,
              active: () => mounted && revision == load,
            );
            if (!mounted || revision != load) return;
          }
          cachedAt = source?.updatedAt;
          cacheNotice = null;
        } catch (_) {
          if (!mounted || revision != load) return;
          cacheNotice =
              'Зарлагын шинэ жагсаалтыг энэ компьютерт хадгалж чадсангүй.';
        }
        _checkShipmentMarkers(rows);
        final next = _InvoicePayments(
          rows.where(_delivered).toList(),
          widget.accountId,
          widget.directory,
        );
        await next.readRegister(widget.accountId, widget.directory, api);
        if (!mounted || load != revision) return;
        setState(() {
          _detailAvailability.clear();
          orders = rows;
          payments = next;
          showingCache = false;
        });
        if (next.loading) {
          next.loadLoans(LoanApi(api)).then((_) {
            if (mounted && payments == next) setState(() {});
          });
        }
      }
    } catch (exception) {
      if (!mounted || load != revision) return;
      setState(() {
        if (exception is OyudentApiException &&
            (exception.status == 401 || exception.status == 403)) {
          orders = [];
          payments = _InvoicePayments([], null, null);
          showingCache = false;
          error = 'Зарлага харах эрхээ шалгаж, дахин нэвтэрнэ үү.';
        } else if (orders.isNotEmpty || showingCache) {
          showingCache = true;
        } else {
          error = 'Зарлагыг татаж чадсангүй. Холболтоо шалгана уу.';
        }
      });
    } finally {
      if (mounted && load == revision) setState(() => loading = false);
    }
  }

  bool _canOpen(LoanRow order) =>
      !readOnly ||
      _detailAvailability.putIfAbsent(order, () {
        try {
          return cache?.readDetail(order) != null;
        } catch (_) {
          return false;
        }
      });

  Future<({LoanRow data, bool cached})> _details(LoanRow order) async {
    final scope = revision;
    if (!readOnly) {
      try {
        final id = order['id'].toString();
        final data = await api.orderDetails(id);
        if (!mounted || revision != scope)
          throw const FormatException('Салбар өөрчлөгдсөн.');
        final branch = _field(data, ['branch_id', 'branchId']);
        if (data['id'] != null && data['id'].toString() != id ||
            branch != null &&
                widget.branchId != null &&
                branch != widget.branchId) {
          throw const FormatException('Зарлагын дугаар эсвэл салбар зөрсөн.');
        }
        if ((data['items'] as List).isNotEmpty) {
          try {
            cache?.saveDetail(order, {'id': id, ...data});
          } catch (_) {
            setState(
              () => cacheNotice = 'Зарлагын мөрүүдийг хадгалж чадсангүй.',
            );
          }
        }
        return (data: data, cached: false);
      } catch (e) {
        if (!mounted ||
            revision != scope ||
            e is FormatException ||
            e is OyudentApiException && e.status < 500)
          rethrow;
        setState(() => showingCache = true);
      }
    }
    final stored = cache?.readDetail(order);
    if (stored == null) {
      throw const FormatException(_missingDetail);
    }
    return (data: stored, cached: true);
  }

  Future<void> _openOrder(
    Map<String, dynamic> order, {
    bool edit = false,
  }) async {
    final id = order['id']?.toString() ?? '';
    if (id.isEmpty || busyOrderIds.contains(id)) return;
    setState(() => busyOrderIds.add(id));
    try {
      final (:data, :cached) = await _details(order);
      if (!mounted) return;
      if (!cached &&
          _delivered(order) &&
          _delivered(data) &&
          data['id']?.toString() == id &&
          InvoicePayment.hasEvidence(data)) {
        setState(() {
          for (final key in InvoicePayment.fields) {
            if (data[key] != null) order[key] = data[key];
          }
          payments.server[order] = InvoicePayment.read(order);
        });
      }
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _OrderDetails(
          api: api,
          branches: widget.branches,
          id: id,
          order: data,
          printSummary: order,
          readOnly: cached,
          startEditing:
              !cached && edit && data['status_code'] == 'ORDER_STATUS_RETURNED',
        ),
      );
      if (saved == true && mounted)
        _notice(context, 'Захиалгын өөрчлөлтийг хадгаллаа.');
      if (!cached &&
          mounted &&
          (saved == true || data['status_code'] != order['status_code']))
        await _loadOrders();
    } catch (exception) {
      if (mounted)
        _notice(context, 'Захиалгыг нээж чадсангүй: $exception', failed: true);
    } finally {
      if (mounted) setState(() => busyOrderIds.remove(id));
    }
  }

  Future<void> _printOrder(Map<String, dynamic> order) async {
    final id = order['id']?.toString();
    if (id == null || busyOrderIds.contains(id)) return;
    setState(() => busyOrderIds.add(id));
    try {
      final (data: detail, :cached) = await _details(order);
      final saved = receiptOrder(order, detail);
      final branchId = _receiptText([
        detail['branch_id'],
        order['branch_id'],
        detail['branchId'],
        order['branchId'],
      ]);
      final branch = widget.branches
          .where((b) => b['id']?.toString() == branchId)
          .firstOrNull;
      final seller = _receiptText([
        detail['branch_name'],
        order['branch_name'],
        detail['branchName'],
        order['branchName'],
        _receiptSeller(
          branch ?? (saved['branch'] is Map ? saved['branch'] as Map : null),
        ),
      ]);
      final phone = cached
          ? _receiptText([
              receiptPhone(saved),
              if (saved['company'] is Map) receiptPhone(saved['company']),
            ])
          : await _buyerPhone(api, order: detail, summary: order);
      if (!mounted) return;
      await showDialog<bool>(
        context: context,
        builder: (_) => _ReceiptPreview(
          _Receipt.saved(saved, seller: seller, buyerPhone: phone),
        ),
      );
    } catch (e) {
      if (mounted)
        _notice(context, 'Баримтыг нээж чадсангүй: $e', failed: true);
    } finally {
      if (mounted) setState(() => busyOrderIds.remove(id));
    }
  }

  Future<void> _changeStatus(
    Map<String, dynamic> order,
    String statusCode,
  ) async {
    if (readOnly) return;
    final id = order['id']?.toString();
    if (id == null || id.isEmpty || busyOrderIds.contains(id)) return;
    setState(() => busyOrderIds.add(id));
    try {
      if (statusCode == 'ORDER_STATUS_CANCELLED') {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Захиалгыг цуцлах уу?'),
            content: Text(
              'Баримт № ${order['invoice_number'] ?? id} · ${order['company_name'] ?? ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Буцах'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Тийм, цуцлах'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      if (marker(id).existsSync()) {
        pending.add(id);
        throw const FormatException('Зарлагын төлөв шалгана уу.');
      }
      await api.post('/order/change-status', {
        'id': id,
        'statusCode': statusCode,
      });
      if (mounted) _notice(context, 'Хүргэлтийн төлөв шинэчлэгдлээ.');
      await _loadOrders();
    } catch (exception) {
      if (mounted) {
        _notice(
          context,
          'Хүргэлтийн төлөв шинэчлэгдсэнгүй: $exception',
          failed: true,
        );
      }
    } finally {
      if (mounted) setState(() => busyOrderIds.remove(id));
    }
  }

  final pending = <String>{};
  File marker(String id) =>
      _posFile('shipment-check', [id], directory: widget.directory);

  // There are usually no unconfirmed shipments. Check the directory once
  // instead of asking Windows for every order's file, even on a cold start.
  void _checkShipmentMarkers(List<StockRow> rows) {
    if (rows.isEmpty) return;
    final directory = marker('').parent;
    final List<FileSystemEntity> files;
    try {
      files = directory.listSync(followLinks: false);
    } on PathNotFoundException {
      return;
    }
    if (files.isEmpty) return;
    String key(FileSystemEntity entry) {
      final name = entry.uri.pathSegments.last;
      return Platform.isWindows ? name.toLowerCase() : name;
    }

    final markers = files.map(key).toSet();
    for (final row in rows) {
      final id = row['id']?.toString();
      if (id != null && markers.contains(key(marker(id)))) pending.add(id);
    }
  }

  bool canCollect(RecordRow row) =>
      !readOnly &&
      widget.accountId?.isNotEmpty == true &&
      !payments.registerUnavailable &&
      eligibleInvoice(row) &&
      _destinationBranch(row, widget.branches) == null &&
      ((payments.register ?? RegisterSnapshot([])).due(row) ?? 0) > 0 &&
      payments.payment(row).state != PaymentState.paid;

  Future<void> pay(RecordRow row) async {
    final id = row['id'].toString();
    if (busyOrderIds.contains(id) || !canCollect(row)) return;
    setState(() => busyOrderIds.add(id));
    try {
      final opened = await _openRegister(
        widget.accountId!,
        widget.directory,
        api,
      );
      final source = opened.source;
      final snapshot = opened.initial ?? await source.read();
      if (!mounted) return;
      if ((snapshot.due(row) ?? 0) <= 0) {
        await _loadOrders();
        if (mounted)
          _notice(context, 'Үлдэгдэл өөрчлөгдсөн байна. Төлбөрөө шалгана уу.');
        return;
      }
      setState(() => busyOrderIds.remove(id));
      final update = await _collectPayment(
        context,
        row,
        api: api,
        branches: widget.branches,
        branchName:
            (row['branch_name'] ??
                    widget.branches
                        .where(
                          (b) =>
                              b['id']?.toString() ==
                              row['branch_id'].toString(),
                        )
                        .firstOrNull?['name'] ??
                    'Зарлага')
                .toString(),
        register: source,
        original: snapshot,
        onConfirmed: () => setState(() => busyOrderIds.add(id)),
      );
      if (!mounted || update == null) return;
      setState(() {
        payments.register = update;
        payments.shared = source.shared;
      });
      _notice(context, 'Төлбөр бүртгэгдлээ.');
    } catch (e) {
      if (mounted) _notice(context, _paymentError(e), failed: true);
    } finally {
      if (mounted) setState(() => busyOrderIds.remove(id));
    }
  }

  Widget payButton(RecordRow row, bool busy) => FilledButton.tonalIcon(
    onPressed: busy ? null : () => pay(row),
    icon: const Icon(Icons.payments_outlined, size: 17),
    label: const Text('Төлсөн болгох'),
  );

  Widget invoiceGrid(RecordRow row) {
    final status = payments.payment(row);
    final records = payments.register?.records(row) ?? const <RecordRow>[];
    final amount = invoiceTotal(row);
    final remaining =
        status.remaining ??
        (status.state == PaymentState.paid
            ? 0
            : status.state == PaymentState.unpaid
            ? amount
            : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InvoiceGrid(
          headers: const [
            'Баримтын огноо',
            'Төлөх огноо',
            'Нийт дүн',
            'Үлдэгдэл',
          ],
          widths: const [1.2, 1.2, 1, 1],
          numericFrom: 2,
          minWidth: 540,
          rows: [
            [
              _displayApiDate(row['invoice_date']),
              _displayApiDate(row['due_date']),
              _mnt(amount),
              _mnt(remaining),
            ],
          ],
        ),
        if (records.isNotEmpty) ...[
          const SizedBox(height: 5),
          for (final e in records)
            Text(
              _paymentDescription(e),
              style: TextStyle(
                fontSize: 12,
                color: e['bankKey'] != null ? green : warningInk,
                fontWeight: FontWeight.w600,
              ),
            ),
        ] else if (payments.canNote(row) && status.local)
          const Text(
            'Гарын тэмдэглэл · Хуулгатай тулгаагүй',
            style: TextStyle(fontSize: 11, color: warningInk),
          ),
      ],
    );
  }

  Future<void> checkShipment(Map<String, dynamic> order) async {
    if (readOnly) return;
    final id = order['id'].toString();
    if (busyOrderIds.contains(id)) return;
    setState(() => busyOrderIds.add(id));
    try {
      final detail = await api.orderDetails(id);
      if (!mounted) return;
      final status = detail['status_code']?.toString();
      if (status == null) throw const FormatException('Төлөв ирсэнгүй.');
      bool clear = status != 'ORDER_STATUS_PROCESSING';
      if (!clear) {
        clear =
            await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Серверийн төлөв: бэлтгэж байна'),
                content: const Text(
                  'Хүлээн авах талын орлогын бүртгэлийг шалгана уу. Давхар баримт үүсээгүйг баталгаажуулсны дараа дахин илгээх боломжтой.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Хүлээх'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Шалгасан, дахин илгээхийг зөвшөөрөх'),
                  ),
                ],
              ),
            ) ==
            true;
      }
      if (clear) {
        _writeLocal(marker(id), null);
        pending.remove(id);
      }
      if (mounted) await _loadOrders();
    } catch (e) {
      if (mounted) _notice(context, 'Төлөв шалгаж чадсангүй: $e', failed: true);
    } finally {
      if (mounted) setState(() => busyOrderIds.remove(id));
    }
  }

  Future<void> _shipOrder(Map<String, dynamic> order) async {
    if (readOnly) return;
    final id = order['id']?.toString();
    if (id == null || id.isEmpty || busyOrderIds.contains(id)) return;
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'Зарлагын баримтын огноо сонгох',
    );
    if (date == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Зарлагын баримт үүсгэх үү?'),
        content: const Text(
          'Энэ захиалгын дагуу агуулахаас бараа гаргасныг бүртгэнэ.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Хүргэлт бүртгэх'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busyOrderIds.add(id));
    try {
      // A second till or window may have left a marker since the list loaded.
      if (marker(id).existsSync()) {
        pending.add(id);
        throw const FormatException('Зарлагын төлөв шалгана уу.');
      }
      _writeLocal(marker(id), {'pending': true});
      pending.add(id);
      await api.post('/order/$id/ship', {'invoiceDate': _isoDateTime(date)});
      _writeLocal(marker(id), null);
      pending.remove(id);
      if (mounted) _notice(context, 'Зарлагын баримт үүслээ.');
      await _loadOrders();
    } catch (exception) {
      if (mounted) {
        _notice(
          context,
          'Илгээсэн эсэхийг шалгана уу: $exception',
          failed: true,
        );
      }
    } finally {
      if (mounted) setState(() => busyOrderIds.remove(id));
    }
  }

  List<LoanRow> get _localMatches {
    if (deliveredOnly ||
        widget.localOrders.isEmpty ||
        widget.accountId?.isNotEmpty != true ||
        widget.branchId == null) {
      return const [];
    }
    final known = {
      for (final row in orders) row['id'].toString().toLowerCase(),
    };
    final query = search.toLowerCase();
    return widget.localOrders.where((entry) {
      final body = entry['body'];
      final receipt = entry['receipt'];
      if (body is! Map ||
          receipt is! Map ||
          body['branchId']?.toString() != widget.branchId)
        return false;
      if (entry['sent'] == true &&
          known.contains(body['requestId']?.toString().toLowerCase())) {
        return false;
      }
      return query.isEmpty ||
          [
            body['invoiceNumber'],
            receipt['buyer'],
            receipt['register'],
          ].any((v) => v?.toString().toLowerCase().contains(query) == true);
    }).toList();
  }

  Widget _localCard(LoanRow entry) {
    final body = entry['body'] as LoanRow;
    final receipt = entry['receipt'] as Map;
    final issue = entry['issue']?.toString().trim() ?? '';
    final sent = entry['sent'] == true;
    return Container(
      key: ValueKey(body['requestId']),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: panelColor,
        border: Border.all(color: (sent ? green : warningInk).withAlpha(120)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${body['invoiceNumber']}  ·  ${receipt['buyer'] ?? '—'}',
            style: const TextStyle(
              color: ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            [
              _displayApiDate(body['invoiceDate']),
              if (body['items'] is List) '${body['items'].length} мөр',
              _mnt(invoiceTotal(body)),
            ].join('   ·   '),
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                sent
                    ? 'Илгээсэн · Шинэчлэлт хүлээж байна'
                    : 'Энэ компьютер · Синк хүлээж байна',
                style: TextStyle(
                  color: sent ? green : warningInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (widget.onLocalOpen != null)
                TextButton.icon(
                  onPressed: () => widget.onLocalOpen!(entry),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Хэвлэх / PDF'),
                ),
            ],
          ),
          if (issue.isNotEmpty)
            Text(issue, style: const TextStyle(color: errorInk)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = filteredOrders;
    final local = _localMatches;
    final showColdStart = loading && orders.isEmpty && local.isEmpty;
    final visible = !deliveredOnly || filter == null
        ? matches
        : matches
              .where((row) => payments.payment(row).state == filter)
              .toList();
    return Column(
      children: [
        _TopBar(
          title: 'Зарлагын баримтууд',
          subtitle: showingCache || offline
              ? [
                  loading ? 'Шинэчилж байна' : 'Офлайн',
                  if (cachedAt != null)
                    'Хадгалсан ${_displayApiDate(cachedAt)}',
                  'Серверийн баримтыг зөвхөн харна',
                ].join('  ·  ')
              : 'Захиалга, хүргэлт ба төлбөрийн төлөв',
          trailing: IconButton.filledTonal(
            tooltip: 'Баримтуудыг шинэчлэх',
            onPressed: offline || loading || busyOrderIds.isNotEmpty
                ? null
                : _loadOrders,
            icon: const Icon(Icons.refresh),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 14, 26, 8),
          child: Wrap(
            spacing: 8,
            children: [
              for (final delivered in [false, true])
                ChoiceChip(
                  selected: deliveredOnly == delivered,
                  label: Text(
                    delivered ? 'Хүргэгдсэн · Төлбөр' : 'Бүх зарлага',
                  ),
                  onSelected: (_) => setState(() => deliveredOnly = delivered),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 0, 26, 8),
          child: TextField(
            controller: searchController,
            onChanged: (value) => setState(() => search = value.trim()),
            decoration: const InputDecoration(
              hintText: 'Баримтын дугаар эсвэл байгууллагаар хайх…',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        if (loading && !showColdStart) const LinearProgressIndicator(),
        if (cacheNotice != null && cacheNotice != error)
          Text(cacheNotice!, style: const TextStyle(color: warningInk)),
        if (error != null && local.isNotEmpty)
          Text(error!, style: const TextStyle(color: warningInk)),
        if (deliveredOnly && error == null && !showColdStart) _filters(matches),
        Expanded(
          child: showColdStart
              ? const _BusyBar('Захиалгуудыг ачаалж байна…')
              : error != null && local.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(error!, style: const TextStyle(color: muted)),
                      if (!offline) ...[
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _loadOrders,
                          child: const Text('Дахин оролдох'),
                        ),
                      ],
                    ],
                  ),
                )
              : visible.isEmpty && local.isEmpty
              ? const Center(child: Text('Тохирох баримт олдсонгүй.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(26, 8, 26, 26),
                  key: ValueKey((deliveredOnly, filter, search)),
                  itemCount: visible.length + local.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    if (index < local.length) return _localCard(local[index]);
                    final order = visible[index - local.length];
                    return deliveredOnly
                        ? _paymentCard(order)
                        : _invoiceCard(order);
                  },
                ),
        ),
      ],
    );
  }

  Widget _filters(List<LoanRow> matches) {
    final counts = <PaymentState, int>{};
    for (final row in matches) {
      final state = payments.payment(row).state;
      counts[state] = (counts[state] ?? 0) + 1;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final state in [null, ...PaymentState.values])
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  selected: filter == state,
                  label: Text(
                    '${state?.label ?? 'Бүгд'} (${state == null ? matches.length : counts[state] ?? 0})',
                  ),
                  onSelected: (_) => setState(() => filter = state),
                ),
            ],
          ),
          if (payments.loading) const LinearProgressIndicator(),
          if (payments.loansUnavailable)
            const Text(
              'Зээлийн мэдээллийг авч чадсангүй. Баримтуудыг шинэчилнэ үү.',
              style: TextStyle(color: warningInk),
            ),
          if (payments.registerUnavailable)
            const Text(
              'ПОС төлбөрийн бүртгэл холбогдоогүй байна.',
              style: TextStyle(color: errorInk),
            ),
          if (payments.notesUnavailable)
            const Text(
              'Төхөөрөмжийн тэмдэглэлийг уншиж чадсангүй.',
              style: TextStyle(color: warningInk),
            ),
        ],
      ),
    );
  }

  Future<void> _note(LoanRow row) async {
    final book = payments;
    final choice = await showDialog<PaymentState>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(
          "№ ${row['invoice_number'] ?? row['id']} · ${row['company_name'] ?? ''}",
        ),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'Энэ тэмдэглэл зөвхөн таны бүртгэлээр энэ төхөөрөмжид хадгалагдана. Серверт төлбөр бүртгэхгүй.',
            ),
          ),
          for (final state in [
            PaymentState.paid,
            PaymentState.unpaid,
            if (book.payment(row).local) PaymentState.unknown,
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, state),
              child: Text(
                state == PaymentState.unknown
                    ? 'Тэмдэглэл арилгах'
                    : state.label,
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || book != payments) return;
    try {
      book.save(row, choice);
      setState(() {});
    } on FileSystemException {
      _notice(context, 'Тэмдэглэл хадгалж чадсангүй.', failed: true);
    }
  }

  Future<void> _schedule(LoanRow row) async {
    if (readOnly) return;
    final id = row['id'].toString();
    final book = payments;
    final detail = await _openLoanDetail(
      context,
      LoanApi(api),
      id,
      order: true,
      byOrder: true,
    );
    if (!mounted || book != payments || !_delivered(row)) return;
    setState(() {
      book.server[row] = detail == null
          ? InvoicePayment.unknown
          : InvoicePayment.read(detail, loan: true);
    });
  }

  Widget _paymentCard(LoanRow row) {
    final id = row['id']?.toString() ?? '';
    final busy = busyOrderIds.contains(id);
    final payment = payments.payment(row);
    return Container(
      key: ObjectKey(row),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: panelColor,
        border: Border.all(color: lineColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  "${row['invoice_number'] ?? id}  ·  ${row['company_name'] ?? '—'}",
                  style: const TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _PaymentBadge(payment),
            ],
          ),
          const SizedBox(height: 8),
          invoiceGrid(row),
          Wrap(
            spacing: 8,
            children: [
              if (_canOpen(row))
                TextButton.icon(
                  onPressed: busy || id.isEmpty ? null : () => _openOrder(row),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Захиалга харах'),
                )
              else if (!loading)
                const Text(
                  _missingDetail,
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              if (!readOnly && row['is_loan'] == true && id.isNotEmpty)
                TextButton.icon(
                  onPressed: busy || payments.loading
                      ? null
                      : () => _schedule(row),
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: const Text('Зээлийн хуваарь'),
                ),
              if (canCollect(row)) payButton(row, busy),
              if (!readOnly && payments.canNote(row))
                TextButton.icon(
                  onPressed: () => _note(row),
                  icon: const Icon(Icons.edit_note),
                  label: const Text('Төлөв тэмдэглэх'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stageAction(
    Map<String, dynamic> order,
    String status, {
    required bool busy,
  }) {
    if (readOnly) return const SizedBox.shrink();
    final choices = transitions[status] ?? const <String>[];
    if (choices.isEmpty) return const SizedBox.shrink();
    final id = order['id']?.toString() ?? '';
    final enabled = !busy && !pending.contains(id) && id.isNotEmpty;
    final next = choices.first;
    final style = _dispatchStyle(next);
    final createsShipment = status == 'ORDER_STATUS_PROCESSING';
    final action = switch (status) {
      'ORDER_STATUS_PENDING' => 'Бэлтгэж эхлэх',
      'ORDER_STATUS_PROCESSING' => 'Зарлагын баримт үүсгэх',
      'ORDER_STATUS_SHIPPING' => 'Хүргэлт дуусгах',
      'ORDER_STATUS_FAILED_DELIVERY' => 'Дахин хүргэх',
      _ => 'Бэлтгэлд буцаах',
    };
    final fill = enabled ? style.color : muted;
    final popup = PopupMenuButton<String>(
      enabled: enabled,
      tooltip: 'Хүргэлтийн төлөв солих',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 5),
      color: panelColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: lineColor),
      ),
      constraints: const BoxConstraints(minWidth: 245, maxWidth: 355),
      onSelected: (next) => _changeStatus(order, next),
      itemBuilder: (context) => [
        for (final code in choices) ...[
          if (code == 'ORDER_STATUS_CANCELLED') const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: code,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Builder(
              builder: (_) {
                final target = _dispatchStyle(code);
                final first = code == next;
                return Container(
                  decoration: BoxDecoration(
                    color: first
                        ? target.color.withAlpha(21)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 9,
                  ),
                  child: Row(
                    children: [
                      Icon(target.icon, size: 19, color: target.color),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          switch (code) {
                            'ORDER_STATUS_CANCELLED' => 'Захиалга цуцлах',
                            'ORDER_STATUS_PROCESSING'
                                when status != 'ORDER_STATUS_PENDING' =>
                              'Бэлтгэлд буцаах',
                            'ORDER_STATUS_SHIPPING' when createsShipment => 'Хүргэлтэд гарсан гэж тэмдэглэх (баримт үүсгэхгүй)',
                            _ => '${labels[code] ?? code} төлөвт шилжүүлэх',
                          },
                          style: TextStyle(
                            color: target.color,
                            fontSize: 13,
                            fontWeight: first
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ],
      child: Container(
        height: 39,
        padding: EdgeInsets.symmetric(horizontal: createsShipment ? 8 : 12),
        decoration: BoxDecoration(
          color: createsShipment ? inputSurface : fill,
          borderRadius: BorderRadius.circular(8),
          border: createsShipment ? Border.all(color: lineColor) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!createsShipment) ...[
              if (busy)
                const SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else
                Icon(style.icon, size: 17, color: Colors.white),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  action,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Icon(
              createsShipment
                  ? Icons.more_horiz_rounded
                  : Icons.expand_more_rounded,
              color: createsShipment ? muted : Colors.white,
              size: 18,
            ),
          ],
        ),
      ),
    );
    if (!createsShipment) return popup;
    // Creating a dispatch records a stock movement. Keep its date picker
    // and confirmation separate from updating a delivery status only.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: FilledButton.icon(
            onPressed: enabled ? () => _shipOrder(order) : null,
            icon: Icon(style.icon, size: 17),
            style: FilledButton.styleFrom(
              backgroundColor: fill,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 39),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            label: Text(
              action,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(width: 6),
        popup,
      ],
    );
  }

  Widget _invoiceCard(Map<String, dynamic> order) {
    final statusCode = (order['status_code'] ?? 'Тодорхойгүй').toString();
    final orderId = order['id']?.toString() ?? '';
    final rowBusy = busyOrderIds.contains(orderId);
    final canOpen = _canOpen(order);
    final company = (order['company_name'] ?? 'Байгууллага сонгоогүй')
        .toString();
    final invoiceNumber = (order['invoice_number'] ?? orderId).toString();
    final register = order['company_register_number']?.toString() ?? '';
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          invoiceNumber,
          style: const TextStyle(
            color: ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            fontFeatures: _figures,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          [
            company,
            if (register.isNotEmpty) 'Регистр $register',
          ].join('   ·   '),
          style: const TextStyle(color: muted, fontSize: 13),
        ),
      ],
    );
    final action = _stageAction(order, statusCode, busy: rowBusy);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: panelColor,
        border: Border.all(color: lineColor),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (_, c) {
              if (c.maxWidth < 520) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [heading, const SizedBox(height: 8), action],
                );
              }
              return Row(
                children: [
                  Expanded(child: heading),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: c.maxWidth * 0.60),
                    child: action,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          _DeliveryProgress(statusCode),
          const SizedBox(height: 10),
          invoiceGrid(order),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_delivered(order)) _PaymentBadge(payments.payment(order)),
              if (canCollect(order)) payButton(order, rowBusy),
              if (canOpen)
                _InvoiceDownload(
                  order,
                  () async => (await _details(order)).data,
                )
              else if (!loading)
                const Text(
                  _missingDetail,
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              if (!readOnly && order['is_loan'] == true && orderId.isNotEmpty)
                TextButton.icon(
                  onPressed: rowBusy || (_delivered(order) && payments.loading)
                      ? null
                      : () => _schedule(order),
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: const Text('Зээлийн хуваарь'),
                ),
              if (canOpen) ...[
                TextButton.icon(
                  onPressed: rowBusy ? null : () => _openOrder(order),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Захиалга харах'),
                ),
                TextButton.icon(
                  onPressed: rowBusy ? null : () => _printOrder(order),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Хэвлэх / PDF'),
                ),
              ],
              if (!readOnly && statusCode == 'ORDER_STATUS_SHIPPING')
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: errorInk),
                  onPressed: rowBusy || pending.contains(orderId)
                      ? null
                      : () => _changeStatus(order, 'ORDER_STATUS_CANCELLED'),
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Хүргэлт цуцлах'),
                ),
              if (!readOnly && statusCode == 'ORDER_STATUS_RETURNED')
                OutlinedButton.icon(
                  onPressed: rowBusy
                      ? null
                      : () => _openOrder(order, edit: true),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Буцаагдсан захиалгыг засах'),
                ),
            ],
          ),
          Wrap(
            children: [
              if (!readOnly && pending.contains(orderId))
                TextButton.icon(
                  onPressed: rowBusy ? null : () => checkShipment(order),
                  icon: const Icon(Icons.sync),
                  label: const Text('Төлөв шалгах'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InvoiceGrid extends StatelessWidget {
  const _InvoiceGrid({
    required this.headers,
    required this.rows,
    required this.widths,
    required this.numericFrom,
    required this.minWidth,
  });
  final List<String> headers;
  final List<List<String>> rows;
  final List<double> widths;
  final int numericFrom;
  final double minWidth;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final grid = Table(
        columnWidths: {
          for (final (i, w) in widths.indexed) i: FlexColumnWidth(w),
        },
        border: TableBorder.all(color: lineColor),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final (i, cells) in [headers, ...rows].indexed)
            TableRow(
              decoration: BoxDecoration(
                color: i == 0
                    ? deepSpaceMid
                    : i.isEven
                    ? inputSurface
                    : panelColor,
              ),
              children: [
                for (final (j, v) in cells.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 8,
                    ),
                    child: Text(
                      v,
                      textAlign: j >= numericFrom
                          ? TextAlign.right
                          : TextAlign.left,
                      style: TextStyle(
                        color: i == 0 ? muted : ink,
                        fontSize: i == 0 ? 11 : 12,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                        fontWeight: i == 0 || j == cells.length - 1
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      );
      if (c.maxWidth >= minWidth) return grid;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(width: minWidth, child: grid),
      );
    },
  );
}

String _isoDateTime(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)}T00:00';
}

String _displayApiDate(dynamic value) {
  final text = value?.toString() ?? '';
  if (text.isEmpty) return '—';
  return text
      .replaceFirst('T', ' ')
      .substring(0, text.length > 16 ? 16 : text.length);
}
