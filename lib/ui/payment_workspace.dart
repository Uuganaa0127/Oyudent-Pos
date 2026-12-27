part of '../main.dart';

String _mnt(int? value) => value == null ? '—' : '₮${_money(value / 100)}';
String _invoiceLabel(RecordRow r) =>
    "${r['invoice_number'] ?? r['id']} · ${r['company_name'] ?? '—'}";
String _paymentError(Object e) => e is FormatException
    ? e.message
    : e is FileSystemException
    ? 'Төлбөрийн хавтсыг шалгана уу. Бүртгэл өөрчлөгдсөн эсэхийг дахин ачаалж шалгана уу.'
    : 'Мэдээлэл авахад алдаа гарлаа. Дахин ачаална уу.';

File _registerConfig(String actor, Directory? dir) =>
    _posFile('register-settings', [actor], directory: dir);
Future<PaymentRegister> _openRegister(String actor, Directory? dir) async {
  final config = _registerConfig(actor, dir);
  if (await config.exists()) {
    final saved = jsonDecode(await config.readAsString());
    return PaymentRegister(Directory(saved['path']), actor, shared: true)
      ..identity = saved['identity'] as String;
  }
  final local = PaymentRegister(
    Directory('${config.path}.local'),
    actor,
    shared: false,
  );
  await local.initialize();
  return local;
}

enum _FinanceTab {
  receipts('Төлбөр', Icons.payments_outlined),
  bank('Банк тулгах', Icons.account_balance_outlined),
  customers('Харилцагч', Icons.people_outline),
  closing('Өдөр хаах', Icons.point_of_sale_outlined);

  const _FinanceTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _ReceiptGroup {
  all('Бүх зарлага', Icons.receipt_long_outlined, _rail),
  pending('Дуусаагүй', Icons.local_shipping_outlined, Color(0xFFA35B00)),
  delivered('Хүргэгдсэн', Icons.inventory_2_outlined, green),
  voided('Цуцалсан, буцсан', Icons.undo_rounded, muted),
  unpaid('Төлөөгүй', Icons.money_off_rounded, errorInk),
  partial('Хэсэгчлэн', Icons.pie_chart_outline, violet),
  paid('Төлсөн', Icons.check_circle_outline, _checkoutGreen),
  unknown('Тулгах', Icons.rule_outlined, muted),
  sales('Борлуулалт', Icons.storefront_outlined, green),
  transfers('Салбарын шилжүүлэг', Icons.swap_horiz, violet);

  const _ReceiptGroup(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

// Delivery and payment are independent. An unfinished sale can already be
// prepaid. A missing receipt is never evidence of a debt.
class _Dispatch {
  _Dispatch(this.row, this.transfer)
    : stage = switch (row['status_code']) {
        'ORDER_STATUS_DELIVERED' => _ReceiptGroup.delivered,
        'ORDER_STATUS_CANCELLED' ||
        'ORDER_STATUS_RETURNED' => _ReceiptGroup.voided,
        _ => _ReceiptGroup.pending,
      };
  final RecordRow row;
  final bool transfer;
  final _ReceiptGroup stage;
  bool get sale => !transfer && stage != _ReceiptGroup.voided;
  String get deliveryLabel =>
      _ZarlagaInvoicePageState.labels[row['status_code']] ??
      'Төлөв тодорхойгүй';
}

class _ReceiptMetric extends StatelessWidget {
  const _ReceiptMetric({
    required this.group,
    required this.count,
    required this.total,
    required this.selected,
    required this.onTap,
  });
  final _ReceiptGroup group;
  final int count, total;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : group.color;
    return Semantics(
      selected: selected,
      button: true,
      label: '${group.label} ($count)',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? group.color : lineColor),
        ),
        color: selected ? group.color : panelColor,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('payment-filter-${group.name}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(group.icon, size: 18, color: color),
                    const SizedBox(width: 7),
                    Expanded(
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: Text(
                          group.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: selected ? Colors.white : ink,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: color,
                        fontFeatures: _figures,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    width: double.infinity,
                    height: 4,
                    child: ColoredBox(
                      color: selected ? Colors.white24 : canvas,
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: total == 0 ? 0 : count / total,
                        child: ColoredBox(color: color),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FinancePage extends StatefulWidget {
  const _FinancePage({
    super.key,
    required this.api,
    required this.branch,
    required this.branchName,
    required this.branches,
    required this.companies,
    required this.actor,
    required this.directory,
    required this.tab,
    required this.onCustomer,
  });
  final OyudentApi api;
  final String branch, branchName, actor;
  final List<RecordRow> branches, companies;
  final Directory? directory;
  final _FinanceTab tab;
  final void Function(String) onCustomer;
  @override
  State<_FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<_FinancePage> {
  late _FinanceTab tab = widget.tab;
  PaymentRegister? register;
  RegisterSnapshot book = RegisterSnapshot([]);
  // Customer and daily sales totals use delivered orders. Bank matching
  // also includes advance payments for active, unfinished sales.
  List<RecordRow> orders = [];
  List<_Dispatch> dispatches = [];
  _ReceiptGroup filter = _ReceiptGroup.all;
  var evidence = _InvoicePayments([], null, null);
  RegisterSnapshot? _pricedBook;
  final _statuses = <RecordRow, InvoicePayment>{};
  String? issue;
  String query = '', day = businessDay();
  final search = TextEditingController();
  Statement? statement;
  bool hideRecorded = false;
  BankMatcher? _matcher;
  final _matchedInvoices = <String, RecordRow>{};
  RegisterSnapshot? _indexedBook;
  BankMatcher get matcher {
    if (_matcher == null || _indexedBook != book) {
      _matchedInvoices.clear();
      for (final row in evidence.rows) {
        for (final e in book.records(row)) {
          final key = e['bankEventKey'] ?? e['bankKey'];
          if (key is String) _matchedInvoices[key] = row;
        }
      }
      _matcher = BankMatcher(
        evidence.rows.where((r) => status(r).state != PaymentState.paid),
        book,
      );
      _indexedBook = book;
    }
    return _matcher!;
  }

  bool busy = false, offline = false;
  Timer? poll;
  @override
  void initState() {
    super.initState();
    load();
    poll = Timer.periodic(const Duration(seconds: 15), (_) => sync());
  }

  @override
  void dispose() {
    poll?.cancel();
    search.dispose();
    super.dispose();
  }

  Future<void> sync() async {
    final current = register;
    if (busy || current == null || !current.shared) return;
    try {
      final update = await current.read();
      if (mounted &&
          !busy &&
          current == register &&
          (offline || update.entries.length > book.entries.length))
        setState(() {
          book = update;
          offline = false;
        });
    } catch (_) {
      if (mounted && !busy && current == register)
        setState(() => offline = true);
    }
  }

  Future<void> perform(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) _notice(context, _paymentError(e), failed: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<List<_Dispatch>> fetch() async {
    final response = await widget.api.get(
      '/order/list?no_paginate=1&sort=-created_at,-id',
    );
    final companies = {
      for (final c in widget.companies)
        if (c['id'] != null) c['id'].toString(): c,
    };
    return _asMapList(response, requiredList: true)
        .where((r) => r['branch_id']?.toString() == widget.branch)
        .map((r) {
          final c = companies[r['company_id']?.toString()];
          if (c == null) return r;
          return <String, dynamic>{
            ...r,
            if (_field(r, ['company_name']) == null) 'company_name': c['name'],
            if (_field(r, ['company_register_number']) == null)
              'company_register_number':
                  c['register_number'] ?? c['registerNumber'],
            if (_field(r, ['contact_name']) == null)
              'contact_name': c['contact_name'],
          };
        })
        .map(
          (r) => _Dispatch(
            r,
            const {'true', '1'}.contains(
                  r['is_internal_transfer']?.toString().toLowerCase(),
                ) ||
                _destinationBranch(r, widget.branches) != null,
          ),
        )
        .toList();
  }

  Future<void> load() => perform(() async {
    issue = null;
    try {
      if (widget.actor.isEmpty || widget.branch.isEmpty)
        throw const FormatException('Салбар сонгож дахин нэвтэрнэ үү.');
      final source = await _openRegister(widget.actor, widget.directory);
      final snapshot = await source.read();
      final rows = await fetch();
      final payments = _InvoicePayments(
        [
          for (final d in rows)
            if (d.sale) d.row,
        ],
        widget.actor,
        widget.directory,
      )..shared = source.shared;
      if (payments.loading) await payments.loadLoans(LoanApi(widget.api));
      if (!mounted) return;
      setState(() {
        register = source;
        book = snapshot;
        dispatches = rows;
        evidence = payments;
        _matcher = null;
        _pricedBook = null;
        orders = payments.rows.where(_delivered).toList();
        if (!rows.any((d) => d.transfer) &&
            (filter == _ReceiptGroup.sales ||
                filter == _ReceiptGroup.transfers)) {
          filter = _ReceiptGroup.all;
        }
        offline = false;
      });
    } catch (e) {
      issue = _paymentError(e);
      offline = true;
    }
  });

  Future<bool> confirm(
    String title,
    String body, {
    String accept = 'Баталгаажуулах',
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Болих'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(accept),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> connect() async {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Кассуудын дундын хавтас',
    );
    if (path == null || !mounted || widget.actor.isEmpty) return;
    if (!await confirm(
      'Дундын бүртгэл холбох',
      '$path\n\nБүх касс ижил сүлжээний хавтас сонгоно. Зөвхөн эрхтэй ажилтанд хандах эрх өгнө үү. Хувийн тэмдэглэл болон өмнөх бүртгэл автоматаар шилжихгүй. Админ системд төлбөр илгээхгүй.',
      accept: 'Холбох',
    ))
      return;
    await perform(() async {
      final shared = PaymentRegister(
        Directory(path),
        widget.actor,
        shared: true,
      );
      await shared.initialize();
      _writeLocal(_registerConfig(widget.actor, widget.directory), {
        'path': path,
        'identity': shared.identity,
      });
      register = null;
      statement = null;
      actual.clear();
      closingNote = '';
    });
    if (mounted) await load();
  }

  InvoicePayment status(RecordRow r) {
    if (_pricedBook != book) {
      _statuses.clear();
      _pricedBook = book;
      evidence.register = book;
    }
    return _statuses.putIfAbsent(r, () => evidence.payment(r));
  }

  bool matches(RecordRow r, String q) => [
    'company_name',
    'invoice_number',
    'company_register_number',
    'company_phone',
    'buyer_name',
    'customer_name',
    'contact_name',
  ].any((k) => '${r[k] ?? ''}'.toLowerCase().contains(q));
  Future<void> importFile() => perform(() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv', 'pdf'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;
    final imports = <Statement>[];
    for (final (index, file) in result.files.indexed) {
      if (file.size > 12 * 1024 * 1024)
        throw const FormatException('Нэг файлын дээд хэмжээ 12 МБ.');
      final bytes = file.bytes ?? await File(file.path!).readAsBytes();
      final ext = file.extension?.toLowerCase() ?? '';
      try {
        imports.add(
          ext == 'pdf'
              ? await statementPdf(bytes)
              : await compute(readStatement, (bytes, ext)),
        );
      } on FormatException catch (e) {
        throw FormatException('${index + 1}-р файл · ${e.message}');
      }
    }
    if (mounted)
      setState(() {
        statement = Statement.combine(imports);
        hideRecorded = false;
        query = '';
        search.clear();
      });
  });
  Future<void> record(RecordRow row, {Deposit? tx}) async {
    if (busy || offline || register == null) return;
    try {
      final result = await _collectPayment(
        context,
        row,
        api: widget.api,
        branches: widget.branches,
        branchName: widget.branchName,
        register: register!,
        original: book,
        tx: tx,
        onConfirmed: () => setState(() => busy = true),
      );
      if (mounted && result != null) {
        setState(() => book = result);
        if (tx != null && _paidByStatement(result, row)) {
          await offerDelivery(row);
        } else {
          _notice(context, 'Төлбөрийн бүртгэл шинэчлэгдлээ.');
        }
      }
    } catch (e) {
      if (mounted) _notice(context, _paymentError(e), failed: true);
    } finally {
      if (mounted && busy) setState(() => busy = false);
    }
  }

  Future<void> offerDelivery(RecordRow row) async {
    if (!mounted || register == null || offline || !_paidByStatement(book, row))
      return;
    final confirmed = await _confirmBankDelivery(context, row);
    if (!mounted || !confirmed) return;
    setState(() => busy = true);
    String? error;
    try {
      await _finishBankDelivery(
        row: row,
        api: widget.api,
        branches: widget.branches,
        register: register!,
        directory: widget.directory,
        active: () => mounted,
      );
    } catch (e) {
      error = 'Төлбөр бүртгэгдсэн. Хүргэлт баталгаажаагүй. Зарлагаас төлвийг шалгана уу.';
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await load();
        if (mounted)
          _notice(
            context,
            error ?? 'Төлбөр бүртгэгдэж, хүргэлт дууслаа.',
            failed: error != null,
          );
      }
    }
  }

  Future<void> reverse(RecordRow e) async {
    final original = book;
    var reason = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("№ ${e['number']} · ${_mnt(e['amount'])}"),
        content: TextField(
          onChanged: (v) => reason = v,
          decoration: const InputDecoration(labelText: 'Залруулах шалтгаан'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Бүртгэлийг буцаах'),
          ),
        ],
      ),
    );
    if (ok == true && mounted)
      await perform(() async {
        book = await register!.reverse(e, original.entries.length, reason);
      });
  }

  Future<void> chooseInvoice(Deposit tx) async {
    final options = matcher.options(tx);
    final ranked = matcher.rank(tx);
    final reasons = {for (final c in ranked) c.row: c.reason};
    final list = [
      ...reasons.keys,
      ...options.where((r) => !reasons.containsKey(r)),
    ];
    var q = '';
    final chosen = await showDialog<RecordRow>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final visible = list.where((r) => matches(r, q)).toList();
          return AlertDialog(
            title: Text('${_mnt(tx.amount)} · ${tx.dateTime}'),
            content: SizedBox(
              width: 600,
              height: 440,
              child: Column(
                children: [
                  Text(
                    '${tx.sourceLabel} · ${widget.branchName}',
                    style: const TextStyle(color: muted),
                  ),
                  Text(
                    '${tx.payer}  ${tx.memo}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  TextField(
                    onChanged: (v) => update(() => q = v.toLowerCase().trim()),
                    decoration: const InputDecoration(
                      hintText: 'Баримтын №, байгууллага, регистр',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  Expanded(
                    child: visible.isEmpty
                        ? const Center(
                            child: Text('Тохирох үлдэгдэлтэй баримт байхгүй.'),
                          )
                        : ListView.builder(
                            itemCount: visible.length,
                            itemBuilder: (ctx, i) {
                              final r = visible[i];
                              return ListTile(
                                title: Text(_invoiceLabel(r)),
                                subtitle: Text(
                                  "${_ZarlagaInvoicePageState.labels[r['status_code']]} · ${reasons[r] ?? 'Гараар сонгох'} · Үлдэгдэл ${_mnt(book.bankDue(r))} · ${invoiceVatLabel(r)}"
                                  "${r['company_register_number'] == null ? '' : ' · РД ${r['company_register_number']}'}",
                                ),
                                onTap: () => Navigator.pop(ctx, r),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Болих'),
              ),
            ],
          );
        },
      ),
    );
    if (chosen != null && mounted) await record(chosen, tx: tx);
  }

  Widget practiceButton() => OutlinedButton.icon(
    key: const ValueKey('bank-demo-open'),
    onPressed: () => _showBankDemo(context),
    icon: const Icon(Icons.play_circle_outline),
    label: const Text('Туршиж үзэх'),
  );

  Widget importButton() => FilledButton.icon(
    onPressed: busy || offline ? null : importFile,
    icon: const Icon(Icons.upload_file),
    label: const Text('Хуулга оруулах'),
  );

  Widget bankStart() => ListView(
    padding: const EdgeInsets.only(top: 8),
    children: [
      Container(
        decoration: BoxDecoration(
          color: panelColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: lineColor),
        ),
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.account_balance_outlined, size: 26, color: green),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Банкны орлогыг зарлагатай тулгах',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            for (final (icon, title, detail) in const [
              (
                Icons.upload_file_outlined,
                '1. Хуулгаа сонгох',
                'Нэг эсвэл олон файл · XLSX (эхний хуудас), UTF-8 CSV, текстэн PDF · Зөвхөн ₮. Файл энэ компьютерт үлдэнэ.',
              ),
              (
                Icons.rule_outlined,
                '2. Төлбөр бүрийг шалгах',
                'Баримтын дугаар, регистр, нэр, дүнгээр хайна. Хүргэлт дуусаагүй борлуулалт багтана. Сонгосон төлбөрөө баталгаажуулж бүртгэнэ.',
              ),
              (
                Icons.local_shipping_outlined,
                '3. Хүргэлтийг тусад нь батлах',
                'Бүрэн төлсөн, бараагаа хүлээн авсан захиалгыг хүргэгдсэн болгоно. Хэсэгчлэн төлсөн бол хүргэлтийн төлөв хэвээр үлдэнэ.',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: activeSurface,
                      child: Icon(icon, color: green, size: 20),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: ink,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(detail, style: const TextStyle(color: muted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            importButton(),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: panelColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: lineColor),
        ),
        child: Row(
          children: [
            const CircleAvatar(
              backgroundColor: _checkoutLight,
              child: Icon(Icons.science_outlined, color: _checkoutGreen),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Жишээ гүйлгээгээр дадлага хийх',
                    style: TextStyle(fontWeight: FontWeight.bold, color: ink),
                  ),
                  Text(
                    'Бүтэн болон хэсэгчилсэн төлөлт, давхардлыг шалгана. Бодит бүртгэл өөрчлөгдөхгүй.',
                    style: TextStyle(color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            practiceButton(),
          ],
        ),
      ),
    ],
  );

  Widget bankView() {
    final data = statement;
    if (data == null) return bankStart();
    final index = matcher;
    final rows = data.deposits
        .where(
          (t) =>
              (!hideRecorded || !t.recorded(book) || t.legacyOverlap(book)) &&
              '${t.memo} ${t.payer} ${t.reference} ${t.sourceLabel} ${t.dateTime} ${_matchedInvoices[t.key]?["invoice_number"] ?? ""}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    final seen = <String>{};
    final duplicates = <String>{
      for (final t in data.deposits)
        if (!seen.add(t.key)) t.key,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            importButton(),
            practiceButton(),
            Text(
              '${data.fileCount} файл · Орлого ${data.deposits.length} · Алгассан мөр ${data.skipped}',
            ),
            FilterChip(
              label: const Text('Бүртгээгүй'),
              selected: hideRecorded,
              onSelected: (v) => setState(() => hideRecorded = v),
            ),
            TextButton(
              onPressed: () => setState(() {
                statement = null;
                search.clear();
                query = '';
              }),
              child: const Text('Хуулга хаах'),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Text(
            'Хүргэлт дуусаагүй зарлага багтсан. Баримтын №, регистр, нэр, дүнг шалгаж төлбөр бүрийг тусад нь баталгаажуулна уу.',
            style: TextStyle(color: muted),
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('Шүүлтэд тохирох гүйлгээ алга.'))
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (ctx, i) {
                    final t = rows[i];
                    final saved = t.recorded(book);
                    final linked = _matchedInvoices[t.key];
                    final best = saved ? <Suggestion>[] : index.rank(t);
                    final uncertain = needsReview(best);
                    return panel([
                      Text(
                        '${t.dateTime}   ·   ${_mnt(t.amount)}   ·   ${t.sourceLabel}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: ink,
                        ),
                      ),
                      Text('${t.payer}  ${t.memo}  ${t.reference}'.trim()),
                      if (t.legacyOverlap(book))
                        const Text(
                          'Өмнөх бүртгэлд ижил дүн, утгатай гүйлгээ байна. Цагийг эх хуулгатай тулгана уу.',
                          style: TextStyle(color: warningInk),
                        )
                      else if (saved) ...[
                        const Text(
                          'Бүртгэгдсэн',
                          style: TextStyle(color: _checkoutGreen),
                        ),
                        if (linked != null)
                          Text(
                            '${_invoiceLabel(linked)} · ${status(linked).state.label} · ${_ZarlagaInvoicePageState.labels[linked["status_code"]] ?? "Тулгах"}',
                          ),
                      ] else ...[
                        if (duplicates.contains(t.key))
                          const Text(
                            'Давхардсан гүйлгээ · Нэг удаа л бүртгэнэ.',
                            style: TextStyle(color: warningInk),
                          ),
                        Text(
                          uncertain
                              ? best.isEmpty
                                    ? 'Гараар тулгах · Шууд тохирол алга'
                                    : 'Шалгах · ${best.length} боломжит баримт · ${best.first.reason}'
                              : '${_invoiceLabel(best.first.row)} • ${best.first.reason} · ${invoiceVatLabel(best.first.row)} · ${_ZarlagaInvoicePageState.labels[best.first.row["status_code"]]}',
                          style: TextStyle(
                            color: uncertain ? warningInk : green,
                          ),
                        ),
                        OutlinedButton(
                          onPressed: offline || busy
                              ? null
                              : () => chooseInvoice(t),
                          child: const Text('Баримттай тулгах'),
                        ),
                      ],
                    ]);
                  },
                ),
        ),
      ],
    );
  }

  Widget panel(List<Widget> children) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: panelColor,
      border: Border.all(color: lineColor),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: children,
    ),
  );

  Future<void> showInvoice(RecordRow item) => perform(() async {
    final id = item['id']?.toString();
    if (id == null || id.isEmpty) return;
    final data = await widget.api.orderDetails(id);
    if (mounted) {
      await showDialog<void>(
        context: context,
        builder: (_) => _OrderDetails(
          api: widget.api,
          branches: widget.branches,
          id: id,
          order: data,
          printSummary: item,
          startEditing: false,
        ),
      );
    }
  });

  Widget receiptsView() {
    final counts = {for (final group in _ReceiptGroup.values) group: 0};
    final rows = <_Dispatch>[];
    var activeSales = 0;
    for (final d in dispatches) {
      if (query.isNotEmpty && !matches(d.row, query)) continue;
      final type = d.transfer ? _ReceiptGroup.transfers : _ReceiptGroup.sales;
      final paid = d.sale
          ? switch (status(d.row).state) {
              PaymentState.paid => _ReceiptGroup.paid,
              PaymentState.partial => _ReceiptGroup.partial,
              PaymentState.unpaid => _ReceiptGroup.unpaid,
              PaymentState.unknown => _ReceiptGroup.unknown,
            }
          : null;
      counts[_ReceiptGroup.all] = counts[_ReceiptGroup.all]! + 1;
      counts[d.stage] = counts[d.stage]! + 1;
      counts[type] = counts[type]! + 1;
      if (paid != null) {
        counts[paid] = counts[paid]! + 1;
        activeSales++;
      }
      if (filter == _ReceiptGroup.all ||
          filter == type ||
          filter == d.stage ||
          filter == paid) {
        rows.add(d);
      }
    }
    final hasTransfers = dispatches.any((d) => d.transfer);
    void select(_ReceiptGroup group) => setState(() => filter = group);
    return CustomScrollView(
      key: ValueKey((filter, query)),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (_, bounds) {
                  final columns = bounds.maxWidth >= 780 ? 4 : 2;
                  final width = (bounds.maxWidth - (columns - 1) * 8) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final group in _ReceiptGroup.values)
                        if (group != _ReceiptGroup.sales &&
                            group != _ReceiptGroup.transfers)
                          SizedBox(
                            width: width,
                            child: _ReceiptMetric(
                              group: group,
                              count: counts[group]!,
                              total: group.index <= _ReceiptGroup.voided.index
                                  ? counts[_ReceiptGroup.all]!
                                  : activeSales,
                              selected: filter == group,
                              onTap: () => select(group),
                            ),
                          ),
                    ],
                  );
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (hasTransfers)
                      for (final group in [
                        _ReceiptGroup.sales,
                        _ReceiptGroup.transfers,
                      ])
                        ChoiceChip(
                          label: Text('${group.label} (${counts[group]})'),
                          selected: filter == group,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => select(group),
                        ),
                    Text(
                      'Төлбөрийн тоонд цуцалсан, буцаасан зарлага${hasTransfers ? " болон шилжүүлэг" : ""} орохгүй.',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (rows.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text('Шүүлтэд тохирох зарлага алга.')),
          )
        else
          SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) => receiptRow(rows[i]),
          ),
      ],
    );
  }

  Widget receiptRow(_Dispatch dispatch) {
    final r = dispatch.row;
    final payment = dispatch.sale ? status(r) : null;
    final due = dispatch.sale ? book.bankDue(r) : null;
    final records = dispatch.transfer ? const <RecordRow>[] : book.records(r);
    final remaining =
        payment?.remaining ??
        switch (payment?.state) {
          PaymentState.unpaid => invoiceTotal(r),
          PaymentState.paid => 0,
          _ => null,
        };
    return panel([
      Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: busy || r['id'] == null ? null : () => showInvoice(r),
            icon: const Icon(Icons.description_outlined, size: 17),
            label: Text(
              _invoiceLabel(r),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            style: TextButton.styleFrom(
              foregroundColor: ink,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
          ),
          Text(
            dispatch.deliveryLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: dispatch.stage.color,
            ),
          ),
          if (dispatch.transfer)
            const Text('Салбарын шилжүүлэг', style: TextStyle(color: violet)),
          if (payment != null) _PaymentBadge(payment),
          if (payment != null &&
              (payment.shared || payment.local) &&
              InvoicePayment.hasEvidence(r))
            const Text(
              'Админ системд төлөгдөөгүй',
              style: TextStyle(color: warningInk),
            ),
          if (payment?.local == true && records.isEmpty)
            const Text(
              'Гарын тэмдэглэл · Хуулгатай тулгаагүй',
              style: TextStyle(color: warningInk),
            ),
          if (dispatch.sale && r['is_loan'] == true)
            const Text('Зээлийн хуваариар төлнө'),
          if (dispatch.sale && _paidByStatement(book, r))
            OutlinedButton.icon(
              onPressed: busy || offline ? null : () => offerDelivery(r),
              icon: const Icon(Icons.local_shipping_outlined),
              label: const Text('Хүргэлт дуусгах'),
            ),
          if (_delivered(r) &&
              due != null &&
              due > 0 &&
              payment?.state != PaymentState.paid)
            OutlinedButton.icon(
              onPressed: busy || offline ? null : () => record(r),
              icon: const Icon(Icons.add),
              label: const Text('Төлбөр бүртгэх'),
            ),
        ],
      ),
      Text(
        [
          _displayApiDate(r['invoice_date']),
          'Нийт ${_mnt(invoiceTotal(r))}',
          if (payment != null) 'Үлдэгдэл ${_mnt(remaining)}',
        ].join('   ·   '),
        style: const TextStyle(color: muted, fontFeatures: _figures),
      ),
      if (records.isNotEmpty && due == null)
        const Text(
          'Баримт эсвэл серверийн төлөв өөрчлөгдсөн. Бүртгэлээ тулгана уу.',
          style: TextStyle(color: warningInk),
        ),
      for (final e in records)
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text("${_paymentDescription(e)}  ·  ${e['actor']}"),
            if (dispatch.sale &&
                (_delivered(r) || e['bankKey'] != null) &&
                !book.closed.containsKey((widget.branch, e['day'])))
              TextButton(
                onPressed: busy || offline ? null : () => reverse(e),
                child: const Text('Залруулах'),
              ),
          ],
        ),
    ]);
  }

  Widget customersView() {
    final groups = <String, List<RecordRow>>{};
    for (final row in orders) {
      final key = _field(row, ['company_id', 'companyId']);
      final reg = _field(row, ['company_register_number']);
      groups
          .putIfAbsent(
            key != null
                ? 'id:$key'
                : reg != null
                ? 'reg:$reg'
                : orderKey(row),
            () => [],
          )
          .add(row);
    }
    final customers = groups.values
        .where((rows) => rows.any((r) => matches(r, query)))
        .toList();
    int open(List<RecordRow> rows) => rows.fold(0, (sum, r) {
      final payment = status(r);
      return sum +
          (payment.remaining ??
              (payment.state == PaymentState.unpaid ? invoiceTotal(r) : 0) ??
              0);
    });
    customers.sort((a, b) => open(b).compareTo(open(a)));
    final all = customers.expand((rows) => rows).toList();
    return Column(
      children: [
        panel([
          Text(
            '${customers.length} харилцагч   ·   ${all.length} баримт   ·   Мэдэгдэж буй үлдэгдэл ${_mnt(open(all))}',
            style: const TextStyle(fontWeight: FontWeight.bold, color: green),
          ),
          const Text(
            'Худалдан авагч бүрийн хүргэгдсэн борлуулалт, зээл, төлбөрийн үлдэгдэл. Тулгаагүй дүнг үлдэгдэлд оруулаагүй.',
            style: TextStyle(color: muted),
          ),
        ]),
        Expanded(
          child: ListView.builder(
            itemCount: customers.length,
            itemBuilder: (ctx, i) {
              final rows = customers[i], r = rows.first;
              final total = rows.fold<int>(
                0,
                (s, e) => s + (invoiceTotal(e) ?? 0),
              );
              final unknown = rows
                  .where(
                    (e) =>
                        status(e).state == PaymentState.unknown ||
                        (status(e).state == PaymentState.partial &&
                            status(e).remaining == null),
                  )
                  .length;
              final buyer = _field(r, ['company_id', 'companyId']);
              return Card(
                child: ExpansionTile(
                  key: ObjectKey(r),
                  title: Text(
                    "${r['company_name'] ?? '—'} · ${r['company_register_number'] ?? ''}",
                  ),
                  subtitle: Text(
                    '${rows.length} баримт · Худалдан авалт ${_mnt(total)} · Үлдэгдэл ${_mnt(open(rows))} · Тулгах $unknown · Зээл ${rows.where((e) => e['is_loan'] == true).length}',
                  ),
                  children: [
                    if (buyer != null)
                      TextButton.icon(
                        onPressed: () => widget.onCustomer(buyer),
                        icon: const Icon(Icons.shopping_cart_outlined),
                        label: const Text('Энэ харилцагчид борлуулах'),
                      ),
                    for (final item in rows)
                      ListTile(
                        title: Text(
                          "${item['invoice_number']} · ${_mnt(invoiceTotal(item))}",
                        ),
                        subtitle: Text(
                          "${_displayApiDate(item['invoice_date'])}  ·  ${status(item).state.label}  ·  Үлдэгдэл ${_mnt(status(item).remaining)}",
                        ),
                        onTap: () => showInvoice(item),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  final actual = <String, String>{};
  String closingNote = '';
  Future<void> close() async {
    final before = book;
    final values = <String, int>{};
    for (final method in tenders.keys) {
      final amount = loanMinorUnits(actual[method] ?? '');
      if (amount == null) {
        _notice(
          context,
          'Бодит гурван дүнг бүгдийг нь оруулна уу.',
          failed: true,
        );
        return;
      }
      values[method] = amount;
    }
    final totals = before.totals(widget.branch, day);
    final diffs = [
      for (final e in tenders.entries)
        '${e.value}   ${_mnt(values[e.key])}   ·   Зөрүү ${_mnt(values[e.key]! - totals[e.key]!)}',
    ];
    if (!await confirm(
          '${widget.branchName} · $day',
          "${diffs.join('\n')}\n\nЭнэ салбарын тухайн өдрийн ПОС бүртгэлийг түгжинэ. Дараа нь төлбөр нэмэх, залруулах боломжгүй.",
          accept: 'Өдөр хаах',
        ) ||
        !mounted)
      return;
    await perform(() async {
      book = await register!.closeDay(
        widget.branch,
        day,
        before.entries.length,
        values,
        closingNote,
      );
    });
  }

  Widget closingView() {
    final branch = widget.branch;
    final saved = book.closed[(branch, day)];
    final transactions = book.activeDay(branch, day);
    final sales = orders
        .where((r) => '${r['invoice_date']}'.startsWith(day))
        .toList();
    final totals = book.totals(branch, day);
    return ListView(
      key: ValueKey((branch, day, saved != null)),
      children: [
        Wrap(
          spacing: 14,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: DateTime.parse(day),
                  firstDate: DateTime(2000),
                  lastDate: DateTime.parse(businessDay()),
                );
                if (date != null && mounted)
                  setState(() {
                    day = loanDate(date);
                    actual.clear();
                    closingNote = '';
                  });
              },
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(day),
            ),
            Text(
              'Хүргэгдсэн борлуулалт ${sales.length} · ${_mnt(sales.fold<int>(0, (s, r) => s + (invoiceTotal(r) ?? 0)))}',
            ),
          ],
        ),
        const SizedBox(height: 10),
        panel([
          Text(
            saved == null
                ? '${transactions.length} төлөлт · Кассын тулгалт'
                : "Хаасан · ${saved['actor']} · ${saved['note']}",
            style: const TextStyle(color: green, fontWeight: FontWeight.bold),
          ),
          const Text(
            'Баримтын өдрөөр борлуулалтыг, төлсөн өдрөөр ПОС-д бүртгэсэн орлогыг харуулна. Админ болон зээлийн төлөлт ороогүй.',
            style: TextStyle(color: muted),
          ),
          for (final e in tenders.entries)
            Builder(
              builder: (ctx) {
                final amount = saved == null
                    ? loanMinorUnits(actual[e.key] ?? '')
                    : saved['actual'][e.key] as int;
                return Row(
                  children: [
                    Expanded(child: Text('${e.value}\n${_mnt(totals[e.key])}')),
                    Expanded(
                      child: saved == null
                          ? TextField(
                              onChanged: (v) =>
                                  setState(() => actual[e.key] = v),
                              decoration: const InputDecoration(
                                labelText: 'Бодит дүн (₮)',
                              ),
                            )
                          : Text(_mnt(amount)),
                    ),
                    Expanded(
                      child: Text(
                        'Зөрүү  ${_mnt(amount == null ? null : amount - totals[e.key]!)}',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: amount != null && amount != totals[e.key]
                              ? errorInk
                              : green,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          if (saved == null) ...[
            TextField(
              onChanged: (v) => closingNote = v,
              decoration: const InputDecoration(labelText: 'Зөрүүний тайлбар'),
            ),
            FilledButton.icon(
              onPressed: busy || offline ? null : close,
              icon: const Icon(Icons.lock_outline),
              label: const Text('Өдөр хаах'),
            ),
          ],
        ]),
        for (final e in book.entries.reversed.where(
          (e) =>
              e['branch'] == branch && e['day'] == day && e['kind'] != 'close',
        ))
          ListTile(
            title: Text(
              e['kind'] == 'reverse'
                  ? "Залруулга · ${e['reason']}"
                  : "${e['number']} · ${tenders[e['method']] ?? 'Төлөөгүй'} · ${_mnt(e['amount'])} ${book.reversed.contains(e['id']) ? '(буцаасан)' : ''}",
            ),
            subtitle: Text("${e['actor']} · ${e['time']}"),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _TopBar(
        title: tab.label,
        subtitle:
            "${widget.branchName} · ${offline
                ? 'Холболтгүй'
                : register?.shared == true
                ? 'Дундын бүртгэл · 15 сек'
                : 'Зөвхөн энэ төхөөрөмж'}",
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: 'Олон касс нэг сүлжээнд төлбөр, өдрийн хаалт, баримтын дугаараа хуваалцана. Нэг компьютерт тохируулах шаардлагагүй.',
              child: TextButton.icon(
                onPressed: busy ? null : connect,
                icon: const Icon(Icons.folder_shared_outlined),
                label: const Text('Дундын хавтас'),
              ),
            ),
            IconButton(
              onPressed: busy ? null : load,
              tooltip: 'Шинэчлэх',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
      ),
      if (busy) const LinearProgressIndicator(),
      if (evidence.loansUnavailable)
        const Text(
          'Зээлийн үлдэгдлийг бүрэн ачаалж чадсангүй.',
          style: TextStyle(color: warningInk),
        ),
      if (offline && issue == null)
        const Text(
          'Дундын бүртгэл холбогдоогүй. Сүүлийн мэдээлэл харагдаж байна.',
          style: TextStyle(color: errorInk),
        ),
      if (issue != null)
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(issue!),
                if (tab == _FinanceTab.bank) ...[
                  const SizedBox(height: 16),
                  practiceButton(),
                ],
              ],
            ),
          ),
        )
      else
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (tab != _FinanceTab.closing &&
                    (tab != _FinanceTab.bank || statement != null)) ...[
                  TextField(
                    controller: search,
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: tab == _FinanceTab.bank
                          ? 'Гүйлгээний утга, шилжүүлэгчээр хайх'
                          : 'Баримтын №, байгууллага, регистрээр хайх',
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Expanded(
                  child: register == null
                      ? const SizedBox.shrink()
                      : switch (tab) {
                          _FinanceTab.receipts => receiptsView(),
                          _FinanceTab.bank => bankView(),
                          _FinanceTab.customers => customersView(),
                          _FinanceTab.closing => closingView(),
                        },
                ),
              ],
            ),
          ),
        ),
    ],
  );
}
