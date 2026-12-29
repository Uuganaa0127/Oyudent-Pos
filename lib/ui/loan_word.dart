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
  final draft = saved!;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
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
        _LoanWordButton(draft, isDraft: !confirmed),
      ],
    ),
  );
}

class _LoanWordButton extends StatelessWidget {
  const _LoanWordButton(
    this.draft, {
    this.isDraft = false,
    this.enabled = true,
  });
  final LoanDraft draft;
  final bool isDraft, enabled;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: ValueKey('agreement-word-${draft.id}'),
    onPressed: enabled
        ? () => showDialog<void>(
            context: context,
            builder: (_) => _WordExportDialog(draft, isDraft),
          )
        : null,
    icon: const Icon(Icons.description_outlined, size: 18),
    label: const Text('Word хадгалах'),
  );
}

class _WordExportDialog extends StatefulWidget {
  const _WordExportDialog(this.draft, this.isDraft);
  final LoanDraft draft;
  final bool isDraft;
  @override
  State<_WordExportDialog> createState() => _WordExportDialogState();
}

class _WordExportDialogState extends State<_WordExportDialog> {
  late final director = TextEditingController(
    text: widget.draft.lenderDirector,
  );
  late final Future<List<String>> clauses = _readLoanClauses();
  String? problem;
  bool working = false, includeTerms = false;
  @override
  void dispose() {
    director.dispose();
    super.dispose();
  }

  Future<void> save(List<String> terms) async {
    if (working) return;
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
      final d = widget.draft;
      final bytes = exportLoanWord(
        d,
        lenderDirector: name,
        clauses: includeTerms ? terms : const [],
        isDraft: widget.isDraft,
      );
      final filename = LoanOriginalStore.filename(
        '${widget.isDraft ? "Ноорог" : "Гэрээ"} №${d.contractNumber} - ${d.borrower}.docx'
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
      return AlertDialog(
        title: Text(
          widget.isDraft ? 'Зээлийн ноорог · Word' : 'Зээлийн гэрээ · Word',
        ),
        scrollable: true,
        content: SizedBox(
          width: 495,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.draft.source,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                '${widget.draft.seller}  ·  ${loanDate(widget.draft.agreementDate)}  ·  ${_loanMoney(widget.draft.total)}',
              ),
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
              if (terms.isNotEmpty) ...[
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Эх гэрээний нийтлэг заалтуудыг унших'),
                  children: [
                    SelectableText(
                      terms.join('\n\n'),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: includeTerms,
                  title: const Text('Нягталсан заалтуудыг оруулах'),
                  onChanged: working
                      ? null
                      : (v) => setState(() => includeTerms = v == true),
                ),
              ],
              if (!includeTerms)
                const Text(
                  'Гэрээний талууд, бараа, төлөлтийн хуваарь болон гарын үсгийн хэсгийг оруулна. Нэмэлт заалтууд орохгүй.',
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
                working || snapshot.connectionState != ConnectionState.done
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
