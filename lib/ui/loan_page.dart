part of '../main.dart';

String _loanMoney(int amount) => '₮${_money(amount / 100)}';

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
    required this.book,
    required this.available,
    required this.readError,
    required this.companies,
    required this.chooseCompany,
    required this.initialCompany,
    required this.save,
  });
  final LoanBook book;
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
  String query = '';
  late String? company = widget.initialCompany;
  LoanBook get book => widget.book;
  late final Timer clock;
  var today = loanToday();
  String filter = 'Бүгд';
  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      final now = loanToday();
      if (now != today) setState(() => today = now);
    });
  }

  @override
  void dispose() {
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
          'Excel файлыг унших эсвэл хадгалах боломжгүй байна.',
          failed: true,
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importTracker() async {
    final files = await FilePicker.platform.pickFiles(
      dialogTitle: 'Зээлийн хуваарь оруулах',
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    if (!mounted || files == null) return;
    final file = files.files.single;
    final bytes = file.bytes;
    if (bytes == null) throw const FormatException('Файл хоосон байна.');
    final next = await compute(readLoanTracker, bytes);
    if (!mounted) return;
    final updates = next.reconcile(book);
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
              Text(file.name, style: const TextStyle(color: muted)),
              const SizedBox(height: 14),
              Text(
                '${next.loans.length} гэрээ   ·   ${next.rowCount} төлөлт',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text('Ойрын 7 хоногт   ${_loanMoney(next.week(today))}'),
              Text('Нийтэд ороогүй хуваарь   ${next.heldCount}'),
              const SizedBox(height: 12),
              const Text(
                'Мэдээлэл энэ компьютерт таны бүртгэлээр хадгалагдана. Борлуулалт, барааны үлдэгдэл өөрчлөгдөхгүй.',
              ),
              if (book.loans.isNotEmpty)
                const Text('Өмнөх хуваарийг энэ файлаар солино.'),
              if (updates.kept > 0)
                Text('Өмнө оруулсан ${updates.kept} төлөлтийг хадгална.'),
              if (updates.conflicts > 0)
                Text(
                  '${updates.conflicts} төлөлтийн дүн зөрсөн. Excel дэх дүнг ашиглана.',
                  style: const TextStyle(color: errorInk),
                ),
              if (updates.replaced > 0)
                Text(
                  '${updates.replaced} гэрээ өөрчлөгдсөн эсвэл байхгүй байна. Тэдгээрийн хуучин төлөлт, байгууллагын холбоос арилна. Эхлээд Excel хуулбар хадгална уу.',
                  style: const TextStyle(color: errorInk),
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
              if (widget.readError)
                const Text(
                  'Уншиж чадаагүй өмнөх файлыг солино.',
                  style: TextStyle(color: errorInk),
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
            child: Text(
              book.loans.isEmpty && !widget.readError ? 'Оруулах' : 'Солих',
            ),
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
      });
      _notice(context, '${next.loans.length} гэрээг хадгаллаа.');
    }
  }

  Future<void> exportTracker() => _saveLoanExcel(context, book);

  Future<void> link(Loan loan, {bool unlink = false}) async {
    final id = unlink ? null : await widget.chooseCompany(loan.companyId);
    if (!mounted || (!unlink && id == null)) return;
    final old = loan.companyId;
    loan.companyId = id;
    if (!widget.save(book)) loan.companyId = old;
  }

  Future<void> payment(Installment row) async {
    final form = GlobalKey<FormState>();
    var value = row.received == null ? '' : _money(row.received! / 100);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(loanDate(row.due)),
        content: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Төлөх дүн  ${_loanMoney(row.amount)}'),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: value,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Нийт төлсөн дүн (₮)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (s) => value = s.trim(),
                validator: (s) {
                  if (s == null || s.trim().isEmpty) return null;
                  final amount = loanMinorUnits(s);
                  return amount == null || amount > row.amount
                      ? 'Төлөх дүнг шалгана уу.'
                      : null;
                },
              ),
              const SizedBox(height: 10),
              const Text(
                'Төлөөгүй бол 0 оруулна. Баталгаажаагүй бол хоосон үлдээнэ.',
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('Хадгалах'),
          ),
        ],
      ),
    );
    if (mounted && accepted == true) {
      final old = row.received;
      row.received = loanMinorUnits(value);
      if (!widget.save(book)) row.received = old;
    }
  }

  Widget metric(String title, String value, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: panelColor,
      border: Border.all(color: lineColor),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: muted, fontSize: 12)),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ],
    ),
  );

  Widget contract(Loan loan, Installment? next) {
    final unknown = loan.unverified(today);
    final late = loan.overdue(today);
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
              Text(
                next == null
                    ? 'Дараагийн тов байхгүй'
                    : '${loanDate(next.due)}   ${_loanMoney(next.open)}',
                style: const TextStyle(
                  color: green,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text('Хуваарийн үлдэгдэл   ${_loanMoney(loan.scheduled(today))}'),
              if (unknown == 0 && loan.rows.any((r) => r.received != null))
                Text('Бүртгэлээр үлдсэн   ${_loanMoney(loan.recordedBalance)}'),
              if (unknown > 0)
                Text(
                  'Тулгах $unknown',
                  style: const TextStyle(color: warningInk),
                ),
              if (late > 0)
                Text(
                  'Хэтэрсэн ${_loanMoney(late)}',
                  style: const TextStyle(color: errorInk),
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
          for (final row in loan.rows)
            ListTile(
              title: Text('${loanDate(row.due)}     ${_loanMoney(row.amount)}'),
              subtitle: Text(
                [
                  row.status(today),
                  if (row.received != null)
                    'Төлсөн ${_loanMoney(row.received!)}',
                  if (row.note.isNotEmpty) row.note,
                ].join('  ·  '),
              ),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: busy ? null : () => payment(row),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final next = {for (final loan in book.loans) loan: loan.next(today)};
    final last = DateTime.utc(2200);
    final visible =
        book.loans.where((l) {
          if (company != null && l.companyId != company) return false;
          final linked = l.companyId == null ? '' : companyName(l.companyId!);
          final number =
              book.review.where((r) => r.first == l.source).firstOrNull?[1] ??
              '';
          if (!'${l.name} $linked $number'.toLowerCase().contains(query))
            return false;
          return switch (filter) {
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
                  'Зээлийн төлөлт',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
                Text(
                  '${loanDate(today)}   ·   Энэ компьютер дээр хадгална',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (book.loans.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => run(exportTracker),
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('Excel татах'),
                  ),
                FilledButton.icon(
                  onPressed: busy || !widget.available
                      ? null
                      : () => run(importTracker),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Excel оруулах'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (busy) const LinearProgressIndicator(),
        if (widget.readError)
          const Text(
            'Хадгалсан тайланг уншиж чадсангүй. Excel хуулбараа шалгана уу.',
            style: TextStyle(color: errorInk),
          ),
        if (!widget.available)
          const Text('Хуваарь оруулахын тулд POS бүртгэлээрээ нэвтэрнэ үү.'),
        if (book.loans.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(30),
              child: Column(
                children: [
                  Icon(Icons.calendar_month_outlined, size: 44, color: green),
                  SizedBox(height: 16),
                  Text(
                    'Oyudent-Loan-Tracker.xlsx',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Excel оруулах товчоор файлаа сонгоно уу. POS нь Төлөлт хуудаснаас дараагийн огноо, төлөх дүн, хуваарийн үлдэгдлийг тооцно.',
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
          )
        else ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              metric('Нийт гэрээ', '${book.loans.length}', ink),
              metric('Ойрын 7 хоногт', _loanMoney(book.week(today)), green),
              metric(
                'Хуваарийн үлдэгдэл',
                _loanMoney(
                  book.loans.fold(0, (n, l) => n + l.scheduled(today)),
                ),
                aquaGlow,
              ),
              metric(
                'Тулгах төлөлт',
                '${book.loans.fold<int>(0, (n, l) => n + l.unverified(today))}',
                warningInk,
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Хуваарийн үлдэгдэлд өнөөдрөөс эхлэх төлбөрүүд орно. Хоосон төлөлтийг тулгана. Мөр дээр дарж төлсөн дүнг оруулна уу.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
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
            key: ObjectKey(book),
            onChanged: (s) => setState(() => query = s.toLowerCase().trim()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Нэр, гэрээний дугаар эсвэл байгууллага',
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

Uint8List _exportLoans((Uint8List, LoanBook, DateTime) args) {
  final (template, book, today) = args;
  return loanExcel(
    template,
    book.loans,
    today,
    review: book.review,
    excluded: book.excluded,
  );
}

Future<void> _saveLoanExcel(
  BuildContext context,
  LoanBook book, {
  bool server = false,
}) async {
  final today = loanToday();
  final template = await rootBundle.load('assets/loan_template.xlsx');
  if (!context.mounted) return;
  final data = template.buffer.asUint8List(
    template.offsetInBytes,
    template.lengthInBytes,
  );
  final payload = (data, book, loanToday());
  final bytes = await compute(_exportLoans, payload);
  if (!context.mounted) return;
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Зээлийн тайлан хадгалах',
    fileName: 'Oyudent-${server ? 'Server' : 'Loans'}-${loanDate(today)}.xlsx',
    type: FileType.custom,
    allowedExtensions: ['xlsx'],
    bytes: bytes,
  );
  if (context.mounted && path != null)
    _notice(context, 'Excel тайлан хадгалагдлаа.');
}
