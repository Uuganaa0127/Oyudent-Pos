part of '../main.dart';

extension _LoanReportActions on _PosLoansState {
  Future<LoanCompanyDirectory> loadCompanies() async {
    // /company/ref can omit registrations and contact numbers. Enrich only
    // known IDs and keep matching entirely local, including the Word text.
    final directory = [...widget.companies];
    if (widget.api.token.isEmpty) return LoanCompanyDirectory(directory);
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

  Future<void> importReport([FilePickerResult? supplied]) async {
    if (!widget.available || widget.readError) return;
    try {
      final access = context.findAncestorStateOfType<_PosShellState>()?.access;
      final prepared = _loanSidecar('loan-review.json');
      final hasReview =
          (access?.loans == true || access?.upload == true) &&
          await prepared.exists();
      if (!mounted) return;
      final picked =
          supplied ??
          await FilePicker.platform.pickFiles(
            dialogTitle: 'Зээлийн тайлан эсвэл гэрээ сонгох',
            initialDirectory: hasReview ? prepared.parent.path : null,
            type: FileType.custom,
            allowedExtensions: ['docx', 'xlsx', 'pdf', 'json'],
            allowMultiple: true,
            lockParentWindow: true,
          );
      if (!mounted || picked == null || picked.files.isEmpty) return;
      if (picked.files.every((f) => f.name.toLowerCase().endsWith('.docx'))) {
        if (await _wordImport(
              context,
              widget,
              files: picked,
              useAi: aiEnabled,
            ) &&
            mounted)
          await downloadLoans();
        return;
      }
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
              problem: error is FormatException ? error.message : 'Файлыг нээж чадсангүй. Word, Excel, тексттэй PDF эсвэл зээлийн JSON тайлан сонгоно уу.',
            ),
          );
        }
        if (items.length > loanBatchLimit)
          throw const FormatException(
            'Нэг удаад 2000 хүртэл гэрээ сонгоно уу.',
          );
      }
      if (!mounted) return;
      final localDocuments = picked.files.any(
        (f) => RegExp(r'\.(docx|xlsx)$', caseSensitive: false).hasMatch(f.name),
      );
      final directory = localDocuments
          ? LoanCompanyDirectory(widget.companies)
          : items.any((e) => e.loan != null || e.draft != null)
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
        await editDraft(result, choices.single.item);
        return;
      }
      if (result != true) return;
      var next = appendLoanReport(book, choices);
      for (final c in choices.where((c) => c.selected)) {
        next = widget.retainWord(next, c.item);
      }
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
    this.word,
    this.exportOnly = const {},
    this.aiEnabled = false,
  });
  final _PosLoans? word;
  final Set<LoanImportItem> exportOnly;
  final bool aiEnabled;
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
  bool working = false;
  String? issue;
  LoanWorkbookDraft? workbook;
  int revision = 0;
  // Held rows are local Excel data only. Keep them out of the draft and
  // server selection even when they share a Word import with MNT contracts.
  final heldSelection = <LoanImportChoice, bool>{};

  @override
  void initState() {
    super.initState();
    if (widget.word == null) return;
    final seen = <String>{};
    for (final choice in widget.choices) {
      final record = choice.item.review;
      if (!choice.duplicate && LoanWorkbookDraft.canHold(record)) {
        choice.selected = false;
        heldSelection[choice] = seen.add(record!.id);
      }
    }
    prepareExcel();
  }

  bool get exportOnly => widget.choices.any(
    (c) => c.selected && widget.exportOnly.contains(c.item),
  );

  String get draftFilename =>
      'Oyudent-Loan-Draft-${loanDate(widget.today)}.xlsx';

  Future<void> prepareExcel() async {
    final current = ++revision;
    workbook = null;
    issue = null;
    final held = [
      for (final e in heldSelection.entries)
        if (e.value) e.key.item.review!,
    ];
    final active = widget.choices.any((c) => c.selected);
    if (!active && held.isEmpty) return;
    try {
      final loans = active
          ? appendLoanReport(LoanBook([]), widget.choices).loans
          : <Loan>[];
      final draft = await _makeTracker(loans, held: held);
      // The operator can deselect a contract while the isolate is working.
      if (mounted && revision == current) setState(() => workbook = draft);
    } catch (e) {
      if (mounted && revision == current) {
        setState(() {
          issue = e is FormatException
              ? e.message
              : 'Excel файл үүсгэж чадсангүй. Дахин оролдоно уу.';
        });
      }
    }
  }

  void select(LoanImportChoice choice, bool selected) {
    if (working) return;
    if (heldSelection.containsKey(choice)) {
      setState(() => heldSelection[choice] = selected);
    } else {
      if (!choice.eligible || choice.selected == selected) return;
      setState(() => choice.selected = selected);
    }
    if (widget.word != null) prepareExcel();
  }

  Future<void> excel({required bool send}) async {
    final draft = workbook;
    if (working ||
        draft == null ||
        (send && (exportOnly || draft.book.loans.isEmpty)))
      return;
    final source = widget.word!;
    setState(() {
      working = true;
      issue = null;
    });
    try {
      if (send) {
        // Company links are optional and separate from the Excel contents.
        final loans = appendLoanReport(LoanBook([]), widget.choices).loans;
        final upload = draft.book.excluded.isEmpty
            ? draft
            : await _makeTracker(loans);
        if (!mounted) return;
        final done = await _previewExcel(
          context,
          source,
          upload,
          loans: loans,
          items: [
            for (final c in widget.choices)
              if (c.selected) c.item,
          ],
        );
        if (done && mounted) Navigator.pop(context, _WordResult.uploaded);
      } else {
        final path = await FilePicker.platform.saveFile(
          type: FileType.custom,
          allowedExtensions: ['xlsx'],
          fileName: draftFilename,
          bytes: draft.bytes,
        );
        if (mounted && path != null)
          _notice(context, 'Excel файлыг хадгаллаа.');
      }
    } catch (e) {
      if (mounted) setState(() => issue = _loanTransferError(e));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> choose(LoanImportChoice choice) async {
    final id = await widget.chooseCompany(choice.companyId);
    if (!mounted || working || id == null) return;
    setState(() {
      choice.companyId = id;
      if (widget.word == null &&
          choice.eligible &&
          choice.item.warnings.isEmpty)
        choice.selected = true;
    });
  }

  bool review(LoanImportChoice c) =>
      !c.eligible ||
      widget.exportOnly.contains(c.item) ||
      (widget.word == null && c.companyId == null) ||
      c.item.warnings.isNotEmpty;

  Widget heldSchedule(ReviewedAgreement record) {
    final currency = record.field('currency');
    final rows = record.rows;
    String amount(Object? value) =>
        value is int ? '${loanAmountText(value)} $currency' : '—';
    String? literal(Object? value) {
      final text = value?.toString().trim() ?? '';
      return text.isEmpty ? null : text;
    }

    Widget line(Map row) {
      final due = literal(row['rawDue']) ?? literal(row['due']) ?? '—';
      final paid = literal(row['rawPaidDate']) ?? literal(row['paidDate']);
      final details = [
        if (row['received'] != null) 'Төлсөн ${amount(row['received'])}',
        if (paid != null) 'Төлсөн огноо $paid',
        if (row['note'] != null) row['note'],
      ];
      return ListTile(
        dense: true,
        title: Text('$due   ·   ${amount(row['amount'])}'),
        subtitle: details.isEmpty ? null : Text(details.join('  ·  ')),
      );
    }

    return ExpansionTile(
      key: PageStorageKey(record),
      initiallyExpanded: widget.choices.length == 1 && rows.length <= 6,
      dense: true,
      title: Text('Тусдаа · $currency · ${rows.length} төлөлт'),
      children: rows.map(line).toList(),
    );
  }

  Widget row(LoanImportChoice choice, int index) {
    final item = choice.item;
    final loan = item.loan;
    final company = choice.companyId;
    final local = widget.exportOnly.contains(item);
    final held = heldSelection.containsKey(choice) ? item.review : null;
    final selected = heldSelection[choice] ?? choice.selected;
    final name = company == null ? null : widget.companyName(company);
    final status = choice.duplicate
        ? 'Бүртгэлтэй эсвэл давхардсан гэрээ'
        : held != null
        ? '${held.field('currency')} · Зөвхөн Excel-ийн “Тусдаа” хуудсанд оруулж болно.'
        : local
        ? 'Энэ компьютерт бүртгэлтэй. Зөвхөн Excel файлд оруулна.'
        : item.problem ??
              (company == null
                  ? (widget.word != null
                        ? 'Байгууллага сонгох шаардлагагүй.'
                        : choice.match.companyId == null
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
        side: BorderSide(color: selected ? const Color(0xFFA3C7FC) : lineColor),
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
                  value: selected,
                  onChanged: !choice.eligible && held == null
                      ? null
                      : (v) => select(choice, v == true),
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
                      if (widget.word != null && item.draft != null)
                        Text(
                          '${loanDate(item.draft!.agreementDate)}    ·    Нийт ${_loanMoney(item.draft!.total)}    ·    Урьдчилгаа ${_loanMoney(item.draft!.downPayment)}    ·    Хуваарь ${_loanMoney(item.draft!.principal)}',
                          style: const TextStyle(color: ink, fontSize: 13),
                        ),
                      if (item.borrower.isNotEmpty &&
                          (loan == null ||
                              (widget.word != null &&
                                  !loan.name.contains(item.borrower))))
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
            if (held != null)
              heldSchedule(held)
            else if ((choice.eligible || editable) &&
                !choice.duplicate &&
                !local)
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
                        if (widget.word == null) choice.selected = false;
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
                          if (inst.note.isNotEmpty) inst.note,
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
    final word = widget.word;
    final draft = workbook;
    final onlyExcel = exportOnly;
    final hasHeld = heldSelection.containsValue(true);
    final preparing =
        word != null &&
        (selected.isNotEmpty || hasHeld) &&
        draft == null &&
        issue == null;
    final schedules = widget.choices
        .map((c) => c.item.loan)
        .whereType<Loan>()
        .toList();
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
    return PopScope(
      canPop: !working,
      child: AbsorbPointer(
        absorbing: working,
        child: Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 18,
          ),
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
                      Expanded(
                        child: Text(
                          word == null
                              ? 'Зээлийн тайлан шалгах'
                              : 'Word → Excel · Зээлийн ноорог',
                          style: const TextStyle(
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
                  child: word == null
                      ? Text(
                          '${widget.choices.length} гэрээ  ·  Сонгосон ${selected.length}  ·  Байгууллагатай холбох ${selected.length - unresolved}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: green,
                          ),
                        )
                      : draft != null
                      ? Text(
                          [
                            'Excel бэлэн',
                            draftFilename,
                            if (draft.book.loans.isNotEmpty)
                              '${draft.book.loans.length} гэрээ  ·  ${draft.book.rowCount} төлөлт',
                            if (draft.book.excluded.isNotEmpty)
                              'Тусдаа ${draft.book.heldCount} гэрээ  ·  ${draft.book.excluded.length} төлөлт',
                          ].join('  ·  '),
                          key: const ValueKey('word-excel-ready'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _checkoutGreen,
                          ),
                        )
                      : Text(
                          preparing
                              ? 'Excel файл үүсгэж, хуваарийг тулгаж байна…'
                              : issue != null
                              ? 'Excel файл үүссэнгүй.'
                              : heldSelection.isNotEmpty ||
                                    widget.choices.any((c) => c.eligible)
                              ? 'Excel файлд оруулах гэрээг сонгоно уу.'
                              : 'Excel файлд оруулах бүрэн хуваарь олдсонгүй.',
                          style: const TextStyle(color: muted),
                        ),
                ),
                if (word != null && widget.aiEnabled && schedules.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: _LoanAiCheck(
                      autoRun: true,
                      contracts: schedules.length,
                      rows: schedules.fold(0, (n, l) => n + l.rows.length),
                      schedule: widget.choices
                          .where((c) => c.item.problem != null)
                          .length,
                      dates: schedules.where((l) => l.checkDates).length,
                      missing: schedules.fold(
                        0,
                        (n, l) => n + l.unverified(widget.today),
                      ),
                      other: widget.choices
                          .where(
                            (c) => c.duplicate || c.item.warnings.isNotEmpty,
                          )
                          .length,
                    ),
                  ),
                if (working || preparing) const LinearProgressIndicator(),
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
                    issue ??
                        (onlyExcel
                            ? 'Бүртгэлтэй гэрээ сонгосон тул зөвхөн Excel файлыг хадгалах боломжтой.'
                            : hasHeld
                            ? '“Тусдаа” хуудас зөвхөн энэ компьютерт хадгалагдана. Серверт зөвхөн сонгосон төгрөгийн гэрээг илгээнэ.'
                            : word != null
                            ? (word.access?.upload == true
                                  ? '“Серверт шалгах” товчоор зөвхөн Excel файлыг илгээнэ. Баталгаажуулсны дараа гэрээг бүртгэнэ.'
                                  : 'Excel импортлох эрхгүй байна. Ноорог эсвэл Excel файлыг хадгалж болно.')
                            : unresolved > 0
                            ? '$unresolved гэрээ байгууллагатай холбогдоогүй. Дараа нь “Холбоогүй” хэсгээс холбоно уу.'
                            : 'Сонгосон гэрээг энэ компьютерт нэмнэ. Өмнөх зээл, борлуулалт, барааны үлдэгдэл хэвээр үлдэнэ.'),
                    style: TextStyle(
                      color: issue != null
                          ? errorInk
                          : onlyExcel || (word == null && unresolved > 0)
                          ? warningInk
                          : muted,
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
                      if (word != null) ...[
                        OutlinedButton(
                          key: const ValueKey('word-save-drafts'),
                          onPressed:
                              selected.isEmpty ||
                                  onlyExcel ||
                                  !word.available ||
                                  word.readError
                              ? null
                              : () =>
                                    Navigator.pop(context, _WordResult.drafts),
                          child: const Text('Ноорог хадгалах'),
                        ),
                        OutlinedButton(
                          key: const ValueKey('word-save-excel'),
                          onPressed: draft == null
                              ? null
                              : () => excel(send: false),
                          child: const Text('Excel хадгалах'),
                        ),
                        if (word.access?.upload == true)
                          FilledButton.icon(
                            key: const ValueKey('word-preview'),
                            onPressed:
                                draft == null || selected.isEmpty || onlyExcel
                                ? null
                                : () => excel(send: true),
                            icon: const Icon(
                              Icons.cloud_upload_outlined,
                              size: 18,
                            ),
                            label: Text('Серверт шалгах (${selected.length})'),
                          ),
                      ] else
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
        ),
      ),
    );
  }
}
