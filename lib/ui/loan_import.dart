part of '../main.dart';

extension _LoanReportActions on _PosLoansState {
  Future<LoanCompanyDirectory> loadCompanies() async {
    // /company/ref can omit registrations and contact numbers. Enrich only
    // known IDs and keep matching entirely local, including the Word text.
    final directory = [...widget.companies];
    final ids = directory
        .map((row) => row['id']?.toString())
        .whereType<String>()
        .toSet();
    try {
      final result = await widget.api.get(
        '/company/list?no_paginate=1',
        limit: const Duration(seconds: 8),
      );
      directory.addAll(
        _asMapList(result).where((c) => ids.contains(c['id']?.toString())),
      );
    } on Exception {
      // A cashier can still choose a company from the cached reference list.
    }
    return LoanCompanyDirectory(directory);
  }

  Future<void> showCompanies() async {
    final id = await showDialog<String>(
      context: context,
      builder: (_) =>
          _LoanCompanies(book: book, today: today, companyName: companyName),
    );
    if (!mounted || id == null) return;
    selectLedger(companyId: id);
  }

  Future<void> importReport() async {
    if (!widget.available || widget.readError) return;
    try {
      final access = context.findAncestorStateOfType<_PosShellState>()?.access;
      final prepared = _loanSidecar('loan-review.json');
      final hasReview =
          (access?.loans == true || access?.upload == true) &&
          await prepared.exists();
      if (!mounted) return;
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: 'Зээлийн тайлан эсвэл гэрээ сонгох',
        initialDirectory: hasReview ? prepared.parent.path : null,
        type: FileType.custom,
        allowedExtensions: ['docx', 'pdf', 'json'],
        allowMultiple: true,
        lockParentWindow: true,
      );
      if (!mounted || picked == null || picked.files.isEmpty) return;
      if (picked.files.length > 100)
        throw const FormatException('Нэг удаад 100 хүртэл файл сонгоно уу.');
      final items = <LoanImportItem>[];
      final seller = widget.seller == '—' ? '' : widget.seller;
      int totalBytes = 0;
      for (final file in picked.files) {
        if (!mounted) return;
        totalBytes += file.size;
        if (totalBytes > 64 * 1024 * 1024)
          throw const FormatException(
            'Сонгосон файлын нийт хэмжээ 64 МБ-аас их байна.',
          );
        try {
          if (file.size > loanFileLimit || file.size <= 0)
            throw const FormatException(
              'Хоосон эсвэл 12 МБ-аас том файл байна.',
            );
          final path = file.path;
          final bytes =
              file.bytes ??
              (path == null ? null : await File(path).readAsBytes());
          if (bytes == null)
            throw const FormatException('Файлыг уншиж чадсангүй.');
          final records = file.name.toLowerCase().endsWith('.pdf')
              ? [
                  LoanImportItem.reviewed(
                    await parseLoanPdf(bytes, file.name),
                    seller,
                  ),
                ]
              : await compute(parseLoanFile, (
                  file: (name: file.name, bytes: bytes),
                  seller: seller,
                ));
          if (records.isEmpty)
            throw const FormatException('Гэрээний хуваарь олдсонгүй.');
          items.addAll(records);
        } catch (error) {
          items.add(
            LoanImportItem(
              file.name,
              problem: error is FormatException ? error.message : 'Файлыг нээж чадсангүй. Word, тексттэй PDF эсвэл зээлийн JSON тайлан сонгоно уу.',
            ),
          );
        }
        if (items.length > loanBatchLimit)
          throw const FormatException(
            'Нэг удаад 2000 хүртэл гэрээ сонгоно уу.',
          );
      }
      if (!mounted) return;
      final directory = items.any((e) => e.loan != null || e.draft != null)
          ? await loadCompanies()
          : LoanCompanyDirectory([]);
      if (!mounted) return;
      final choices = previewLoanReport(book, items, directory);
      final result = await showDialog<Object>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _LoanImportPreview(
          choices: choices,
          today: today,
          companyName: companyName,
          chooseCompany: widget.chooseCompany,
        ),
      );
      if (!mounted || result == null) return;
      if (result is LoanDraft) {
        await editDraft(result);
        return;
      }
      if (result != true) return;
      final next = appendLoanReport(book, choices);
      final count = next.loans.length - book.loans.length;
      if (!widget.save(next)) return;
      selectLedger();
      final linked = choices
          .where((c) => c.selected && c.companyId != null)
          .length;
      _notice(
        context,
        '$count гэрээ нэмлээ. Байгууллагатай холбосон $linked · Холбоогүй ${count - linked}',
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Зээлийн тайланг оруулж чадсангүй. Файлаа шалгаад дахин сонгоно уу.',
      );
    }
  }
}

class _LoanImportPreview extends StatefulWidget {
  const _LoanImportPreview({
    required this.choices,
    required this.today,
    required this.companyName,
    required this.chooseCompany,
  });
  final List<LoanImportChoice> choices;
  final DateTime today;
  final String Function(String) companyName;
  final Future<String?> Function(String?) chooseCompany;

  @override
  State<_LoanImportPreview> createState() => _LoanImportPreviewState();
}

class _LoanImportPreviewState extends State<_LoanImportPreview> {
  String query = '';
  bool needsReview = false;

  Future<void> choose(LoanImportChoice choice) async {
    final id = await widget.chooseCompany(choice.companyId);
    if (!mounted || id == null) return;
    setState(() {
      choice.companyId = id;
      if (choice.eligible && choice.item.warnings.isEmpty)
        choice.selected = true;
    });
  }

  bool review(LoanImportChoice c) =>
      !c.eligible || c.companyId == null || c.item.warnings.isNotEmpty;

  Widget row(LoanImportChoice choice, int index) {
    final item = choice.item;
    final loan = item.loan;
    final company = choice.companyId;
    final name = company == null ? null : widget.companyName(company);
    final status = choice.duplicate
        ? 'Бүртгэлтэй эсвэл давхардсан гэрээ'
        : item.problem ??
              (company == null
                  ? (choice.match.companyId == null
                        ? choice.match.reason
                        : 'Холбоогүй')
                  : company == choice.match.companyId
                  ? choice.match.reason
                  : 'Гараар сонгосон');
    final editable =
        item.draft != null && !choice.duplicate && widget.choices.length == 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: panelColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: choice.selected ? const Color(0xFFA3C7FC) : lineColor,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  key: ValueKey('loan-import-choice-$index'),
                  value: choice.selected,
                  onChanged: !choice.eligible
                      ? null
                      : (v) => setState(() => choice.selected = v == true),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        loan?.name ?? item.label,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
                      if (item.label != loan?.name && loan != null)
                        Text(
                          item.label,
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                      if (loan == null && item.borrower.isNotEmpty)
                        Text(
                          item.borrower,
                          style: const TextStyle(color: muted),
                        ),
                      if (item.registration.isNotEmpty || item.phone.isNotEmpty)
                        Text(
                          [
                            if (item.registration.isNotEmpty)
                              'РД ${item.registration}',
                            if (item.phone.isNotEmpty) item.phone,
                          ].join('  ·  '),
                          style: const TextStyle(color: muted, fontSize: 13),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        status,
                        style: TextStyle(
                          color: review(choice) ? warningInk : _checkoutGreen,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      for (final warning in item.warnings)
                        Text(
                          warning,
                          style: const TextStyle(
                            color: warningInk,
                            fontSize: 13,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if ((choice.eligible || editable) && !choice.duplicate)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 2,
                children: [
                  if (name != null)
                    InputChip(
                      avatar: const Icon(Icons.business, size: 16),
                      label: Text(name, overflow: TextOverflow.ellipsis),
                      onDeleted: () => setState(() {
                        choice.companyId = null;
                        choice.selected = false;
                      }),
                    ),
                  if (name == null && choice.match.candidates.isNotEmpty)
                    Text(
                      'Боломжит нэр · ${choice.match.candidates.take(3).map((id) => "${widget.companyName(id)} №$id").join(', ')}',
                      style: const TextStyle(color: muted),
                    ),
                  TextButton.icon(
                    key: ValueKey('loan-import-company-$index'),
                    onPressed: () => choose(choice),
                    icon: const Icon(Icons.link, size: 18),
                    label: Text(
                      name == null ? 'Байгууллага сонгох' : 'Байгууллага солих',
                    ),
                  ),
                  if (editable)
                    TextButton.icon(
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      onPressed: () => Navigator.pop(
                        context,
                        item.draft!.withCompany(company),
                      ),
                      label: const Text('Ноорогт засах'),
                    ),
                ],
              ),
            if (loan != null && !choice.duplicate) ...[
              const Divider(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Төлсөн ${_loanMoney(loan.paid)}',
                      style: const TextStyle(color: _checkoutGreen),
                    ),
                    Text(
                      'Үлдэгдэл ${_loanMoney(loan.recordedBalance)}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (loan.overdue(widget.today) > 0)
                      Text(
                        'Хэтэрсэн ${_loanMoney(loan.overdue(widget.today))}',
                        style: const TextStyle(color: errorInk),
                      ),
                    if (loan.unverified(widget.today) > 0)
                      Text(
                        'Тулгах ${loan.unverified(widget.today)}',
                        style: const TextStyle(color: warningInk),
                      ),
                  ],
                ),
              ),
              ExpansionTile(
                key: PageStorageKey(choice),
                initiallyExpanded:
                    widget.choices.length == 1 && loan.rows.length <= 6,
                tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                dense: true,
                title: Text('Төлөлтийн хуваарь · ${loan.rows.length}'),
                children: [
                  for (final inst in loan.rows)
                    ListTile(
                      dense: true,
                      title: Text(
                        '${loanDate(inst.due)}   ·   ${_loanMoney(inst.amount)}',
                      ),
                      subtitle: Text(
                        [
                          inst.status(widget.today),
                          if (inst.received != null) _loanMoney(inst.received!),
                          if (inst.paidDate != null) loanDate(inst.paidDate!),
                        ].join('  ·  '),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.choices.where((c) => c.selected).toList();
    final unresolved = selected.where((c) => c.companyId == null).length;
    final checked = widget.choices.where(review).length;
    final list = widget.choices.where((c) {
      if (needsReview && !review(c)) return false;
      final item = c.item;
      return [
        item.label,
        item.borrower,
        item.registration,
        item.phone,
        item.loan?.name,
        if (c.companyId != null) widget.companyName(c.companyId!),
      ].join(' ').toLowerCase().contains(query);
    }).toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 840,
        height: 680,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Зээлийн тайлан шалгах',
                      style: TextStyle(
                        fontSize: 20,
                        color: ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Хаах',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                '${widget.choices.length} гэрээ  ·  Сонгосон ${selected.length}  ·  Байгууллагатай холбох ${selected.length - unresolved}',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: green,
                ),
              ),
            ),
            if (widget.choices.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        onChanged: (v) =>
                            setState(() => query = v.toLowerCase().trim()),
                        decoration: const InputDecoration(
                          hintText: 'Гэрээ, нэр, регистрээр хайх',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilterChip(
                      label: Text('Шалгах · $checked'),
                      selected: needsReview,
                      onSelected: (v) => setState(() => needsReview = v),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            Expanded(
              child: ColoredBox(
                color: canvas,
                child: list.isEmpty
                    ? const Center(child: Text('Тохирох гэрээ алга.'))
                    : ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: list.length,
                        itemBuilder: (_, i) => row(list[i], i),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
              child: Text(
                unresolved > 0
                    ? '$unresolved гэрээ байгууллагатай холбогдоогүй. Дараа нь “Холбоогүй” хэсгээс холбоно уу.'
                    : 'Сонгосон гэрээг энэ компьютерт нэмнэ. Өмнөх зээл, борлуулалт, барааны үлдэгдэл хэвээр үлдэнэ.',
                style: TextStyle(
                  color: unresolved > 0 ? warningInk : muted,
                  fontSize: 13,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Болих'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('loan-import-confirm'),
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.pop(context, true),
                    icon: const Icon(Icons.check_rounded, size: 19),
                    label: Text('Оруулах (${selected.length})'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
