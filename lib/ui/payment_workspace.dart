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
  List<RecordRow> orders = [];
  Map<String, InvoicePayment> loans = {};
  String? issue;
  String query = '', day = businessDay();
  final search = TextEditingController();
  Statement? statement;
  bool hideRecorded = false;
  BankMatcher? _matcher;
  RegisterSnapshot? _indexedBook;
  BankMatcher get matcher {
    if (_matcher == null || _indexedBook != book) {
      _matcher = BankMatcher(orders, book);
      _indexedBook = book;
    }
    return _matcher!;
  }

  bool busy = false, offline = false, loansFailed = false;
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

  Future<List<RecordRow>> fetch() async {
    final response = await widget.api.get(
      '/order/list?no_paginate=1&sort=-created_at,-id',
    );
    final companies = {
      for (final c in widget.companies)
        if (c['id'] != null) c['id'].toString(): c,
    };
    return _asMapList(response, requiredList: true)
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
        .where(
          (r) =>
              r['branch_id']?.toString() == widget.branch &&
              _delivered(r) &&
              r['is_internal_transfer'] != true &&
              _destinationBranch(r, widget.branches) == null,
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
      loansFailed = false;
      loans = {};
      if (rows.any((r) => r['is_loan'] == true)) {
        try {
          loans = paymentsByOrder(await LoanApi(widget.api).orderList());
        } catch (_) {
          loansFailed = true;
        }
      }
      if (!mounted) return;
      setState(() {
        register = source;
        book = snapshot;
        orders = rows;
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

  InvoicePayment status(RecordRow r) =>
      loans[r['id']?.toString()] ??
      book.payment(r, shared: register?.shared == true) ??
      InvoicePayment.read(r);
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
    final original = book;
    final due = original.due(row);
    if (due == null || due == 0 || busy || offline) return;
    String method = tx == null ? 'cash' : 'bank';
    String input = ((tx?.amount ?? due) / 100).toStringAsFixed(2);
    final date = tx?.day ?? businessDay();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final amount = method == 'unpaid' ? 0 : loanMinorUnits(input);
          final valid =
              method == 'unpaid' ||
              (amount != null && amount > 0 && amount <= due);
          return AlertDialog(
            title: Text(
              tx == null ? 'Төлбөр бүртгэх' : 'Банкны гүйлгээ тулгах',
            ),
            content: SizedBox(
              width: 430,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _invoiceLabel(row),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${widget.branchName} · $date\nБаримтын дүн ${_mnt(invoiceTotal(row))}   Үлдэгдэл ${_mnt(due)}',
                    ),
                    const SizedBox(height: 14),
                    if (tx != null)
                      Text(
                        '${tx.sourceLabel} · ${tx.dateTime} · ${invoiceVatLabel(row)}\n'
                        '${tx.payer}  ${tx.memo}\n${tx.reference}  ${_mnt(tx.amount)}',
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    else ...[
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final e in {
                            ...tenders,
                            if (original.records(row).isEmpty)
                              'unpaid': 'Төлөөгүй',
                          }.entries)
                            ChoiceChip(
                              label: Text(e.value),
                              selected: method == e.key,
                              onSelected: (_) => update(() => method = e.key),
                            ),
                        ],
                      ),
                      if (method != 'unpaid')
                        TextFormField(
                          initialValue: input,
                          onChanged: (v) => update(() => input = v),
                          decoration: const InputDecoration(
                            labelText: 'Хүлээн авсан дүн (₮)',
                          ),
                        ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      valid
                          ? 'Бүртгэсний дараах үлдэгдэл ${_mnt(due - amount!)}'
                          : 'Дүнг шалгана уу.',
                      style: TextStyle(color: valid ? green : errorInk),
                    ),
                    Text(
                      '${register!.shared ? 'Дундын бүртгэл' : 'Зөвхөн энэ төхөөрөмж'} · Админ системд илгээхгүй.',
                      style: const TextStyle(color: muted),
                    ),
                    if (tx != null)
                      const Text(
                        'Банкны эх хуулга, данс, дүн, баримтыг тулгаж баталгаажуулна уу.',
                        style: TextStyle(color: warningInk),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Болих'),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Баталгаажуулах'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;
    await perform(() async {
      final detail = await widget.api.orderDetails(row['id'].toString());
      final current = <String, dynamic>{...row, ...detail};
      if (detail['id']?.toString() != row['id'].toString() ||
          !_delivered(detail) ||
          _destinationBranch(current, widget.branches) != null ||
          (invoiceTotal(detail) != null &&
              invoiceTotal(detail) != invoiceTotal(row)) ||
          invoiceStamp(current) != invoiceStamp(row) ||
          !eligibleInvoice(current))
        throw const FormatException(
          'Баримтын дүн эсвэл төлөв өөрчлөгдсөн байна. Дахин ачаална уу.',
        );
      if (!mounted) return;
      book = await register!.record(
        current,
        revision: original.entries.length,
        day: date,
        amount: method == 'unpaid' ? 0 : loanMinorUnits(input)!,
        method: method,
        bankKey: tx?.dayKey,
        bankEventKey: tx?.key,
      );
      if (mounted) _notice(context, 'Төлбөрийн бүртгэл шинэчлэгдлээ.');
    });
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
                                  "${reasons[r] ?? 'Гараар сонгох'} · Үлдэгдэл ${_mnt(book.due(r))} · ${invoiceVatLabel(r)}"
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

  Widget bankView() {
    final data = statement;
    final rows =
        data?.deposits
            .where(
              (t) =>
                  (!hideRecorded ||
                      !t.recorded(book) ||
                      t.legacyOverlap(book)) &&
                  '${t.memo} ${t.payer} ${t.reference} ${t.sourceLabel} ${t.dateTime}'
                      .toLowerCase()
                      .contains(query),
            )
            .toList() ??
        <Deposit>[];
    final seen = <String>{};
    final duplicates = <String>{
      for (final t in data?.deposits ?? <Deposit>[])
        if (!seen.add(t.key)) t.key,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: busy ? null : importFile,
              icon: const Icon(Icons.upload_file),
              label: const Text('Хуулга оруулах'),
            ),
            if (data != null) ...[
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
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            data == null
                ? 'Нэг эсвэл хэд хэдэн хуулгыг зэрэг сонгоно уу. XLSX (эхний хуудас), UTF-8 CSV, текстэн PDF · Зөвхөн ₮. Эх файлыг илгээхгүй.'
                : 'НӨАТ-тай болон НӨАТ-гүй зарлага · Утга дахь баримтын №, регистр, нэр, дүнг шалгана уу. Баталгаажуулсны дараа бүртгэнэ.',
            style: const TextStyle(color: muted),
          ),
        ),
        Expanded(
          child: data == null
              ? const Center(
                  child: Text(
                    'Хуулга оруулсны дараа тохирох баримтыг санал болгоно.',
                  ),
                )
              : rows.isEmpty
              ? const Center(child: Text('Шүүлтэд тохирох гүйлгээ алга.'))
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (ctx, i) {
                    final t = rows[i];
                    final saved = t.recorded(book);
                    final best = saved ? <Suggestion>[] : matcher.rank(t);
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
                      else if (saved)
                        const Text(
                          'Бүртгэгдсэн',
                          style: TextStyle(color: green),
                        )
                      else ...[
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
                              : '${_invoiceLabel(best.first.row)} • ${best.first.reason} · ${invoiceVatLabel(best.first.row)}',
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

  Widget receiptsView() {
    final rows = orders.where((r) => matches(r, query)).toList();
    return rows.isEmpty
        ? const Center(
            child: Text('Энэ салбарт тохирох хүргэгдсэн борлуулалт алга.'),
          )
        : ListView.builder(
            itemCount: rows.length,
            itemBuilder: (ctx, i) {
              final r = rows[i], payment = status(r), due = book.due(r);
              return panel([
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _invoiceLabel(r),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    _PaymentBadge(payment),
                    if ((payment.shared || payment.local) &&
                        InvoicePayment.hasEvidence(r))
                      const Text(
                        'Админ системд төлөгдөөгүй',
                        style: TextStyle(color: warningInk),
                      ),
                    if (r['is_loan'] == true)
                      const Text('Зээлийн хуваариар төлнө'),
                  ],
                ),
                Text(
                  "${_displayApiDate(r['invoice_date'])} · Нийт ${_mnt(invoiceTotal(r))} · Үлдэгдэл ${_mnt(payment.remaining)}",
                ),
                if (book.records(r).isNotEmpty && due == null)
                  const Text(
                    'Баримт эсвэл серверийн төлөв өөрчлөгдсөн. Бүртгэлээ тулгана уу.',
                    style: TextStyle(color: warningInk),
                  ),
                for (final e in book.records(r))
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        "${e['day']}  ·  ${tenders[e['method']] ?? 'Төлөөгүй'}  ${_mnt(e['amount'])}  ·  ${e['actor']}",
                      ),
                      if (!book.closed.containsKey((widget.branch, e['day'])))
                        TextButton(
                          onPressed: busy || offline ? null : () => reverse(e),
                          child: const Text('Залруулах'),
                        ),
                    ],
                  ),
                if (due != null && due > 0)
                  OutlinedButton.icon(
                    onPressed: busy || offline ? null : () => record(r),
                    icon: const Icon(Icons.add),
                    label: const Text('Төлбөр бүртгэх'),
                  ),
              ]);
            },
          );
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
            'Зөвхөн хүргэгдсэн борлуулалт. Тулгаагүй дүнг үлдэгдэлд оруулаагүй.',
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
                        onTap: () => perform(() async {
                          final data = await widget.api.orderDetails(
                            item['id'].toString(),
                          );
                          if (mounted)
                            await showDialog<void>(
                              context: context,
                              builder: (_) => _OrderDetails(
                                api: widget.api,
                                id: item['id'].toString(),
                                order: data,
                                startEditing: false,
                              ),
                            );
                        }),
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
            TextButton.icon(
              onPressed: busy ? null : connect,
              icon: const Icon(Icons.folder_shared_outlined),
              label: const Text('Дундын хавтас'),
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
      if (loansFailed)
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
        Expanded(child: Center(child: Text(issue!)))
      else
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (tab != _FinanceTab.closing) ...[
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
