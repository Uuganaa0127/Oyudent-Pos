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
    final balance = loans.fold(0, (n, l) => n + l.recordedBalance);
    final lateDates =
        loans.map((l) => l.overdueSince(today)).whereType<DateTime>().toList()
          ..sort();
    return TextButton.icon(
      onPressed: onTap,
      icon: const Icon(Icons.account_balance_wallet_outlined, size: 17),
      label: Text(
        [
          'Зээл (${loans.length}) • Энэ компьютер',
          if (next != null) '${loanDate(next)}  ${_loanMoney(due)}',
          if (unknown > 0) 'Тулгах $unknown',
          if (late > 0)
            'Хэтэрсэн ${_loanMoney(late)} · ${today.difference(lateDates.first).inDays} хоног',
          'Үлдэгдэл ${_loanMoney(balance)}',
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
    this.currentBook,
    required this.available,
    required this.readError,
    required this.companies,
    required this.chooseCompany,
    required this.initialCompany,
    required this.save,
  });
  final LoanBook book;
  final LoanBook Function()? currentBook;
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
  String? recentAgreementId;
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
  String? filter;
  bool chartOpen = false;
  _LoanTab? previousScope;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (previousScope != scope) {
      previousScope = scope;
      filter = null;
      chartOpen = false;
    }
  }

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
      filter = companyId == '' ? 'Холбоогүй' : null;
      company = companyId == '' ? null : companyId;
    });
  }

  void refreshSync(VoidCallback update) => setState(update);

  Future<void> editDraft([LoanDraft? draft, LoanImportItem? original]) async {
    if (!widget.available || widget.readError) return;
    LoanDraft? saved;
    final confirmed = await _editLocalDraft(
      context,
      widget,
      draft,
      company,
      original: original,
      onSaved: (d) => saved = d,
    );
    if (!mounted || confirmed == null) return;
    setState(() {
      recentAgreementId = confirmed ? saved?.id : null;
      company = null;
      filter = null;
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

  Widget contract(Loan loan, Installment? next, List<Object?>? source) {
    final due = next?.due == today;
    final dueRows = due
        ? loan.rows.where((r) => r.due == today && r.open > 0).toList()
        : const <Installment>[];
    final canPay =
        dueRows.length == 1 &&
        !busy &&
        widget.available &&
        !widget.readError &&
        (loan.serverId == null || access?.mark == true);
    final pending = book.hasPending(loan);
    final since = loan.overdueSince(today);
    final unverified = loan.unverified(today);
    final paidDate = loan.lastPaidDate;
    final balance = loan.recordedBalance;
    final tone = due ? const Color(0xFF1757B8) : muted;
    Widget amount(String label, int value, Color color) => Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: muted,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          _loanMoney(value),
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 16,
            fontFeatures: _figures,
          ),
        ),
      ],
    );
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          loan.name,
          style: const TextStyle(
            fontSize: 15,
            color: ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        DefaultTextStyle(
          style: Theme.of(context).textTheme.bodySmall!
              .copyWith(color: muted, fontSize: 12),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    loan.serverId == null
                        ? Icons.computer_outlined
                        : Icons.cloud_done_outlined,
                    color: muted,
                    size: 14,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    loan.serverId == null
                        ? 'Дотоод гэрээ'
                        : 'Серверт хадгалсан',
                  ),
                ],
              ),
              if (loan.companyId != null) Text(companyName(loan.companyId!)),
              if (pending)
                const Text(
                  'Синк хүлээж байна',
                  style: TextStyle(
                    color: warningInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (loan.checkDates)
                const Text('Огноог шалгах', style: TextStyle(color: errorInk)),
              if (loan.paid > 0) Text('Төлсөн ${_loanMoney(loan.paid)}'),
              if (paidDate != null)
                Text('Сүүлийн төлөлт   ${loanDate(paidDate)}'),
              if (loan.paid > 0 && paidDate == null)
                const Text('Төлсөн огноо тодорхойгүй'),
              if (unverified > 0)
                Text(
                  'Тулгах $unverified',
                  style: const TextStyle(color: warningInk),
                ),
              if (since != null)
                Text(
                  '${today.difference(since).inDays} хоног · ${_loanMoney(loan.overdue(today))} хэтэрсэн',
                  style: const TextStyle(
                    color: errorInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final amounts = Wrap(
      spacing: 24,
      runSpacing: 10,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (next != null)
          amount(
            due
                ? 'Өнөөдрийн төлбөр'
                : '${loanDate(next.due)} · ${next.due.difference(today).inDays} хоног',
            next.open,
            tone,
          )
        else if (balance == 0)
          const Text(
            'Бүрэн төлсөн',
            style: TextStyle(
              color: _checkoutGreen,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        amount('Хуваарийн үлдэгдэл', balance, ink),
        if (canPay)
          FilledButton.tonalIcon(
            key: ValueKey('loan-due-payment-${loan.serverId ?? loan.source}'),
            style: FilledButton.styleFrom(
              foregroundColor: const Color(0xFF1757B8),
              backgroundColor: const Color(0xFFEAF2FF),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            onPressed: () => payment(loan, dueRows.single),
            icon: const Icon(Icons.add_card_outlined, size: 17),
            label: const Text('Бүртгэх'),
          ),
        if (dueRows.length > 1)
          Text(
            '${dueRows.length} төлөлт',
            style: const TextStyle(color: warningInk, fontSize: 12),
          ),
      ],
    );
    return Card(
      key: ValueKey('loan-contract-${loan.serverId ?? loan.source}'),
      margin: const EdgeInsets.only(bottom: 9),
      color: Colors.white,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: due ? const Color(0xFFBBD3F9) : lineColor),
      ),
      child: ExpansionTile(
        key: PageStorageKey(loan.serverId ?? loan.source),
        shape: const Border(),
        collapsedShape: const Border(),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        title: LayoutBuilder(
          builder: (_, constraints) {
            if (constraints.maxWidth < 760)
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [name, const SizedBox(height: 10), amounts],
              );
            return Row(
              children: [
                Expanded(flex: 5, child: name),
                const SizedBox(width: 16),
                Flexible(
                  flex: 6,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: amounts,
                  ),
                ),
              ],
            );
          },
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
                  if (agreement.lenderDirector.isNotEmpty)
                    'Зээлдүүлэгчийн захирал · ${agreement.lenderDirector}',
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
              Text(
                '${loan.rows.where((r) => r.open == 0).length}/${loan.rows.length} төлөлт',
              ),
              if (loan.agreement case final agreement?)
                _LoanWordButton(agreement, source: widget, enabled: !busy),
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
    final last = DateTime.utc(2200);
    final mode = scope;
    final todayFirst =
        mode == _LoanTab.agenda ||
        (mode == _LoanTab.all && widget.api.token.isEmpty);
    final openOrderDues = context
        .dependOnInheritedWidgetOfExactType<_LoanScope>()
        ?.openOrderDues;
    final serverOnly = mode == _LoanTab.contracts;
    final localOnly = mode == _LoanTab.local && widget.server != null;
    final recent = recentAgreementId == null
        ? null
        : book.loans
              .where((loan) => loan.agreement?.id == recentAgreementId)
              .firstOrNull
              ?.agreement;
    final sources = {
      for (final row in book.review)
        if (row.isNotEmpty) row.first: row,
    };
    final scoped = book.loans.where((l) {
      if (serverOnly && l.serverId == null || localOnly && l.serverId != null)
        return false;
      if (company != null && l.companyId != company) return false;
      if (query.isEmpty) return true;
      final linked = l.companyId == null ? '' : companyName(l.companyId!);
      final source = sources[l.source];
      final number = source != null && source.length > 1 ? source[1] : '';
      return '${l.name} $linked $number ${l.agreement?.productText ?? ''}'
          .toLowerCase()
          .contains(query);
    }).toList();
    final next = {for (final loan in scoped) loan: loan.next(today)};
    // Loan.next sums the open portions of all installments on the same day.
    // A partial receipt only reduces its own installment. Paid rows are skipped.
    final dues = [
      for (final r in next.values)
        if (r != null && r.due == today) r,
    ];
    final active =
        filter ?? (todayFirst && dues.isNotEmpty ? 'Өнөөдөр' : 'Бүгд');
    final data = LoanOverview(scoped, today);
    final visible =
        scoped.where((l) {
          return switch (active) {
            'Өнөөдөр' => next[l]?.due == today,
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
          if (order != 0) return order;
          if (next[a]?.due == today) {
            final amount = next[b]!.open.compareTo(next[a]!.open);
            if (amount != 0) return amount;
          }
          return a.name.compareTo(b.name);
        });
    final held = book.excluded.map((r) => r.first).toSet();
    final upcoming = <Loan>[
      if (todayFirst && filter == null && active == 'Өнөөдөр' && query.isEmpty)
        for (final loan in scoped)
          if (next[loan] case final due?
              when due.due.isAfter(today) &&
                  due.due.difference(today).inDays <= 7)
            loan,
    ]..sort((a, b) => next[a]!.due.compareTo(next[b]!.due));
    return ListView(
      key: ValueKey('loan-ledger-${mode.name}'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 14,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Зээлийн гэрээ',
                  style: TextStyle(
                    fontSize: 23,
                    color: ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  loanDate(today),
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.server != null && !widget.readError)
                  TextButton.icon(
                    key: const ValueKey('loan-sync'),
                    onPressed: busy ? null : synchronize,
                    icon: const Icon(Icons.sync, size: 18),
                    label: const Text('Синк хийх'),
                  ),
                Tooltip(
                  message:
                      'Word, Excel эсвэл JSON тайланг энэ компьютерт шалгана.',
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
                              importReport,
                            ),
                          ),
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: const Text('Гэрээ шалгах'),
                  ),
                ),
                FilledButton.icon(
                  onPressed: busy || !widget.available || widget.readError
                      ? null
                      : () => editDraft(),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text('Шинэ зээл'),
                ),
              ],
            ),
          ],
        ),
        if (recent != null)
          Card(
            color: activeSurface,
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  Text(
                    'Гэрээ бүртгэгдлээ · ${recent.source} · ${loanDate(recent.agreementDate)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  _LoanWordButton(
                    recent,
                    source: widget,
                    enabled: !busy,
                    recent: true,
                  ),
                  IconButton(
                    tooltip: 'Хаах',
                    onPressed: () => setState(() => recentAgreementId = null),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.server != null && !localOnly)
              TextButton.icon(
                key: const ValueKey('loan-word-excel'),
                onPressed: busy || widget.readError
                    ? null
                    : () => run(() async {
                        if (await _wordImport(context, widget) && mounted)
                          await downloadLoans();
                      }),
                icon: const Icon(Icons.file_present_outlined, size: 17),
                label: const Text('Word → Excel'),
              ),
            TextButton.icon(
              key: const ValueKey('loan-report-import'),
              onPressed: busy || !widget.available || widget.readError
                  ? null
                  : () => run(importReport),
              icon: const Icon(Icons.upload_file_outlined, size: 17),
              label: const Text('Тайлан импортлох'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('loan-companies'),
              style: OutlinedButton.styleFrom(
                side: BorderSide.none,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: busy || book.loans.isEmpty ? null : showCompanies,
              icon: const Icon(Icons.domain_outlined, size: 17),
              label: const Text('Байгууллагын үлдэгдэл'),
            ),
            if (widget.accountId != null)
              _LoanUnlockSetting(
                accountId: widget.accountId,
                access: widget.access,
                signedIn: widget.api.token.isNotEmpty,
              ),
            Tooltip(
              message: 'Зөвхөн энэ компьютер дээр гэрээний хуваарийг шалгана',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Local AI',
                    style: TextStyle(
                      color: muted,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Transform.scale(
                    scale: .78,
                    child: Switch(
                      key: const ValueKey('local-loan-ai'),
                      value: aiEnabled,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      activeThumbColor: Colors.white,
                      activeTrackColor: const Color(0xFF1757B8),
                      inactiveTrackColor: const Color(0xFF9AACBF),
                      inactiveThumbColor: Colors.white,
                      onChanged: widget.settingsFile == null ? null : setAi,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (busy) const LinearProgressIndicator(),
        if (widget.server != null ||
            book.lastSyncedAt != null ||
            book.pending.isNotEmpty)
          syncBanner(),
        if (todayFirst && widget.available && !widget.readError)
          _LoanTodaySummary(
            data: data,
            dueCount: dues.length,
            amount: dues.fold<int>(0, (total, row) => total + row.open),
            orderLink: openOrderDues,
            pending: busy && widget.server != null && book.lastSyncedAt == null,
            local: widget.server == null || offline,
            hasRecords: book.loans.isNotEmpty,
            restricted: query.isNotEmpty || company != null,
          ),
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
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: search,
                  onChanged: (s) =>
                      setState(() => query = s.toLowerCase().trim()),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Нэр, гэрээ, байгууллага, бараа, серийн дугаар',
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            tooltip: 'Хайлт арилгах',
                            onPressed: () => setState(() {
                              search.clear();
                              query = '';
                            }),
                          ),
                    isDense: true,
                    fillColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              if (!todayFirst && MediaQuery.sizeOf(context).width > 1120)
                Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: Text(
                    '${data.contracts} гэрээ   ·   Үлдэгдэл  ${_loanMoney(data.total.total - data.total.paid)}',
                    style: const TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              TextButton.icon(
                onPressed: () => setState(() => chartOpen = !chartOpen),
                icon: Icon(
                  chartOpen ? Icons.expand_less : Icons.bar_chart_rounded,
                  size: 20,
                ),
                label: const Text('График'),
              ),
            ],
          ),
          if (chartOpen)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _LoanDashboard(
                data,
                filter: active,
                onSelect: (v) => setState(() => filter = v),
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
                'Өнөөдөр',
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
                  key: ValueKey('loan-filter-$value'),
                  label: Text(value),
                  selected: active == value,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 6,
                  ),
                  backgroundColor: Colors.white,
                  side: BorderSide(
                    color: active == value
                        ? const Color(0xFF1757B8)
                        : lineColor,
                  ),
                  selectedColor: const Color(0xFF1757B8),
                  labelStyle: TextStyle(
                    fontFamily: 'Segoe UI',
                    color: active == value ? Colors.white : ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) => setState(() => filter = value),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (visible.isEmpty) const Text('Тохирох гэрээ олдсонгүй.'),
          for (final loan in visible)
            Builder(
              key: ObjectKey(loan),
              builder: (_) => contract(loan, next[loan], sources[loan.source]),
            ),
          if (upcoming.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 12, 0, 10),
              child: Row(
                children: [
                  const Icon(Icons.event_outlined, color: muted, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    'Дараагийн 7 хоног  ·  ${upcoming.length} гэрээ',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
            for (final loan in upcoming)
              Builder(
                key: ObjectKey(loan),
                builder: (_) =>
                    contract(loan, next[loan], sources[loan.source]),
              ),
          ],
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

/// The agreement total and the order feed have different sources. Never add
/// the order amounts to a contract balance or imply that a cached sum is live.
class _LoanTodaySummary extends StatelessWidget {
  const _LoanTodaySummary({
    required this.data,
    required this.dueCount,
    required this.amount,
    required this.orderLink,
    required this.pending,
    required this.local,
    required this.hasRecords,
    required this.restricted,
  });
  final LoanOverview data;
  final int dueCount, amount;
  final VoidCallback? orderLink;
  final bool pending, local, hasRecords, restricted;

  @override
  Widget build(BuildContext context) {
    const mint = Color(0xFF66E0BF);
    const secondary = Color(0xFFC4D2E6);
    const detail = TextStyle(
      color: secondary,
      fontSize: 12,
      fontWeight: FontWeight.w500,
    );
    final balance = data.total.total - data.total.paid;
    Widget metric(String label, String value, {Color color = Colors.white}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: detail),
            const SizedBox(height: 5),
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                fontFeatures: _figures,
              ),
            ),
          ],
        );
    return Container(
      key: const ValueKey('loan-agenda'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: const Color(0xFF112342),
        borderRadius: BorderRadius.circular(17),
      ),
      child: Wrap(
        spacing: 24,
        runSpacing: 15,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E4057),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  dueCount > 0
                      ? Icons.event_available_outlined
                      : Icons.calendar_today_outlined,
                  color: mint,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        if (local) 'Дотоод бүртгэл' else 'Хадгалсан хуваарь',
                        if (restricted) 'Шүүлттэй',
                        if (dueCount > 0) 'Өнөөдөр $dueCount гэрээ',
                      ].join('  ·  '),
                      style: detail,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      pending
                          ? 'Хуваарь шинэчилж байна…'
                          : dueCount > 0
                          ? _loanMoney(amount)
                          : 'Өнөөдөр төлөх гэрээ алга',
                      key: const ValueKey('loan-due-total'),
                      style: TextStyle(
                        color: dueCount > 0 ? mint : Colors.white,
                        fontSize: dueCount > 0 && !pending ? 25 : 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: _figures,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (hasRecords)
            Wrap(
              spacing: 26,
              runSpacing: 12,
              children: [
                metric('Нийт гэрээ', '${data.contracts}'),
                metric('Хуваарийн үлдэгдэл', _loanMoney(balance)),
                if (data.total.overdue > 0)
                  metric(
                    'Хэтэрсэн дүн',
                    _loanMoney(data.total.overdue),
                    color: const Color(0xFFFFBB9C),
                  ),
                if (data.total.checks > 0)
                  metric(
                    'Тулгах мөр',
                    '${data.total.checks}',
                    color: const Color(0xFFFFDDA7),
                  ),
              ],
            ),
          if (orderLink != null)
            TextButton.icon(
              onPressed: orderLink,
              style: TextButton.styleFrom(
                foregroundColor: mint,
                backgroundColor: const Color(0xFF1E4057),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                textStyle: const TextStyle(
                  fontFamily: 'Segoe UI',
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: const Text('Өнөөдрийн захиалгыг харах'),
            ),
        ],
      ),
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
        if (next != null)
          Text(
            next.due == today
                ? 'Өнөөдөр төлөх'
                : '${next.due.difference(today).inDays} хоногийн дараа',
            style: const TextStyle(color: green),
          ),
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
            'Хэтэрсэн   ${_loanMoney(late)}  ·  Эхний тов ${loanDate(since)}  ·  ${today.difference(since).inDays} хоног',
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
        : late
        ? errorInk
        : partial || row.due.isBefore(today)
        ? warningInk
        : upcoming
        ? const Color(0xFF1757B8)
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
              if (upcoming) row.due == today ? 'Өнөөдөр' : 'Дараагийн',
              if (late) ...[
                partial ? 'Хэсэгчлэн төлсөн' : 'Төлөөгүй',
                '${today.difference(row.due).inDays} хоног хэтэрсэн',
              ] else if (!paid && !partial && row.due.isAfter(today))
                'Хүлээгдэж буй'
              else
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
