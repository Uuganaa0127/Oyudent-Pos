part of '../main.dart';

enum _DebtView {
  open('Үлдэгдэлтэй'),
  overdue('Хэтэрсэн'),
  current('Өнөөдрөөс төлөх'),
  review('Тулгах'),
  unlinked('Холбоогүй'),
  settled('Дууссан'),
  all('Бүгд');

  const _DebtView(this.label);
  final String label;
}

class _CompanyDebt {
  _CompanyDebt(this.id, this.name);
  final String id, name;
  final totals = LoanBreakdown();
  final terms = <String>[];
  int contracts = 0, nextAmount = 0;
  DateTime? nextDate, oldest;

  int get balance => totals.total - totals.paid;
  // A partial receipt on a future installment reduces what is still due.
  int get current => balance - totals.overdue - totals.unverified;

  bool matches(_DebtView view) => switch (view) {
    _DebtView.open => balance > 0,
    _DebtView.overdue => totals.overdue > 0,
    _DebtView.current => current > 0,
    _DebtView.review => totals.unverified > 0,
    _DebtView.unlinked => id.isEmpty,
    _DebtView.settled => balance == 0,
    _DebtView.all => true,
  };

  void add(Loan loan, DateTime today) {
    contracts++;
    terms.add(loan.name.toLowerCase());
    if (loan.agreement case final agreement?) {
      terms.add(agreement.borrower.toLowerCase());
      terms.add(agreement.contractNumber.toLowerCase());
    }
    for (final row in loan.rows) {
      totals.add(row, today);
      if (row.open <= 0) continue;
      if (row.due.isBefore(today)) {
        if (row.received != null &&
            (oldest == null || row.due.isBefore(oldest!))) {
          oldest = row.due;
        }
      } else if (nextDate == null || row.due.isBefore(nextDate!)) {
        nextDate = row.due;
        nextAmount = row.open;
      } else if (row.due == nextDate) {
        nextAmount += row.open;
      }
    }
  }

  static List<_CompanyDebt> group(_LoanCompanies dialog) {
    final byId = <String, _CompanyDebt>{};
    final unlinked = <_CompanyDebt>[];
    for (final loan in dialog.book.loans) {
      final id = loan.companyId;
      if (id == null || id.isEmpty) {
        // Two unlinked contracts may share a name without sharing a debtor.
        unlinked.add(_CompanyDebt('', loan.name)..add(loan, dialog.today));
      } else {
        (byId[id] ??= _CompanyDebt(
          id,
          dialog.companyName(id),
        )).add(loan, dialog.today);
      }
    }
    return [...byId.values, ...unlinked]..sort((a, b) {
      final overdue = b.totals.overdue.compareTo(a.totals.overdue);
      if (overdue != 0) return overdue;
      final balance = b.balance.compareTo(a.balance);
      return balance != 0 ? balance : a.name.compareTo(b.name);
    });
  }
}

class _LoanCompanies extends StatefulWidget {
  const _LoanCompanies({
    required this.book,
    required this.today,
    required this.companyName,
  });
  final LoanBook book;
  final DateTime today;
  final String Function(String) companyName;

  @override
  State<_LoanCompanies> createState() => _LoanCompaniesState();
}

class _LoanCompaniesState extends State<_LoanCompanies> {
  late final accounts = _CompanyDebt.group(widget);
  late _DebtView view = accounts.any((a) => a.balance > 0)
      ? _DebtView.open
      : _DebtView.all;
  String query = '';

  Widget amount(String label, int value, Color color, {String? detail}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: muted)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _loanMoney(value),
              style: TextStyle(
                fontSize: 15,
                fontFeatures: _figures,
                fontWeight: FontWeight.w700,
                color: value > 0 ? color : muted,
              ),
            ),
          ),
          if (detail != null)
            Text(
              detail,
              style: const TextStyle(
                fontSize: 12,
                color: muted,
                fontFeatures: _figures,
              ),
            ),
        ],
      );

  Widget row(_CompanyDebt account, bool wide) {
    final linked = account.id.isNotEmpty;
    final title = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                account.name,
                style: const TextStyle(
                  color: ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              Text(
                linked
                    ? '${account.contracts} гэрээ  ·  №${account.id}'
                    : 'Байгууллагатай холбоогүй',
                style: TextStyle(
                  fontSize: 12,
                  color: linked ? muted : warningInk,
                ),
              ),
              if (account.balance == 0)
                const Text(
                  'Бүрэн төлсөн',
                  style: TextStyle(
                    fontSize: 12,
                    color: _checkoutGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
        if (!wide) const Icon(Icons.chevron_right_rounded, color: green),
      ],
    );
    final fields = [
      amount(
        'Үлдэгдэл',
        account.balance,
        ink,
        detail: 'Төлсөн ${_loanMoney(account.totals.paid)}',
      ),
      amount(
        'Хугацаа хэтэрсэн',
        account.totals.overdue,
        errorInk,
        detail: account.oldest == null
            ? null
            : '${widget.today.difference(account.oldest!).inDays} хоног',
      ),
      amount(
        'Өнөөдрөөс төлөх',
        account.current,
        green,
        detail: account.nextDate == null
            ? null
            : 'Дараагийн төлөлт\n${loanDate(account.nextDate!)}  ${_loanMoney(account.nextAmount)}',
      ),
      amount(
        'Тулгах',
        account.totals.unverified,
        warningInk,
        detail: account.totals.checks == 0
            ? null
            : '${account.totals.checks} төлөлт',
      ),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: panelColor,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: lineColor),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: linked
              ? ValueKey('loan-company-${account.id}')
              : ObjectKey(account),
          onTap: () => Navigator.pop(context, account.id),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: wide
                ? Row(
                    children: [
                      Expanded(flex: 7, child: title),
                      for (final field in fields)
                        Expanded(
                          flex: 5,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: field,
                          ),
                        ),
                      const Icon(Icons.chevron_right_rounded, color: green),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      const Divider(height: 22),
                      LayoutBuilder(
                        builder: (context, box) => Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final field in fields)
                              SizedBox(
                                width: box.maxWidth < 240
                                    ? box.maxWidth
                                    : (box.maxWidth - 10) / 2,
                                child: field,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = accounts
        .where(
          (a) =>
              a.name.toLowerCase().contains(query) ||
              a.id.toLowerCase().contains(query) ||
              a.terms.any((s) => s.contains(query)),
        )
        .toList();
    final visible = matches.where((a) => a.matches(view)).toList();
    final companies = visible.where((a) => a.id.isNotEmpty).length;
    final count = visible.fold(0, (s, a) => s + a.contracts);
    final balance = visible.fold(0, (s, a) => s + a.balance);
    final overdue = visible.fold(0, (s, a) => s + a.totals.overdue);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      clipBehavior: Clip.antiAlias,
      backgroundColor: canvas,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040, maxHeight: 750),
        child: LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              Material(
                color: panelColor,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Байгууллагын зээлийн үлдэгдэл',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                        tooltip: 'Хаах',
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              key: const ValueKey('loan-company-search'),
                              onChanged: (s) => setState(
                                () => query = s.trim().toLowerCase(),
                              ),
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.search),
                                hintText:
                                    'Байгууллага, гэрээний дугаараар хайх',
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final option in _DebtView.values)
                                  ChoiceChip(
                                    key: ValueKey(
                                      'loan-company-filter-${option.name}',
                                    ),
                                    label: Text(
                                      '${option.label} · ${matches.where((a) => a.matches(option)).length}',
                                    ),
                                    showCheckmark: false,
                                    selected: view == option,
                                    selectedColor: green,
                                    labelStyle: TextStyle(
                                      color: view == option
                                          ? Colors.white
                                          : ink,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    onSelected: (_) =>
                                        setState(() => view = option),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: _rail,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: DefaultTextStyle.merge(
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  fontFeatures: _figures,
                                ),
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 12,
                                  runSpacing: 6,
                                  children: [
                                    Text(
                                      '$companies байгууллага · $count гэрээ',
                                    ),
                                    Text(
                                      'Нийт үлдэгдэл ${_loanMoney(balance)}',
                                    ),
                                    Text(
                                      'Хэтэрсэн ${_loanMoney(overdue)}',
                                      style: const TextStyle(
                                        color: Color(0xFFFFB8C6),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${loanDate(widget.today)}  ·  Төлөлт нь тодорхойгүй дүн үлдэгдэлд орно. Тулгах хүртэл хэтэрсэн дүнд тооцохгүй.',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (visible.isEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(22),
                          child: Center(
                            child: Text(
                              'Тохирох гэрээ олдсонгүй.',
                              style: TextStyle(color: muted),
                            ),
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      sliver: SliverList.builder(
                        itemCount: visible.length,
                        itemBuilder: (ctx, i) =>
                            row(visible[i], box.maxWidth >= 860),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
