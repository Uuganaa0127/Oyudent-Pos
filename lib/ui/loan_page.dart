part of '../main.dart';

String _loanMoney(int amount) => '₮${loanAmountText(amount)}';

class _BuyerLoans extends StatelessWidget {
  const _BuyerLoans({required this.loans, required this.onTap});
  final List<Loan> loans;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final today = loanToday();
    final dates =
        loans.map((l) => l.next(today)).whereType<Installment>().toList()
          ..sort((a, b) => a.due.compareTo(b.due));
    final next = dates.firstOrNull?.due;
    final due = dates.where((r) => r.due == next).fold(0, (n, r) => n + r.open);
    final unknown = loans.fold(0, (n, l) => n + l.unverified(today));
    final late = loans.fold(0, (n, l) => n + l.overdue(today));
    return TextButton.icon(
      onPressed: onTap,
      icon: const Icon(Icons.account_balance_wallet_outlined, size: 17),
      label: Text(
        [
          'Зээл (${loans.length}) • Энэ компьютер',
          if (next != null) '${loanDate(next)}  ${_loanMoney(due)}',
          if (unknown > 0) 'Тулгах $unknown',
          if (late > 0) 'Хэтэрсэн ${_loanMoney(late)}',
        ].join('  ·  '),
        style: TextStyle(fontSize: 12, color: late > 0 ? errorInk : green),
      ),
    );
  }
}

class _PosLoans extends StatefulWidget {
  const _PosLoans({
    required this.api,
    this.seller = '',
    required this.products,
    required this.settingsFile,
    required this.server,
    this.access,
    required this.book,
    required this.available,
    required this.readError,
    required this.companies,
    required this.chooseCompany,
    required this.initialCompany,
    required this.save,
  });
  final LoanBook book;
  final OyudentApi api;
  final String seller;
  final List<Product> products;
  final File? settingsFile;
  final LoanApi? server;
  final LoanAccess? access;
  final bool available, readError;
  final List<Map<String, dynamic>> companies;
  final Future<String?> Function(String?) chooseCompany;
  final String? initialCompany;
  final bool Function(LoanBook) save;
  @override
  State<_PosLoans> createState() => _PosLoansState();
}

class _PosLoansState extends State<_PosLoans> {
  bool busy = false;
  bool aiEnabled = false;
  void setAi(bool value) {
    final file = widget.settingsFile;
    if (file == null) return;
    try {
      _writeLocal(file, {'localAi': value});
      setState(() => aiEnabled = value);
    } on FileSystemException {
      if (!value) setState(() => aiEnabled = false);
      _notice(context, 'AI тохиргоог хадгалж чадсангүй.', failed: true);
    }
  }

  String query = '';
  final search = TextEditingController();
  late String? company = widget.initialCompany;
  LoanBook get book => widget.book;
  late final Timer clock;
  var today = loanToday();
  String filter = 'Бүгд';
  @override
  void initState() {
    super.initState();
    try {
      final file = widget.settingsFile;
      if (file != null && file.existsSync()) {
        aiEnabled = jsonDecode(file.readAsStringSync())['localAi'] == true;
      }
    } catch (_) {
      aiEnabled = false;
    }
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      final now = loanToday();
      if (now != today) setState(() => today = now);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && book.loans.any((l) => l.serverId != null)) run(syncLoans);
    });
  }

  @override
  void dispose() {
    search.dispose();
    clock.cancel();
    super.dispose();
  }

  String companyName(String id) {
    final row = widget.companies
        .where((c) => c['id']?.toString() == id)
        .firstOrNull;
    return row == null ? 'Байгууллага №$id' : _refName(row);
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } on FormatException catch (e) {
      if (mounted) _notice(context, e.message, failed: true);
    } catch (_) {
      if (mounted)
        _notice(
          context,
          'Зээлийн хуваарийг серверээс авч чадсангүй.',
          failed: true,
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void selectLedger({String? companyId}) {
    search.clear();
    setState(() {
      query = '';
      filter = companyId == '' ? 'Холбоогүй' : 'Бүгд';
      company = companyId == '' ? null : companyId;
    });
  }

  Future<void> readServer() async {
    if (widget.server == null || book.loans.isNotEmpty) return;
    final copy = await widget.server!.fetchBook();
    final owners = await widget.server!.companies().then<Map<String, String>?>(
      (v) => v,
      onError: (Object _) => null, // Link by name in the preview instead.
    );
    for (final loan in copy.loans) {
      loan.companyId = owners?[loan.serverId];
      // This computer's copy is separate until the cashier sends it back.
      loan.serverId = null;
    }
    if (!mounted || book.loans.isNotEmpty) return;
    await previewImport(
      copy,
      'Серверийн төлөлтийн хуулбар · Автоматаар шинэчлэгдэхгүй',
    );
  }

  Future<void> previewImport(LoanBook next, String source) async {
    if (!mounted) return;
    next.reconcile(book);
    final suggestions = suggestLoanCompanies(next, {
      for (final row in widget.companies)
        if (row['id'] != null) row['id'].toString(): _refName(row),
    });
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Зээлийн хуваарь оруулах'),
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(source, style: const TextStyle(color: muted)),
              const SizedBox(height: 14),
              Text(
                '${next.loans.length} гэрээ   ·   ${next.rowCount} төлөлт',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text('Ойрын 7 хоногт   ${_loanMoney(next.week(today))}'),
              Text('Нийтэд ороогүй хуваарь   ${next.heldCount}'),
              const SizedBox(height: 12),
              if (aiEnabled)
                _LoanAiCheck.ledger(
                  LoanOverview(next.loans, today),
                  next.heldCount,
                ),
              const Text(
                'Мэдээлэл энэ компьютерт таны бүртгэлээр хадгалагдана. Борлуулалт, барааны үлдэгдэл өөрчлөгдөхгүй.',
              ),

              if (suggestions.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Нэр таарсан байгууллага (${suggestions.length})',
                  ),
                  subtitle: const Text('Зөвхөн сонгосон байгууллагыг холбоно.'),
                  children: [
                    for (final entry in suggestions.entries)
                      StatefulBuilder(
                        builder: (context, refresh) => CheckboxListTile(
                          value: entry.key.companyId == entry.value,
                          title: Text(entry.key.name),
                          subtitle: Text(companyName(entry.value)),
                          onChanged: (checked) => refresh(
                            () => entry.key.companyId = checked == true
                                ? entry.value
                                : null,
                          ),
                        ),
                      ),
                  ],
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
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Оруулах'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    if (widget.save(next)) {
      setState(() {
        company = null;
        filter = 'Бүгд';
        query = '';
        search.clear();
      });
      _notice(context, '${next.loans.length} гэрээг хадгаллаа.');
    }
  }

  Future<void> editDraft([LoanDraft? draft]) async {
    if (!widget.available || widget.readError) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LoanDraftEditor(
        draft: draft,
        products: widget.products,
        seller: widget.seller == '—' ? '' : widget.seller,
        companies: widget.companies,
        initialCompany: company,
        chooseCompany: widget.chooseCompany,
        save: (value, confirm) {
          final next = book.saveDraft(value);
          return widget.save(confirm ? next.confirmDraft(value.id) : next);
        },
      ),
    );
    if (!mounted || confirmed == null) return;
    setState(() {
      company = null;
      filter = 'Бүгд';
      query = '';
      search.clear();
    });
    _notice(
      context,
      confirmed
          ? 'Зээлийг энэ компьютерийн төлөлтөд бүртгэлээ.'
          : 'Нооргийг энэ компьютер дээр хадгаллаа.',
    );
  }

  Future<void> link(Loan loan, {bool unlink = false}) async {
    final id = unlink ? null : await widget.chooseCompany(loan.companyId);
    if (!mounted || (!unlink && id == null)) return;
    if (loan.serverId case final serverId?) {
      final server = widget.server;
      if (server == null || access?.linkCompany != true) {
        _notice(
          context,
          'Серверийн гэрээг байгууллагатай холбох эрх алга.',
          failed: true,
        );
        return;
      }
      await run(() async {
        await server.linkCompany(serverId, id);
        await syncLoans();
      });
      return;
    }
    final old = loan.companyId;
    loan.companyId = id;
    if (!widget.save(book)) loan.companyId = old;
  }

  Future<void> payment(Installment row, {bool markPaid = false}) async {
    final result = await showDialog<(int?, DateTime?)>(
      context: context,
      builder: (_) => _LoanReceiptDialog(row, markPaid: markPaid),
    );
    if (!mounted || result == null) return;
    final previous = (row.received, row.paidDate);
    try {
      row.recordPayment(result.$1, result.$2, loanToday());
      if (!widget.save(book)) {
        row.received = previous.$1;
        row.paidDate = previous.$2;
      }
    } on FormatException catch (e) {
      _notice(context, e.message, failed: true);
    }
  }

  Widget installment(Loan loan, Installment row, Installment? next) {
    final sent = loan.serverId != null;
    final paid = row.open == 0;
    final partial = !paid && (row.received ?? 0) > 0;
    return _LoanInstallmentTile(
      row,
      today,
      next,
      leading: Tooltip(
        message: paid ? 'Төлөлт засах' : 'Бүтэн төлснөөр тэмдэглэх',
        child: Checkbox(
          tristate: true,
          value: partial ? null : paid,
          activeColor: partial ? warningInk : _checkoutGreen,
          onChanged: busy
              ? null
              : (_) =>
                    sent ? openServerLoan(loan) : payment(row, markPaid: !paid),
        ),
      ),
      trailing: const Icon(Icons.edit_outlined, size: 18),
      onTap: busy ? null : () => sent ? openServerLoan(loan) : payment(row),
    );
  }

  Widget contract(Loan loan, Installment? next) {
    final source = book.review.where((r) => r.first == loan.source).firstOrNull;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: panelColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: lineColor),
      ),
      child: ExpansionTile(
        key: PageStorageKey(loan),
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          loan.name,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Wrap(
            spacing: 20,
            runSpacing: 5,
            children: [
              _LoanCheckpoints(loan, today),
              if (loan.serverId != null)
                const Text(
                  'Серверт хадгалсан',
                  style: TextStyle(color: violet, fontWeight: FontWeight.w600),
                ),
              if (loan.companyId != null)
                Text(
                  companyName(loan.companyId!),
                  style: const TextStyle(color: aquaGlow),
                ),
              if (loan.checkDates)
                const Text('Огноог шалгах', style: TextStyle(color: errorInk)),
            ],
          ),
        ),
        children: [
          if (loan.agreement case final agreement?) ...[
            ListTile(
              title: Text(
                [
                  if (agreement.seller.isNotEmpty) agreement.seller,
                  loanDate(agreement.agreementDate),
                ].join('  ·  '),
              ),
              subtitle: Text(
                [
                  if (agreement.phone.isNotEmpty) agreement.phone,
                  if (agreement.description.isNotEmpty) agreement.description,
                  if (agreement.productText.isNotEmpty) agreement.productText,
                  'Нийт үнэ ${_loanMoney(agreement.total)}   ·   Урьдчилгаа ${_loanMoney(agreement.downPayment)}',
                ].join('\n'),
              ),
            ),
          ],
          if (source?.last != null)
            ListTile(
              leading: const Icon(Icons.info_outline, color: warningInk),
              title: Text(source!.last.toString()),
            ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 14,
            children: [
              Text('Хуваарийн нийт   ${_loanMoney(loan.total)}'),
              if (loan.agreement case final agreement?)
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => _printLoanDraft(context, agreement),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Ноорог хэвлэх'),
                ),
              OutlinedButton.icon(
                onPressed: busy || widget.companies.isEmpty
                    ? null
                    : () => link(loan),
                icon: const Icon(Icons.link),
                label: Text(
                  loan.companyId == null
                      ? 'Байгууллагатай холбох'
                      : 'Байгууллага солих',
                ),
              ),
              if (loan.companyId != null)
                TextButton(
                  onPressed: busy ? null : () => link(loan, unlink: true),
                  child: const Text('Холбоос салгах'),
                ),
            ],
          ),
          const Divider(),
          for (final row in loan.rows) installment(loan, row, next),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final next = {for (final loan in book.loans) loan: loan.next(today)};
    final last = DateTime.utc(2200);
    final scoped = book.loans.where((l) {
      if (company != null && l.companyId != company) return false;
      final linked = l.companyId == null ? '' : companyName(l.companyId!);
      final number =
          book.review.where((r) => r.first == l.source).firstOrNull?[1] ?? '';
      return '${l.name} $linked $number ${l.agreement?.productText ?? ''}'
          .toLowerCase()
          .contains(query);
    }).toList();
    final data = LoanOverview(scoped, today);
    final visible =
        scoped.where((l) {
          return switch (filter) {
            'Төлсөн' => l.paid > 0,
            'Төлөөгүй' => l.rows.any((r) => r.received != null && r.open > 0),
            'Хүлээгдэж буй' => l.rows.any(
              (r) => r.received == null && !r.due.isBefore(today),
            ),
            '7 хоног' => (next[l]?.due ?? last).difference(today).inDays < 7,
            'Тулгах' => l.unverified(today) > 0,
            'Хэтэрсэн' => l.overdue(today) > 0,
            'Холбоогүй' => l.companyId == null,
            _ => true,
          };
        }).toList()..sort((a, b) {
          final order = (next[a]?.due ?? last).compareTo(next[b]?.due ?? last);
          return order != 0 ? order : a.name.compareTo(b.name);
        });
    final held = book.excluded.map((r) => r.first).toSet();
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 14,
          runSpacing: 12,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Зээлийн гэрээ',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
                Text(
                  '${loanDate(today)}   ·   Зээлийн төлөлт',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Tooltip(
                  message:
                      'Зөвхөн энэ компьютер дээр гэрээний хуваарийг шалгана',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Local AI',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Switch(
                        key: const ValueKey('local-loan-ai'),
                        value: aiEnabled,
                        activeThumbColor: Colors.white,
                        activeTrackColor: violet,
                        inactiveTrackColor: const Color(0xFF9AACBF),
                        inactiveThumbColor: Colors.white,
                        onChanged: widget.settingsFile == null ? null : setAi,
                      ),
                    ],
                  ),
                ),

                FilledButton.icon(
                  onPressed: busy || !widget.available || widget.readError
                      ? null
                      : () => editDraft(),
                  icon: const Icon(Icons.add),
                  label: const Text(
                    'Шинэ зээл',
                    style: TextStyle(fontFamily: 'Segoe UI'),
                  ),
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('loan-report-import'),
                  onPressed: busy || !widget.available || widget.readError
                      ? null
                      : () => run(importReport),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Тайлан импортлох'),
                ),
                if (canUpload && unsent.isNotEmpty)
                  OutlinedButton.icon(
                    key: const ValueKey('loan-upload'),
                    onPressed: busy ? null : uploadLoans,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text('Серверт илгээх (${unsent.length})'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('loan-companies'),
                  onPressed: busy || book.loans.isEmpty ? null : showCompanies,
                  icon: const Icon(Icons.domain_outlined),
                  label: const Text('Байгууллагын үлдэгдэл'),
                ),
                OutlinedButton.icon(
                  onPressed: busy || !widget.available || widget.readError
                      ? null
                      : () => run(
                          () => _reviewDriveLoans(
                            context,
                            widget.book,
                            editDraft,
                            widget.seller,
                            aiEnabled,
                            loadCompanies,
                          ),
                        ),
                  icon: const Icon(Icons.folder_open_outlined),
                  label: const Text('Гэрээ шалгах'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (busy) const LinearProgressIndicator(),
        if (aiEnabled && book.loans.isNotEmpty)
          _LoanAiCheck.ledger(data, book.heldCount),
        if (aiEnabled && book.loans.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Local AI асаалттай. “Гэрээ шалгах” хэсгээс AI шалгалт хийнэ үү.',
              style: TextStyle(color: violet, fontSize: 13),
            ),
          ),
        if (widget.readError)
          const Text(
            'Энэ компьютерт хадгалсан зээлийн мэдээллийг уншиж чадсангүй.',
            style: TextStyle(color: errorInk),
          ),
        if (!widget.available)
          const Text('Хуваарь оруулахын тулд POS бүртгэлээрээ нэвтэрнэ үү.'),
        if (book.drafts.isNotEmpty)
          _LoanDraftList(
            drafts: book.drafts,
            enabled: !busy && widget.available && !widget.readError,
            onOpen: editDraft,
          ),
        if (book.loans.isEmpty && book.drafts.isEmpty) ...[
          _LoanDashboard(data),
          const SizedBox(height: 12),
          if (widget.server != null && !widget.readError && widget.available)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: busy ? null : () => run(readServer),
                icon: const Icon(Icons.cloud_download_outlined),
                label: const Text('Серверийн хуваарийг энэ компьютерт авах'),
              ),
            ),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(30),
              child: Column(
                children: [
                  Icon(Icons.calendar_month_outlined, size: 44, color: green),
                  SizedBox(height: 16),
                  Text(
                    'Зээлийн гэрээ үүсгэх',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                  ),
                  SizedBox(height: 12),
                  Text(
                    '“Шинэ зээл” товчоор гэрээний ноорог үүсгэж төлөлтийн хуваарийг бүртгэнэ үү.',
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Гэрээг байгууллагатай холбосны дараа борлуулалт хийхэд төлөлтийн мэдээлэл харагдана.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted),
                  ),
                ],
              ),
            ),
          ),
        ] else if (book.loans.isNotEmpty) ...[
          _LoanDashboard(
            data,
            filter: filter,
            onSelect: (v) => setState(() => filter = v),
          ),
          const SizedBox(height: 12),
          if (held.isNotEmpty)
            ExpansionTile(
              title: Text(
                'Нийтэд ороогүй хуваарь (${held.length})',
                style: const TextStyle(color: warningInk, fontSize: 14),
              ),
              children: [
                for (final name in held)
                  ListTile(
                    title: Text('$name'),
                    subtitle: Text(
                      book.review
                              .where((r) => r.first == name)
                              .firstOrNull
                              ?.last
                              ?.toString() ??
                          'Тусдаа',
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 12),
          TextField(
            controller: search,
            onChanged: (s) => setState(() => query = s.toLowerCase().trim()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Нэр, гэрээ, байгууллага, бараа, серийн дугаар',
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (company != null)
                InputChip(
                  label: Text(companyName(company!)),
                  onDeleted: () => setState(() => company = null),
                ),
              for (final value in [
                'Бүгд',
                'Төлсөн',
                'Төлөөгүй',
                'Хүлээгдэж буй',
                '7 хоног',
                'Тулгах',
                'Хэтэрсэн',
                'Холбоогүй',
              ])
                ChoiceChip(
                  label: Text(value),
                  selected: filter == value,
                  onSelected: (_) => setState(() => filter = value),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (visible.isEmpty) const Text('Тохирох гэрээ олдсонгүй.'),
          for (final loan in visible) contract(loan, next[loan]),
        ],
      ],
    );
  }
}

class _LoanReceiptDialog extends StatefulWidget {
  const _LoanReceiptDialog(this.row, {required this.markPaid});
  final Installment row;
  final bool markPaid;

  @override
  State<_LoanReceiptDialog> createState() => _LoanReceiptDialogState();
}

class _LoanReceiptDialogState extends State<_LoanReceiptDialog> {
  Installment get row => widget.row;
  late final amount = TextEditingController(
    text: widget.markPaid
        ? loanAmountText(row.amount)
        : row.received == null
        ? ''
        : loanAmountText(row.received!),
  );
  DateTime? picked;

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final blank = amount.text.trim().isEmpty;
    final value = loanMinorUnits(amount.text);
    final invalid = !blank && (value == null || value > row.amount);
    final positive = !invalid && (value ?? 0) > 0;
    // Preserve the original date when opening an existing payment. The
    // cashier must choose a date explicitly for an undated legacy payment.
    final date = !positive
        ? null
        : picked ?? (value == row.received ? row.paidDate : loanToday());
    Widget shortcut(String label, int? total) => ChoiceChip(
      label: Text(label),
      selected: !invalid && total == value,
      onSelected: (_) => setState(() {
        amount.text = total == null ? '' : loanAmountText(total);
        if ((total ?? 0) == 0) picked = null;
      }),
    );
    return AlertDialog(
      scrollable: true,
      title: const Text('Төлөлт бүртгэх'),
      content: SizedBox(
        width: 455,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Төлөх огноо  ${loanDate(row.due)}    ·    ${_loanMoney(row.amount)}',
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                shortcut('Бүтэн төлсөн', row.amount),
                shortcut('Төлөөгүй (0 ₮)', 0),
                shortcut('Баталгаажаагүй', null),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: amount,
              autofocus: !widget.markPaid,
              decoration: InputDecoration(
                labelText: 'Нийт төлсөн дүн (₮)',
                errorText: invalid ? 'Төлөх дүнг шалгана уу.' : null,
                helperText: positive && value != row.amount
                    ? 'Хэсэгчлэн төлсөн  ·  Үлдэгдэл ${_loanMoney(row.amount - value!)}'
                    : 'Хэсэгчлэн төлсөн бол нийт авсан дүнг оруулна уу.',
                helperMaxLines: 2,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (positive) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today_outlined, size: 17),
                label: Text(
                  'Төлсөн огноо   ${date == null ? "Сонгох" : loanDate(date)}',
                ),
                onPressed: () async {
                  final chosen = await _chooseLoanDate(
                    context,
                    date == null ? '' : loanDate(date),
                    past: true,
                  );
                  if (mounted && chosen != null)
                    setState(() => picked = parseLoanDate(chosen));
                },
              ),
            ],
            if ((row.received ?? 0) > 0 && row.received != value) ...[
              const SizedBox(height: 8),
              Text(
                'Өмнө бүртгэсэн ${_loanMoney(row.received!)} дүнг солино.',
                style: const TextStyle(color: warningInk),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Болих'),
        ),
        FilledButton(
          onPressed: invalid || (positive && date == null)
              ? null
              : () => Navigator.pop(context, (value, date)),
          child: const Text('Хадгалах'),
        ),
      ],
    );
  }
}

class _LoanCheckpoints extends StatelessWidget {
  const _LoanCheckpoints(this.loan, this.today);
  final Loan loan;
  final DateTime today;
  @override
  Widget build(BuildContext context) {
    final next = loan.next(today);
    final unknown = loan.unverified(today);
    final late = loan.overdue(today);
    final since = loan.overdueSince(today);
    final paidDate = loan.lastPaidDate;
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        Text(
          next == null
              ? 'Дараагийн тов байхгүй'
              : 'Дараагийн   ${loanDate(next.due)}   ${_loanMoney(next.open)}',
          style: const TextStyle(color: green, fontWeight: FontWeight.w700),
        ),
        Text('Хуваарийн үлдэгдэл   ${_loanMoney(loan.recordedBalance)}'),
        if (loan.rows.any((r) => r.received != null))
          Text(
            'Төлсөн   ${_loanMoney(loan.paid)}',
            style: const TextStyle(color: _checkoutGreen),
          ),
        if (loan.paid > 0)
          Text(
            paidDate == null
                ? 'Төлсөн огноо тодорхойгүй'
                : 'Сүүлийн төлөлт   ${loanDate(paidDate)}',
          ),
        if (unknown > 0)
          Text('Тулгах $unknown', style: const TextStyle(color: warningInk)),
        if (since != null)
          Text(
            'Хэтэрсэн   ${_loanMoney(late)}  ·  Эхний тов ${loanDate(since)}',
            style: const TextStyle(color: errorInk),
          ),
      ],
    );
  }
}

class _LoanInstallmentTile extends StatelessWidget {
  const _LoanInstallmentTile(
    this.row,
    this.today,
    this.next, {
    this.leading,
    this.trailing,
    this.onTap,
    this.name,
  });
  final Installment row;
  final DateTime today;
  final Installment? next;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final received = row.received;
    final paid = row.open == 0;
    final partial = !paid && (received ?? 0) > 0;
    final late = !paid && row.due.isBefore(today) && received != null;
    final upcoming = !paid && row.due == next?.due;
    final date = row.paidDate;
    final color = paid
        ? _checkoutGreen
        : late || received == 0
        ? errorInk
        : partial || row.due.isBefore(today)
        ? warningInk
        : upcoming
        ? green
        : muted;
    return ListTile(
      leading: leading,
      title: Wrap(
        spacing: 16,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (name != null)
            Text(name!, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(loanDate(row.due)),
          Text(
            _loanMoney(row.amount),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            [
              if (upcoming) 'Дараагийн',
              if (late) ...[
                partial ? 'Хэсэгчлэн төлсөн' : 'Төлөөгүй',
                '${today.difference(row.due).inDays} хоног хэтэрсэн',
              ] else
                row.status(today),
            ].join('  ·  '),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
      subtitle: Text(
        [
          if ((received ?? 0) > 0) ...[
            'Төлсөн ${_loanMoney(received!)}',
            date == null
                ? 'Огноо тодорхойгүй'
                : 'Төлсөн огноо ${loanDate(date)}',
          ],
          if (!paid && received != null) 'Үлдэгдэл ${_loanMoney(row.open)}',
          if (received == null) 'Төлөлт баталгаажаагүй',
          if (row.note.isNotEmpty) row.note,
        ].join('  ·  '),
      ),

      trailing: trailing,
      onTap: onTap,
    );
  }
}
