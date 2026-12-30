part of '../main.dart';

Future<void> _saveCheckedWord(
  BuildContext context,
  _PosLoans local,
  List<LoanImportItem> items,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CheckedWordBatch(local, items),
);

class _CheckedWordBatch extends StatefulWidget {
  const _CheckedWordBatch(this.local, this.items);
  final _PosLoans local;
  final List<LoanImportItem> items;

  @override
  State<_CheckedWordBatch> createState() => _CheckedWordBatchState();
}

enum _CheckStatus { saved, existing, held, skipped, failed }

typedef _CheckResult = ({_CheckStatus status, String message});

class _CheckedWordBatchState extends State<_CheckedWordBatch> {
  final results = <_CheckResult>[];
  final originals = <int, LoanWordRef>{};
  LoanWorkbookDraft? workbook;
  String? issue;
  bool done = false, saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(process());
  }

  Future<void> process() async {
    final local = widget.local;
    final items = widget.items;
    final directory = LoanCompanyDirectory(local.companies);
    final choices = previewLoanReport(LoanBook([]), items, directory);
    final known = previewLoanReport(local.book, items, directory);
    var current = local.book;
    final loans = <Loan>[];
    final held = <ReviewedAgreement>[];
    final seen = <String>{};
    // If two different versions of a contract were selected, neither version
    // is authoritative. Exact copies, including renamed files, run only once.
    final versions = <String, Set<String>>{};
    for (final item in items) {
      final review = item.review;
      if (review != null && review.number.isNotEmpty) {
        versions
            .putIfAbsent(
              loanContractKey(review.borrower, review.number) ?? review.number,
              () => {},
            )
            .add(review.id);
      }
    }
    LoanWorkbookDraft? last;
    for (final (i, choice) in choices.indexed) {
      if (!mounted) return;
      final item = choice.item;
      final record = item.review;
      final loan = item.loan;
      _CheckResult result;
      try {
        if (record == null ||
            (loan == null && !LoanWorkbookDraft.canHold(record))) {
          result = (
            status: _CheckStatus.failed,
            message: item.problem ?? 'Гэрээний мэдээлэл дутуу байна.',
          );
        } else if ((versions[loanContractKey(record.borrower, record.number)]
                    ?.length ??
                0) >
            1) {
          result = (
            status: _CheckStatus.failed,
            message:
                '№${record.number} дугаартай өөр өөр файл байна. Зөв хувилбарыг сонгоно уу.',
          );
        } else if (choice.duplicate || !seen.add(record.id)) {
          result = (
            status: _CheckStatus.skipped,
            message: 'Сонгосон файл давхардсан тул дахин нэмээгүй.',
          );
        } else {
          last = await _makeTracker(
            [if (loan != null) loan],
            held: [if (loan == null) record],
          );
          if (!mounted) return;
          if (loan != null) {
            loans.add(loan);
          } else {
            held.add(record);
          }
          // Held EUR/USD rows have a separate identity check in keepHeldWorkbook.
          // Equal nominal amounts in different currencies are not duplicates.
          final duplicate = loan == null
              ? LoanSnapshot.cachedDuplicateReasonForReview(
                  current.copyWith(loans: const []),
                  record,
                )
              : LoanSnapshot.cachedDuplicateReasonForReview(current, record);
          if (duplicate != null || known[i].duplicate) {
            // Older ledgers have IDs and schedules, but no saved Word copy.
            // A verified repeat can restore that file without a second loan.
            final restored = local.retainWord(
              current,
              item,
              held: loan == null ? last.book : null,
            );
            if (!identical(restored, current)) {
              if (!local.save(restored))
                throw const FormatException('Эх гэрээг хадгалж чадсангүй.');
              current = restored;
            }
            result = (
              status: _CheckStatus.existing,
              message: duplicate ?? 'Бүртгэлтэй · Дахин нэмээгүй.',
            );
          } else if (loan != null && item.warnings.isNotEmpty) {
            result = (
              status: _CheckStatus.skipped,
              message: 'Ноорогт шалгана уу · ${item.warnings.join(" ")}',
            );
          } else {
            choice.selected = loan != null;
            // Never associate a company on the basis of a fuzzy match.
            choice.companyId = null;
            final next = loan == null
                ? keepHeldWorkbook(current, last.book)
                : appendLoanReport(current, [choice]);
            final changed = local.retainWord(
              next,
              item,
              held: loan == null ? last.book : null,
            );
            if (!local.save(changed))
              throw const FormatException('Энэ компьютерт хадгалж чадсангүй.');
            current = changed;
            result = loan == null
                ? (
                    status: _CheckStatus.held,
                    message:
                        'Тусдаа · ${record.field('currency')} · ${record.rows.length} мөр. Валют, огноог нягтална уу. Төгрөгийн зээлд оруулаагүй.',
                  )
                : (
                    status: _CheckStatus.saved,
                    message:
                        'Энэ компьютерт хадгаллаа · ${loan.rows.length} төлөлт. “Синк хийх” үед илгээнэ.',
                  );
          }
        }
      } catch (e) {
        result = (status: _CheckStatus.failed, message: _loanTransferError(e));
      }
      if (record != null &&
          result.status != _CheckStatus.failed &&
          result.status != _CheckStatus.skipped) {
        final attached = current.originals.values
            .where((ref) => 'docx-${ref.digest}' == record.id)
            .firstOrNull;
        if (attached != null) originals[i] = attached;
      }
      if (mounted) setState(() => results.add(result));
    }
    if (!mounted) return;
    try {
      workbook = loans.length + held.length > 1
          ? await _makeTracker(loans, held: held)
          : last;
    } catch (e) {
      issue = 'Нэгдсэн Excel файл · ${_loanTransferError(e)}';
    }
    if (mounted) setState(() => done = true);
  }

  Future<void> save() async {
    setState(() => saving = true);
    try {
      final path = await FilePicker.platform.saveFile(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        fileName: 'Oyudent-Loan-Draft-${loanDate(loanToday())}.xlsx',
        bytes: workbook!.bytes,
      );
      if (mounted && path != null) _notice(context, 'Excel файлыг хадгаллаа.');
    } catch (e) {
      if (mounted) setState(() => issue = _loanTransferError(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = results.length;
    final total = widget.items.length;
    final created = results.where((r) => r.status == _CheckStatus.saved).length;
    final existing = results
        .where((r) => r.status == _CheckStatus.existing)
        .length;
    final held = results.where((r) => r.status == _CheckStatus.held).length;
    final skipped = results
        .where((r) => r.status == _CheckStatus.skipped)
        .length;
    final failed = results.where((r) => r.status == _CheckStatus.failed).length;
    return PopScope(
      canPop: done && !saving,
      child: AlertDialog(
        key: done ? const ValueKey('loan-check-results') : null,
        title: const Text('Гэрээ шалгах · Word → Excel'),
        content: SizedBox(
          width: 570,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!done) ...[
                LinearProgressIndicator(
                  value: count == total ? null : count / total,
                ),
                const SizedBox(height: 12),
                Text(
                  count == total
                      ? 'Excel файл бэлтгэж байна…'
                      : 'Шалгаж байна · ${count + 1} / $total',
                ),
              ] else
                Text(
                  [
                    'Энэ компьютерт $created',
                    'Бүртгэлтэй $existing',
                    if (held > 0) 'Тусдаа $held',
                    if (skipped > 0) 'Алгассан $skipped',
                    if (failed > 0) 'Алдаа $failed',
                  ].join('   ·   '),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: count,
                  itemBuilder: (context, i) {
                    final result = results[i];
                    final (icon, color) = switch (result.status) {
                      _CheckStatus.saved => (Icons.cloud_done_outlined, green),
                      _CheckStatus.existing => (
                        Icons.check_circle_outline,
                        green,
                      ),
                      _CheckStatus.failed => (Icons.error_outline, errorInk),
                      _ => (Icons.info_outline, warningInk),
                    };
                    return Column(
                      children: [
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(icon, color: color),
                          title: Text(
                            widget.items[i].label.replaceAll(
                              RegExp(r'\s+'),
                              ' ',
                            ),
                          ),
                          subtitle: Text(
                            result.message,
                            style: TextStyle(color: color),
                          ),
                        ),
                        if (done && originals[i] != null)
                          widget.local.originalActions(
                            originals[i]!,
                            showName: false,
                          ),
                      ],
                    );
                  },
                ),
              ),
              if (issue != null)
                Text(issue!, style: const TextStyle(color: errorInk)),
            ],
          ),
        ),
        actions: [
          if (done && workbook != null)
            OutlinedButton.icon(
              key: const ValueKey('loan-check-save'),
              onPressed: saving ? null : save,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Excel хадгалах'),
            ),
          FilledButton(
            onPressed: done && !saving ? () => Navigator.pop(context) : null,
            child: const Text('Хаах'),
          ),
        ],
      ),
    );
  }
}
