part of '../main.dart';

// Only this Windows user's private working directory carries the Drive
// review. It is not an asset and is never copied to the server or a build.
File _loanSidecar(String file) => File(
  '${File(Platform.resolvedExecutable).parent.parent.path}/loan-review/$file',
);

Future<void> _reviewDriveLoans(
  BuildContext context,
  _PosLoans local,
  Future<void> Function(LoanDraft) editDraft,
  bool aiEnabled,
  Future<LoanCompanyDirectory> Function() loadCompanies,
  Future<void> Function(FilePickerResult) importReport,
) async {
  try {
    final prepared = _loanSidecar('loan-review.json');
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['docx', 'xlsx', 'json'],
      allowMultiple: true,
      lockParentWindow: true,
      initialDirectory: await prepared.exists() ? prepared.parent.path : null,
      dialogTitle:
          'Word → Excel · Энэ компьютерт хадгалах, Excel эсвэл JSON нээх',
    );
    if (picked == null || picked.files.isEmpty || !context.mounted) return;
    if (picked.files.every((f) => f.name.toLowerCase().endsWith('.xlsx'))) {
      await importReport(picked);
      return;
    }
    if (picked.files.every((f) => f.name.toLowerCase().endsWith('.docx'))) {
      final items = await _readWordFiles(context, local, picked, aiEnabled);
      if (context.mounted) await _saveCheckedWord(context, local, items);
      return;
    }
    if (picked.files.length != 1 ||
        !picked.files.single.name.toLowerCase().endsWith('.json')) {
      throw const FormatException(
        'Нэг JSON тайлан, Excel (.xlsx) эсвэл Word (.docx) гэрээнүүдийг тусад нь сонгоно уу.',
      );
    }
    final file = picked.files.single;
    if (file.size <= 0 || file.size > loanFileLimit)
      throw const FormatException('12 МБ хүртэлх JSON файл сонгоно уу.');
    final bytes =
        file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (bytes == null || bytes.length > loanFileLimit)
      throw const FormatException('Файл буруу байна.');
    final source = LoanReview.parse(utf8.decode(bytes));
    if (!context.mounted) return;
    final directory = await loadCompanies();
    if (!context.mounted) return;
    final next = await showDialog<LoanDraft>(
      context: context,
      builder: (_) => _AgreementInbox(
        directory: directory,
        review: source,
        book: local.book,
        seller: local.seller,
        aiEnabled: aiEnabled,
      ),
    );
    if (next != null && context.mounted) await editDraft(next);
  } on FormatException catch (e) {
    if (context.mounted) _notice(context, e.message, failed: true);
  } catch (_) {
    if (context.mounted)
      _notice(
        context,
        'Гэрээний шалгалтын файлыг нээж чадсангүй.',
        failed: true,
      );
  }
}

class _AgreementInbox extends StatefulWidget {
  const _AgreementInbox({
    required this.directory,
    required this.aiEnabled,
    required this.review,
    required this.book,
    required this.seller,
  });
  final LoanReview review;
  final LoanCompanyDirectory directory;
  final bool aiEnabled;
  final LoanBook book;
  final String seller;
  @override
  State<_AgreementInbox> createState() => _AgreementInboxState();
}

class _AgreementInboxState extends State<_AgreementInbox> {
  String query = '';
  bool issuesOnly = false;
  late final status = {
    for (final r in widget.review.records)
      r: <String>{
        if (r.issue case final issue?) issue,
        ...r.messages('warnings'),
      },
  };
  String amount(dynamic v, String currency) =>
      v is int ? '${_receiptMoney(v / 100)} $currency' : '—';

  @override
  Widget build(BuildContext context) {
    final all = widget.review.records;
    final shown = all
        .where(
          (r) =>
              (!issuesOnly || status[r]!.isNotEmpty) &&
              '${r.borrower} ${r.field('filename')} ${r.number} ${r.field('description')}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return AlertDialog(
      title: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 4,
        children: [
          const Text('Гэрээний шалгалт'),
          TextButton.icon(
            onPressed: status.values.any((s) => s.isEmpty)
                ? () {
                    final valid = [
                      for (final r in all)
                        if (status[r]!.isEmpty)
                          Loan(r.id, r.draft(widget.seller).rows),
                    ];
                    _showLoanChart(
                      context,
                      valid,
                      title: 'Хуваарийн урьдчилсан дүн',
                      note:
                          'Анхааруулгагүй ${valid.length} гэрээний хуваарь. Төлсөн дүн тодорхойгүй. Үндсэн тайланд ороогүй.',
                    );
                  }
                : null,
            icon: const Icon(Icons.bar_chart_rounded),
            label: const Text('Хуваарийн график'),
          ),
        ],
      ),
      content: SizedBox(
        width: 830,
        height: 590,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${all.length} гэрээ  ·  ${status.values.where((e) => e.isNotEmpty).length} шалгах  ·  ${all.fold<int>(0, (n, r) => n + r.rows.length)} төлөлт',
              style: const TextStyle(fontWeight: FontWeight.w600, color: green),
            ),
            const SizedBox(height: 5),
            const Text(
              'Эх гэрээтэй тулгаж ноорог үүсгэнэ. Төлсөн дүн, зээлийн үлдэгдэл автоматаар бүртгэгдэхгүй.',
              style: TextStyle(fontSize: 13, color: muted),
            ),
            const SizedBox(height: 12),
            if (widget.aiEnabled) _LoanAiCheck.documents(status),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Нэр, дугаар, бараа',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilterChip(
                  label: const Text('Шалгах'),
                  selected: issuesOnly,
                  onSelected: (v) => setState(() => issuesOnly = v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: shown.isEmpty
                  ? const Center(child: Text('Гэрээ олдсонгүй'))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, index) {
                        final r = shown[index];
                        final warn = status[r]!;
                        final currency = r.field('currency');
                        final match = widget.directory.match(
                          borrower: r.borrower,
                          registration: r.field('companyRegister'),
                          phone: r.field('phone'),
                        );
                        final draft = r
                            .editable(widget.seller)
                            ?.withCompany(match.companyId);
                        final ready = draft != null;
                        final already = r.alreadyImported(widget.book);
                        return Card(
                          child: ExpansionTile(
                            key: PageStorageKey(r.id),
                            leading: Icon(
                              already
                                  ? Icons.task_alt
                                  : warn.isNotEmpty
                                  ? Icons.report_gmailerrorred
                                  : Icons.description_outlined,
                              color: warn.isNotEmpty ? warningInk : green,
                            ),
                            title: Text(
                              r.field('filename'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              '${r.field("agreementDate")}   ·   ${r.rows.length} төлөлт   ·   ${amount(r.data["total"], currency)}',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                            expandedCrossAxisAlignment:
                                CrossAxisAlignment.stretch,
                            childrenPadding: const EdgeInsets.fromLTRB(
                              18,
                              2,
                              18,
                              14,
                            ),
                            children: [
                              Text(
                                'Захиалагч   ${r.borrower}     № ${r.number}',
                              ),
                              Text(
                                match.reason,
                                style: TextStyle(
                                  color: match.companyId == null
                                      ? warningInk
                                      : _checkoutGreen,
                                ),
                              ),
                              Text(
                                'Урьдчилгаа   ${amount(r.data["downPayment"], currency)}',
                              ),
                              if (r.field('description').isNotEmpty)
                                Text(r.field('description')),
                              for (final w in warn)
                                Text(
                                  '• $w',
                                  style: const TextStyle(
                                    color: warningInk,
                                    fontSize: 13,
                                  ),
                                ),
                              if (widget.aiEnabled)
                                for (final w in r.messages('ai'))
                                  Text(
                                    'Өмнөх AI шалгалт  ·  $w',
                                    style: const TextStyle(
                                      color: violet,
                                      fontSize: 13,
                                    ),
                                  ),
                              const Divider(height: 18),
                              for (final entry in r.rows.indexed)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 35,
                                        child: Text('${entry.$1 + 1}'),
                                      ),
                                      Expanded(
                                        child: Text(
                                          '${entry.$2["due"] ?? "—"}',
                                        ),
                                      ),
                                      if (entry.$2['received'] != null)
                                        Flexible(
                                          child: Text(
                                            'Төлсөн ${amount(entry.$2["received"], currency)}',
                                          ),
                                        ),
                                      Flexible(
                                        child: Text(
                                          amount(entry.$2['amount'], currency),
                                          textAlign: TextAlign.end,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 10),
                              if (!ready)
                                const Text(
                                  'Дутуу эсвэл зөрүүтэй гэрээг эх баримттай тулгаад “Шинэ зээл” хэсэгт гараар оруулна уу.',
                                  style: TextStyle(color: muted, fontSize: 13),
                                ),
                              if (ready)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.icon(
                                    onPressed: already
                                        ? null
                                        : () => Navigator.pop(context, draft),
                                    icon: const Icon(Icons.edit_note),
                                    label: Text(
                                      already ? 'Бүртгэсэн' : 'Ноорогт нээх',
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Хаах'),
        ),
      ],
    );
  }
}
