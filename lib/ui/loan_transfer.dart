part of '../main.dart';

String _loanTransferError(Object error) => switch (error) {
  FormatException e => e.message,
  OyudentApiException e => e.message,
  _ => 'Үйлдэл дууссангүй. Файл болон серверийн холболтыг шалгана уу.',
};

enum _WordResult { drafts, uploaded }

extension _NewAgreementChecks on _PosLoans {
  LoanBook get latestBook => currentBook?.call() ?? book;

  // A role can read contracts without permission to read payment rows. With
  // an older sign-in that omits permissions, require an actual successful GET.
  LoanApi? get numberServer => api.token.isEmpty || access?.loans == false
      ? null
      : server ?? LoanApi(api);

  Future<void> verifyNumber(String number, LoanBook before) async {
    final tracker = numberServer;
    if (tracker == null) {
      throw const FormatException(
        'Дугаарыг шалгахын тулд гэрээ харах эрхтэй бүртгэлээр онлайнаар нэвтэрнэ үү.',
      );
    }
    try {
      await tracker.checkNewNumber(number);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Дугаарыг серверээс шалгаж чадсангүй. Ноорог хадгалаад дахин оролдоно уу.',
      );
    }
    if (!identical(before, latestBook)) {
      throw const FormatException(
        'Гэрээний жагсаалт өөрчлөгдлөө. Дахин шалгана уу.',
      );
    }
  }
}

Future<bool?> _editLocalDraft(
  BuildContext context,
  _PosLoans widget,
  LoanDraft? draft,
  String? company, {
  LoanImportItem? original,
  ValueChanged<LoanDraft>? onSaved,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (editor) => _LoanDraftEditor(
      draft: draft,
      products: widget.products,
      seller: widget.seller == '—' ? '' : widget.seller,
      templateBase: widget.settingsFile,
      api: widget.api,
      companies: widget.companies,
      initialCompany: company,
      chooseCompany: widget.chooseCompany,
      source: widget,
      save: (value, confirm) async {
        final before = widget.latestBook;
        var next = before.saveDraft(value);
        if (confirm) await widget.verifyNumber(value.contractNumber, before);
        if (!editor.mounted ||
            !context.mounted ||
            ModalRoute.isCurrentOf(editor) != true) {
          return false;
        }
        if (original != null) next = widget.retainWord(next, original);
        final saved = widget.save(confirm ? next.confirmDraft(value.id) : next);
        if (saved) onSaved?.call(value);
        return saved;
      },
    ),
  );
}

Future<LoanWorkbookDraft> _makeTracker(
  List<Loan> loans, {
  List<ReviewedAgreement> held = const [],
}) async {
  final template = await rootBundle.load('assets/loan_template.xlsx');
  return compute(LoanWorkbookDraft.buildWithHeld, (
    template: Uint8List.sublistView(template),
    loans: loans,
    held: held,
  ));
}

Future<LoanWorkbookDraft> _serverWorkbook(Loan loan) async {
  final template = await rootBundle.load('assets/loan_template.xlsx');
  return compute(LoanWorkbookDraft.forServer, (
    template: Uint8List.sublistView(template),
    loans: [loan],
  ));
}

Future<LoanImportItem> _readWordAgreement(
  ({LoanInputFile file, String seller, bool useAi}) input,
) async {
  final file = input.file;
  final agreement = input.useAi
      ? await parseLoanDocxWithAi(file.bytes, file.name, LocalLoanAi())
      : parseLoanDocx(file.bytes, file.name);
  return LoanImportItem.reviewed(
    agreement,
    input.seller,
    wordBytes: file.bytes,
  );
}

Future<List<LoanImportItem>> _readWordFiles(
  BuildContext context,
  _PosLoans source,
  FilePickerResult picked,
  bool enabled,
) async {
  if (picked.files.length > 100 ||
      picked.files.fold<int>(0, (n, f) => n + f.size) > 64 * 1024 * 1024) {
    throw const FormatException(
      '100 хүртэлх файл, нийт 64 МБ хүртэл сонгоно уу.',
    );
  }
  final items = <LoanImportItem>[];
  final seller = source.seller == '—' ? '' : source.seller;
  for (final file in picked.files) {
    if (!context.mounted) return [];
    try {
      if (file.size <= 0 ||
          file.size > loanFileLimit ||
          !file.name.toLowerCase().endsWith('.docx')) {
        throw const FormatException('12 МБ хүртэлх .docx файл сонгоно уу.');
      }
      final bytes =
          file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null)
        throw const FormatException('Word файлыг уншиж чадсангүй.');
      items.add(
        await compute(_readWordAgreement, (
          file: (name: file.name, bytes: bytes),
          seller: seller,
          useAi: enabled,
        )),
      );
    } catch (error) {
      items.add(LoanImportItem(file.name, problem: _loanTransferError(error)));
    }
  }
  return items;
}

Future<bool> _wordImport(
  BuildContext context,
  _PosLoans source, {
  FilePickerResult? files,
  bool? useAi,
}) async {
  final picked =
      files ??
      await FilePicker.platform.pickFiles(
        dialogTitle: 'Зээлийн гэрээ сонгох · Word (.docx)',
        type: FileType.custom,
        allowedExtensions: ['docx'],
        allowMultiple: true,
        lockParentWindow: true,
      );
  if (picked == null || picked.files.isEmpty || !context.mounted) return false;
  final enabled = useAi ?? _loanAiEnabled(source.settingsFile);
  final items = await _readWordFiles(context, source, picked, enabled);
  if (!context.mounted) return false;
  final directory = LoanCompanyDirectory(source.companies);
  // Allow a new Excel copy of an existing contract, never a second import.
  // Within a batch the same agreement can appear only once in the workbook.
  final choices = previewLoanReport(LoanBook([]), items, directory);
  final exportOnly = previewLoanReport(
    source.book,
    items,
    directory,
  ).where((c) => c.duplicate).map((c) => c.item).toSet();
  for (final choice in choices) {
    choice.selected = choice.eligible;
  }
  final result = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _LoanImportPreview(
      choices: choices,
      today: loanToday(),
      companyName: (id) {
        final company = source.companies
            .where((c) => c['id']?.toString() == id)
            .firstOrNull;
        return company == null ? '№$id' : _refName(company);
      },
      chooseCompany: source.chooseCompany,
      word: source,
      exportOnly: exportOnly,
      aiEnabled: enabled,
    ),
  );
  if (!context.mounted) return false;
  if (result is LoanDraft) {
    await _editLocalDraft(
      context,
      source,
      result,
      result.companyId,
      original: choices.single.item,
    );
  } else if (result == _WordResult.drafts) {
    var next = source.book;
    for (final choice in choices.where((c) => c.selected)) {
      if (!choice.eligible ||
          choice.item.draft == null ||
          exportOnly.contains(choice.item)) {
        throw const FormatException('Гэрээний мэдээллийг нягтална уу.');
      }
      next = next.saveDraft(choice.item.draft!.withCompany(choice.companyId));
      next = source.retainWord(next, choice.item);
    }
    if (source.save(next)) {
      _notice(context, 'Нооргийг “Энэ компьютер” хэсэгт хадгаллаа.');
    }
  }
  return result == _WordResult.uploaded;
}

bool _loanAiEnabled(File? file) {
  try {
    if (file != null && file.existsSync()) {
      return jsonDecode(file.readAsStringSync())['localAi'] == true;
    }
  } catch (_) {
    return false;
  }
  return LocalLoanAi.installed;
}

Future<bool> _previewExcel(
  BuildContext context,
  _PosLoans source,
  LoanWorkbookDraft draft, {
  required List<Loan> loans,
  required List<LoanImportItem> items,
}) async {
  if (source.access?.upload != true || source.api.token.isEmpty) {
    throw const FormatException('Excel импортлох эрх байхгүй байна.');
  }
  final ready = <String, LoanUploadPreview>{};
  final existing = <String>{};
  final errors = <String>[], warnings = <String>[];
  for (final loan in loans) {
    if (!context.mounted) return false;
    try {
      final single = await _serverWorkbook(loan);
      if (!context.mounted) return false;
      final preview = await single.preview(source.api);
      if (preview.ready) ready[loan.name] = preview;
      if (preview.errors.isEmpty) existing.addAll(preview.existing);
      String describe(String issue) =>
          issue.startsWith(loan.name) ? issue : '${loan.name} · $issue';
      errors.addAll(preview.errors.map(describe));
      warnings.addAll(preview.warnings.map(describe));
    } catch (e) {
      errors.add('${loan.name} · ${_loanTransferError(e)}');
    }
  }
  if (!context.mounted) return false;
  final links = {
    for (final loan in loans)
      if (loan.companyId != null && ready.containsKey(loan.name))
        loan.name: loan,
  };
  final server = source.server;
  final canLink =
      server != null &&
      source.access?.linkCompany == true &&
      source.access?.payments == true &&
      source.access?.loans == true;
  String companyName(Loan loan) {
    final company = source.companies
        .where((c) => c['id']?.toString() == loan.companyId)
        .firstOrNull;
    return company == null ? '№${loan.companyId}' : _refName(company);
  }

  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Серверийн урьдчилсан шалгалт'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Шинэ ${ready.length}    ·    Бүртгэлтэй ${existing.length}    ·    Төлөлт ${draft.book.rowCount}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            for (final issue in errors)
              Text(issue, style: const TextStyle(color: errorInk)),
            for (final warning in warnings)
              Text(warning, style: const TextStyle(color: warningInk)),
            if (links.isNotEmpty)
              Text(
                canLink
                    ? 'Хадгалсны дараа шинэ гэрээний хуваарийг тулгаж, сонгосон байгууллагатай холбоно.'
                    : 'Байгууллагатай холбох эрх дутуу тул зөвхөн хуваарийг хадгална.',
              ),
            for (final loan in draft.book.loans)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(loan.name),
                subtitle: Text(
                  [
                    '${loan.rows.length} төлөлт  ·  ${_loanMoney(loan.total)}',
                    if (canLink && links.containsKey(loan.name))
                      companyName(links[loan.name]!),
                  ].join('  ·  '),
                ),
                trailing: Text(
                  existing.contains(loan.name)
                      ? 'Алгасна'
                      : ready.containsKey(loan.name)
                      ? 'Шинэ'
                      : 'Шалгах',
                ),
              ),
            if (ready.isNotEmpty)
              const Text(
                'Зөвхөн шинэ гэрээг бүртгэнэ. Дараагийн төлөлтийг “Төлөлт” хэсэгт баталгаажуулна.',
              )
            else if (errors.isEmpty)
              const Text('Шинэ гэрээ байхгүй. Бүртгэлтэй гэрээг өөрчлөхгүй.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Болих'),
        ),
        FilledButton(
          key: const ValueKey('word-commit'),
          onPressed: ready.isNotEmpty ? () => Navigator.pop(ctx, true) : null,
          child: const Text('Серверт хадгалах'),
        ),
      ],
    ),
  );
  if (!context.mounted || ok != true) return false;

  // Keep the selected originals locally before committing any remote rows.
  // These references cannot create a local payment schedule or trigger sync.
  var withSources = source.book;
  for (final item in items.where((i) => ready.containsKey(i.loan?.name))) {
    withSources = source.retainWord(withSources, item, forTracker: true);
  }
  if (!identical(withSources, source.book) && !source.save(withSources)) {
    throw const FormatException(
      'Эх гэрээг хадгалж чадсангүй. Серверт илгээгээгүй.',
    );
  }

  // A separate preview token per agreement keeps an incomplete reply from
  // blocking unrelated contracts. Never retry a token after a lost response.
  final saved = <String>{};
  final uncertain = <String>[];
  for (final entry in ready.entries) {
    if (!context.mounted) return false;
    try {
      if (server != null) {
        final current = await LoanSnapshot.fetch(server);
        final candidate = loans.singleWhere((l) => l.name == entry.key);
        final duplicate = current.registrationProblem(candidate);
        if (duplicate != null) {
          errors.add(duplicate);
          continue;
        }
      } else {
        final candidate = loans.singleWhere((l) => l.name == entry.key);
        for (final number in candidate.numberKeys) {
          await LoanApi(source.api).checkNewNumber(number);
        }
      }
      if (!context.mounted) return false;
      if (await entry.value.commit() == 1) {
        saved.add(entry.key);
      } else {
        uncertain.add(entry.key);
      }
    } catch (e) {
      uncertain.add('${entry.key} · ${_loanTransferError(e)}');
    }
  }
  final created = saved.length;
  final pending = <String>[];
  if (canLink) {
    for (final loan in links.values.where((l) => saved.contains(l.name))) {
      if (!context.mounted) return true;
      try {
        await server.linkVerifiedCompany(loan);
      } catch (_) {
        pending.add(loan.name);
      }
    }
  }
  if (context.mounted &&
      (pending.isNotEmpty || uncertain.isNotEmpty || errors.isNotEmpty)) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('Серверт $created гэрээ нэмлээ'),
        content: Text(
          [
            ...errors,
            if (uncertain.isNotEmpty) 'Хадгалсан эсэхийг шалгах гэрээ',
            ...uncertain,
            if (pending.isNotEmpty) 'Байгууллагын холбоосыг шалгах гэрээ',
            ...pending,
            'Дахин илгээхээс өмнө “Серверийн гэрээ” хэсгийг шалгана уу.',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Хаах'),
          ),
        ],
      ),
    );
    return created > 0;
  }
  if (context.mounted) {
    _notice(
      context,
      'Серверт $created гэрээ нэмлээ. Алгассан ${draft.book.loans.length - created}.',
    );
  }
  return created > 0;
}
