part of '../main.dart';

/// Use the same local editor, duplicate checks and sync queue as Зээл.
Future<void> _newPaymentAgreement(
  BuildContext context,
  _PosLoans source,
) async {
  if (!source.available || source.readError) return;
  LoanDraft? saved;
  final confirmed = await _editLocalDraft(
    context,
    source,
    null,
    source.initialCompany,
    onSaved: (draft) => saved = draft,
  );
  if (!context.mounted || confirmed == null || saved == null) return;
  var draft = saved!;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(confirmed ? 'Гэрээ бүртгэгдлээ' : 'Ноорог хадгалагдлаа'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                draft.source,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                confirmed
                    ? 'Зээл хэсэгт хадгаллаа. Синк хийх үед серверт илгээнэ.'
                    : 'Зээл хэсгээс нооргоо нээж, засах боломжтой.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Хаах'),
          ),
          _LoanWordButton(
            draft,
            isDraft: !confirmed,
            source: confirmed ? source : null,
            onChanged: (d) {
              if (context.mounted) update(() => draft = d);
            },
          ),
        ],
      ),
    ),
  );
}

class _LoanWordButton extends StatelessWidget {
  const _LoanWordButton(
    this.draft, {
    this.isDraft = false,
    this.enabled = true,
    this.recent = false,
    this.source,
    this.onChanged,
  });
  final LoanDraft draft;
  final bool isDraft, enabled, recent;
  final _PosLoans? source;
  final ValueChanged<LoanDraft>? onChanged;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: ValueKey(
      recent ? 'recent-agreement-word' : 'agreement-word-${draft.id}',
    ),
    onPressed: enabled
        ? () => showDialog<void>(
            context: context,
            builder: (_) =>
                _WordExportDialog(draft, isDraft, source, onChanged),
          )
        : null,
    icon: const Icon(Icons.description_outlined, size: 18),
    label: const Text('Word хадгалах'),
  );
}

class _WordExportDialog extends StatefulWidget {
  const _WordExportDialog(
    this.draft,
    this.isDraft,
    this.source,
    this.onChanged,
  );
  final LoanDraft draft;
  final bool isDraft;
  final _PosLoans? source;
  final ValueChanged<LoanDraft>? onChanged;
  @override
  State<_WordExportDialog> createState() => _WordExportDialogState();
}

class _WordExportDialogState extends State<_WordExportDialog> {
  late LoanDraft draft = widget.draft;
  late final number = TextEditingController(text: draft.contractNumber);
  late DateTime signed = draft.agreementDate;
  bool get changed =>
      number.text.trim() != draft.contractNumber ||
      signed != draft.agreementDate;
  Loan? get entry => widget.source?.latestBook.loans
      .where((l) => identical(l.agreement, draft))
      .firstOrNull;
  bool get draftOnly =>
      widget.isDraft ||
      (widget.source != null &&
          widget.source!.numberServer == null &&
          entry?.serverId == null &&
          draft.id.startsWith('local-'));
  late final director = TextEditingController(
    text: widget.draft.lenderDirector,
  );
  late final Future<List<String>> clauses = _readLoanClauses();
  String? problem;
  bool working = false, useLocal = false;
  @override
  void dispose() {
    number.dispose();
    director.dispose();
    super.dispose();
  }

  Future<void> editHeader() async {
    if (working) return;
    setState(() {
      working = true;
      problem = null;
    });
    try {
      final source = widget.source!;
      final book = source.latestBook;
      final loan = entry;
      if (loan == null) throw const FormatException('Гэрээг дахин нээнэ үү.');
      final next = book.editHeader(loan, number.text, signed);
      final revised = next.loans[book.loans.indexOf(loan)].agreement!;
      await source.verifyNumber(revised.contractNumber, book);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (!source.save(next)) {
        throw const FormatException('Гэрээний өөрчлөлтийг хадгалж чадсангүй.');
      }
      draft = revised;
      number.text = draft.contractNumber;
      widget.onChanged?.call(draft);
    } on FormatException catch (e) {
      if (mounted) setState(() => problem = e.message);
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Widget headerEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('word-number'),
        controller: number,
        enabled: !working,
        onChanged: (_) => setState(() => problem = null),
        decoration: const InputDecoration(
          labelText: 'Гэрээний дугаар',
          prefixText: '№ ',
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('word-date'),
        icon: const Icon(Icons.event_outlined, size: 18),
        label: Text('Гэрээний огноо  ${loanDate(signed)}'),
        onPressed: working
            ? null
            : () async {
                final picked = await _chooseLoanDate(context, loanDate(signed));
                if (mounted && picked != null) {
                  setState(() {
                    signed = parseLoanDate(picked)!;
                    problem = null;
                  });
                }
              },
      ),
      if (changed) ...[
        const Text(
          'Засвар нь дотоод гэрээ болон Word файлд орно. Төлөлтийн хуваарь хэвээр үлдэнэ.',
          style: TextStyle(color: muted, fontSize: 13),
        ),
        FilledButton.tonal(
          key: const ValueKey('word-header-save'),
          onPressed: working ? null : editHeader,
          child: const Text('Дугаар, огноо хадгалах'),
        ),
      ],
    ],
  );

  Future<void> save(List<String> terms) async {
    if (working || changed) return;
    final name = director.text.trim();
    if (name.isEmpty) {
      setState(() => problem = 'Зээлдүүлэгчийн захирлын нэрийг оруулна уу.');
      return;
    }
    setState(() {
      working = true;
      problem = null;
    });
    try {
      final d = draft;
      final source = widget.source;
      if (source != null) {
        final loan = entry;
        if (loan == null) throw const FormatException('Гэрээг дахин нээнэ үү.');
        if (!draftOnly && source.latestBook.canEditHeader(loan)) {
          final before = source.latestBook;
          before.checkNewNumber(d.contractNumber, replacing: loan);
          await source.verifyNumber(d.contractNumber, before);
          if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
        }
      }
      final bytes = exportLoanWord(
        d,
        lenderDirector: name,
        clauses: useLocal ? terms : standardLoanClauses,
        isDraft: draftOnly,
      );
      final filename = LoanOriginalStore.filename(
        '${draftOnly ? "Ноорог" : "Гэрээ"} №${d.contractNumber} - ${d.borrower}.docx'
            .replaceAll(RegExp(r'[/\\]'), '-'),
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Гэрээг Word хэлбэрээр хадгалах',
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: ['docx'],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (!mounted || path == null) return;
      _notice(context, 'Word файл хадгалагдлаа.');
      Navigator.pop(context);
    } on FormatException catch (e) {
      if (mounted) setState(() => problem = e.message);
    } catch (_) {
      if (mounted)
        setState(
          () => problem =
              'Файлыг хадгалж чадсангүй. Хадгалах хавтсаа шалгана уу.',
        );
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<String>>(
    future: clauses,
    builder: (context, snapshot) {
      final terms = snapshot.data ?? const <String>[];
      final summary = LoanTerms(draft);
      final loan = entry;
      return AlertDialog(
        title: Text(
          draftOnly ? 'Зээлийн ноорог · Word' : 'Зээлийн гэрээ · Word',
        ),
        scrollable: true,
        content: SizedBox(
          width: 495,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                draft.source,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                '${draft.seller}  ·  ${loanDate(draft.agreementDate)}  ·  ${_loanMoney(draft.total)}',
              ),
              if (!draftOnly &&
                  loan != null &&
                  widget.source!.latestBook.canEditHeader(loan))
                headerEditor(),
              const SizedBox(height: 18),
              TextField(
                key: const ValueKey('word-director'),
                controller: director,
                enabled: !working,
                autofocus: director.text.isEmpty,
                decoration: const InputDecoration(
                  labelText: 'Зээлдүүлэгчийн захирлын нэр (монголоор)',
                  helperText: 'Энд хийсэн өөрчлөлт зөвхөн энэ Word файлд орно.',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                LoanTerms.heading,
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(summary.price),
              Text(summary.repayment),
              Text(summary.dates),
              const SizedBox(height: 12),
              if (terms.isNotEmpty)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: useLocal,
                  title: const Text(
                    'Стандарт заалтыг энэ компьютерийн заалтаар солих',
                  ),
                  onChanged: working
                      ? null
                      : (v) => setState(() => useLocal = v == true),
                ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  useLocal
                      ? 'Энэ компьютерийн заалтууд'
                      : 'Гэрээнд орох стандарт заалтууд',
                ),
                subtitle: useLocal
                    ? null
                    : const Text(
                        '3.2  Сунгасан хугацааны хүү сард 2%\n3.3  Хугацаа хэтэрсэн хоног тутмын алданги 0.5%',
                      ),
                children: [
                  SelectableText(
                    loanAgreementParagraphs(
                      draft,
                      useLocal ? terms : standardLoanClauses,
                    ).map((item) => item.text).join('\n\n'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
              const Text(
                'Хүү, алданги нь гэрээний заалт бөгөөд POS үлдэгдэлд автоматаар нэмэгдэхгүй.',
                style: TextStyle(color: muted, fontSize: 13),
              ),
              if (problem != null)
                Text(problem!, style: const TextStyle(color: errorInk)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: working ? null : () => Navigator.pop(context),
            child: const Text('Болих'),
          ),
          FilledButton.icon(
            key: const ValueKey('word-file-save'),
            onPressed:
                working ||
                    changed ||
                    snapshot.connectionState != ConnectionState.done
                ? null
                : () => save(terms),
            icon: const Icon(Icons.save_alt_outlined),
            label: const Text('Хадгалах (.docx)'),
          ),
        ],
      );
    },
  );
}
