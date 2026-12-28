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
    super.key,
    required this.api,
    this.accountId,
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
  final String? accountId;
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
  String? syncStatus;
  bool offline = false;
  _LoanTab get scope =>
      context.dependOnInheritedWidgetOfExactType<_LoanScope>()?.mode ??
      _LoanTab.local;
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
    aiEnabled = _loanAiEnabled(widget.settingsFile);
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      final now = loanToday();
      if (now != today) setState(() => today = now);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.server != null &&
          widget.available &&
          !widget.readError &&
          book.lastSyncedAt == null) {
        run(downloadLoans);
      }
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

  void refreshSync(VoidCallback update) => setState(update);

  Future<void> editDraft([LoanDraft? draft, LoanImportItem? original]) async {
    if (!widget.available || widget.readError) return;
    final confirmed = await _editLocalDraft(
      context,
      widget,
      draft,
      company,
      original: original,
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
        await downloadLoans();
      });
      return;
    }
    final old = loan.companyId;
    loan.companyId = id;
    if (!widget.save(book)) loan.companyId = old;
  }

  Future<void> payment(
    Loan loan,
    Installment row, {
    bool markPaid = false,
  }) async {
    final before = book;
    final pending = book.pendingFor(loan, row);
    if (pending?.attempted == true) {
      await resolvePending(pending!);
      return;
    }
    final result = await showDialog<(int?, DateTime?)>(
      context: context,
      builder: (_) => _LoanReceiptDialog(row, markPaid: markPaid),
    );
    if (!mounted || result == null || !identical(before, book)) return;
    final previous = (row.received, row.paidDate);
    try {
      if (loan.serverId != null) {
        if (access?.mark != true) return;
        final next = queueLoanPayment(before, loan, row, result.$1, result.$2);
        if (widget.save(next))
          _notice(
            context,
            next.pendingFor(
                      next.loans.firstWhere((l) => l.serverId == loan.serverId),
                      row,
                    ) ==
                    null
                ? 'Төлөлт серверийн дүнтэй ижил байна.'
                : 'Энэ компьютерт хадгаллаа. “Синк хийх” үед серверт илгээнэ.',
          );
        return;
      }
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
    final editable =
        !busy &&
        widget.available &&
        !widget.readError &&
        (loan.serverId == null || access?.mark == true);
    final queued = book.pendingFor(loan, row);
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
          onChanged: editable
              ? (_) => payment(loan, row, markPaid: !paid)
              : null,
        ),
      ),
      trailing: queued != null
          ? IconButton(
              tooltip: 'Синк хүлээж буй төлөлтийг сервертэй тулгах',
              icon: const Icon(Icons.sync_problem, color: warningInk),
              onPressed: busy ? null : () => resolvePending(queued),
            )
          : editable
          ? const Icon(Icons.edit_outlined, size: 18)
          : null,
      onTap: editable ? () => payment(loan, row) : null,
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
        key: PageStorageKey(loan.serverId ?? loan.source),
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
                )
              else
                const Text(
                  'Дотоод гэрээ',
                  style: TextStyle(color: muted, fontWeight: FontWeight.w600),
                ),
              if (book.hasPending(loan))
                const Text(
                  'Синк хүлээж байна',
                  style: TextStyle(
                    color: warningInk,
                    fontWeight: FontWeight.w700,
                  ),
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
          if (book.originalFor(loan) case final ref?)
            widget.originalActions(ref),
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
                onPressed:
                    busy || widget.companies.isEmpty || book.hasPending(loan)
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
                  onPressed: busy || book.hasPending(loan)
                      ? null
                      : () => link(loan, unlink: true),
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
    final mode = scope;
    final serverOnly = mode == _LoanTab.contracts;
    final localOnly = mode == _LoanTab.local && widget.server != null;
    final scoped = book.loans.where((l) {
      if (serverOnly && l.serverId == null || localOnly && l.serverId != null)
        return false;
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
      padding: const EdgeInsets.all(16),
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
                if (widget.server != null && !widget.readError)
                  FilledButton.icon(
                    key: const ValueKey('loan-sync'),
                    onPressed: busy ? null : synchronize,
                    icon: const Icon(Icons.sync, size: 18),
                    label: const Text('Синк хийх'),
                  ),
                if (widget.accountId != null)
                  _LoanUnlockSetting(
                    accountId: widget.accountId,
                    access: widget.access,
                    signedIn: widget.api.token.isNotEmpty,
                  ),
                if (widget.server != null && !localOnly)
                  OutlinedButton.icon(
                    key: const ValueKey('loan-word-excel'),
                    onPressed: busy || widget.readError
                        ? null
                        : () => run(() async {
                            if (await _wordImport(context, widget) && mounted)
                              await downloadLoans();
                          }),
                    icon: const Icon(Icons.upload_file_outlined, size: 18),
                    label: const Text('Word → Excel'),
                  ),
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
                OutlinedButton.icon(
                  key: const ValueKey('loan-companies'),
                  onPressed: busy || book.loans.isEmpty ? null : showCompanies,
                  icon: const Icon(Icons.domain_outlined),
                  label: const Text('Байгууллагын үлдэгдэл'),
                ),
                Tooltip(
                  message: 'Word → Excel · Энэ компьютерт хадгална. “Синк хийх” үед серверт илгээнэ. JSON тайланг нээнэ.',
                  child: OutlinedButton.icon(
                    key: const ValueKey('loan-check-agreements'),
                    onPressed: busy || !widget.available || widget.readError
                        ? null
                        : () => run(
                            () => _reviewDriveLoans(
                              context,
                              widget,
                              editDraft,
                              aiEnabled,
                              loadCompanies,
                            ),
                          ),
                    icon: const Icon(Icons.folder_open_outlined),
                    label: const Text('Гэрээ шалгах'),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (busy) const LinearProgressIndicator(),
        if (widget.server != null ||
            book.lastSyncedAt != null ||
            book.pending.isNotEmpty)
          syncBanner(),
        if (aiEnabled && book.loans.isNotEmpty)
          _LoanAiCheck.ledger(data, book.heldCount),
        if (aiEnabled && book.loans.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Local AI асаалттай. Word файл оруулах үед хуваарийг энэ компьютер дээр шалгана.',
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
        if (!serverOnly && held.isNotEmpty) heldSchedules(held),
        if (book.loans.isEmpty && book.drafts.isEmpty && held.isEmpty) ...[
          _LoanDashboard(data),
          const SizedBox(height: 12),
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
          ExpansionTile(
            initiallyExpanded:
                widget.server == null && book.lastSyncedAt == null,
            tilePadding: EdgeInsets.zero,
            title: Text(
              '${scoped.length} гэрээ   ·   Нийт ${_loanMoney(scoped.fold<int>(0, (n, l) => n + l.total))}   ·   Төлсөн ${_loanMoney(scoped.fold<int>(0, (n, l) => n + l.paid))}',
            ),
            leading: const Icon(Icons.bar_chart_rounded, color: violet),
            children: [
              _LoanDashboard(
                data,
                filter: filter,
                onSelect: (v) => setState(() => filter = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
        if (!serverOnly && book.drafts.isNotEmpty)
          _LoanDraftList(
            drafts: book.drafts,
            source: widget,
            enabled: !busy && widget.available && !widget.readError,
            onOpen: editDraft,
          ),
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
    final outstanding = loan.rows.where((r) => r.open > 0).toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    final first = outstanding.firstOrNull;
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        Text(
          next == null
              ? first == null
                    ? 'Бүрэн төлсөн'
                    : 'Эхний үлдсэн тов   ${loanDate(first.due)}   ${_loanMoney(first.open)}'
              : 'Дараагийн   ${loanDate(next.due)}   ${_loanMoney(next.open)}',
          style: const TextStyle(color: green, fontWeight: FontWeight.w700),
        ),
        Text('Хуваарийн үлдэгдэл   ${_loanMoney(loan.recordedBalance)}'),
        Text(
          '${loan.rows.length - outstanding.length}/${loan.rows.length} төлөлт',
        ),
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
