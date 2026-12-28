part of '../main.dart';

String _paymentDescription(RecordRow e) {
  final number = e['bankNumber']?.toString() ?? '';
  final masked = number.length >= 4
      ? '•••• ${number.substring(number.length - 4)}'
      : '';
  return [
    e['day'],
    tenders[e['method']] ?? 'Төлөөгүй',
    _mnt(e['amount']),
    if (masked.isNotEmpty) '${e['bankName'] ?? ''} $masked'.trim(),
    if (e['kind'] == 'payment')
      e['bankKey'] != null
          ? 'Хуулгатай тулгасан'
          : e['method'] == 'bank'
          ? 'Гараар · Автоматаар тулгаагүй'
          : 'Гараар',
  ].join(' · ');
}

Future<RegisterSnapshot?> _collectPayment(
  BuildContext context,
  RecordRow row, {
  required OyudentApi api,
  required List<RecordRow> branches,
  required String branchName,
  required PaymentRegister register,
  required RegisterSnapshot original,
  Deposit? tx,
  VoidCallback? onConfirmed,
}) async {
  final due = tx == null ? original.due(row) : original.bankDue(row);
  if (due == null || due == 0) return null;
  String method = tx == null ? 'cash' : 'bank';
  String input = ((tx?.amount ?? due) / 100).toStringAsFixed(2);
  var date = tx?.day ?? businessDay();
  final branch = row['branch_id'].toString();
  final accounts = original.accounts(branch);
  for (final k in ['vat_bank_account_number', 'no_vat_bank_account_number']) {
    final raw = '${row[k] ?? ''}';
    if (validBankNumber(raw))
      accounts.putIfAbsent(
        cleanBankNumber(raw),
        () => k.startsWith('no_') ? 'НӨАТ-гүй' : 'НӨАТ-тай',
      );
  }
  var number = tx?.account ?? '';
  var bank = accounts[number] ?? '';
  var adding = accounts.isEmpty;
  final issued = DateTime.tryParse('${row['invoice_date']}');
  final today = loanToday();
  final earliest = issued == null
      ? DateTime.utc(2000)
      : DateTime.utc(issued.year, issued.month, issued.day);

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final amount = method == 'unpaid' ? 0 : loanMinorUnits(input);
        final dateError = original.closed.containsKey((branch, date))
            ? 'Энэ өдрийг хаасан байна.'
            : date.compareTo(loanDate(earliest)) < 0
            ? 'Төлөлт баримтын огнооноос өмнө байна.'
            : null;
        final bankError =
            tx == null && method == 'bank' && !validBankNumber(number);
        final valid =
            dateError == null &&
            !bankError &&
            (method == 'unpaid' ||
                (amount != null && amount > 0 && amount <= due));
        return AlertDialog(
          title: Text(tx == null ? 'Төлбөр бүртгэх' : 'Банкны гүйлгээ тулгах'),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _invoiceLabel(row),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${branchName} · $date\nБаримтын дүн ${_mnt(invoiceTotal(row))}   Үлдэгдэл ${_mnt(due)}',
                  ),
                  const SizedBox(height: 14),
                  if (tx != null && !_delivered(row))
                    Text(
                      '${_ZarlagaInvoicePageState.labels[row["status_code"]]} · '
                      '${tx.amount == due ? "Бүрэн төлсний дараа хүргэлтийг тусад нь баталгаажуулна." : "Хэсэгчилсэн төлөлт. Хүргэлтийн төлөв хэвээр үлдэнэ."}',
                      style: const TextStyle(color: warningInk),
                    ),
                  if (tx != null)
                    Text(
                      '${tx.sourceLabel} · ${tx.dateTime} · ${invoiceVatLabel(row)}\n'
                      '${tx.payer}  ${tx.memo}\n${tx.reference}  ${_mnt(tx.amount)}',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  else ...[
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final e in {
                          ...tenders,
                          if (original.records(row).isEmpty)
                            'unpaid': 'Төлөөгүй',
                        }.entries)
                          ChoiceChip(
                            label: Text(e.value),
                            selected: method == e.key,
                            onSelected: (_) => update(() => method = e.key),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today_outlined, size: 17),
                      label: Text('Төлсөн огноо · $date'),
                      onPressed: earliest.isAfter(today)
                          ? null
                          : () async {
                              final d = await showDatePicker(
                                context: ctx,
                                initialDate: parseLoanDate(date),
                                firstDate: earliest,
                                lastDate: today,
                              );
                              if (d != null && ctx.mounted)
                                update(() => date = loanDate(d));
                            },
                    ),
                    if (method == 'bank') ...[
                      if (accounts.isNotEmpty)
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: adding
                              ? ''
                              : number.isEmpty
                              ? null
                              : number,
                          decoration: const InputDecoration(
                            labelText: 'Хүлээн авсан данс',
                          ),
                          items: [
                            for (final e in accounts.entries)
                              DropdownMenuItem(
                                value: e.key,
                                child: Text(
                                  '${e.value} · ${e.key}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            const DropdownMenuItem(
                              value: '',
                              child: Text('+ Данс нэмэх'),
                            ),
                          ],
                          onChanged: (v) => update(() {
                            adding = v == null || v.isEmpty;
                            number = v ?? '';
                            bank = accounts[number] ?? '';
                          }),
                        ),
                      if (adding) ...[
                        TextFormField(
                          key: const ValueKey('bank-name'),
                          initialValue: bank,
                          maxLength: 64,
                          decoration: const InputDecoration(
                            labelText: 'Банкны нэр',
                            counterText: '',
                          ),
                          onChanged: (v) => bank = v,
                        ),
                        TextFormField(
                          key: const ValueKey('bank-number'),
                          initialValue: number,
                          decoration: const InputDecoration(
                            labelText: 'Дансны дугаар / IBAN',
                            helperText: 'Дараагийн удаа энэ салбарын жагсаалтаас сонгоно.',
                          ),
                          onChanged: (v) => update(() => number = v),
                        ),
                      ],
                    ],
                    if (method != 'unpaid')
                      TextFormField(
                        key: const ValueKey('amount'),
                        initialValue: input,
                        onChanged: (v) => update(() => input = v),
                        decoration: const InputDecoration(
                          labelText: 'Хүлээн авсан дүн (₮)',
                        ),
                      ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    valid
                        ? 'Бүртгэсний дараах үлдэгдэл ${_mnt(due - amount!)}'
                        : dateError ??
                              (bankError
                                  ? 'Хүлээн авсан дансаа оруулна уу.'
                                  : 'Дүнг шалгана уу.'),
                    style: TextStyle(color: valid ? green : errorInk),
                  ),
                  Text(
                    register is ServerRegister
                        ? 'Админ системд бүртгэнэ. Бүх касст харагдана.'
                        : '${register.label} · Админ системд илгээхгүй.',
                    style: const TextStyle(color: muted),
                  ),
                  if (tx == null && method == 'bank')
                    const Text(
                      'Гараар · Хуулгатай автоматаар тулгаагүй',
                      style: TextStyle(color: warningInk, fontSize: 12),
                    ),
                  if (tx != null)
                    const Text(
                      'Банкны эх хуулга, данс, дүн, баримтыг тулгаж баталгаажуулна уу.',
                      style: TextStyle(color: warningInk),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Болих'),
            ),
            FilledButton(
              onPressed: valid ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Баталгаажуулах'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true || !context.mounted) return null;
  onConfirmed?.call();
  final current = await _verifiedInvoice(
    api,
    row,
    branches,
    statement: tx != null,
  );
  if (!context.mounted) return null;
  return register.record(
    current,
    revision: original.entries.length,
    day: date,
    amount: method == 'unpaid' ? 0 : loanMinorUnits(input)!,
    method: method,
    bankNumber: method == 'bank' ? number : '',
    bankName: method == 'bank' ? bank : '',
    bankKey: tx?.dayKey,
    bankEventKey: tx?.key,
  );
}

Future<RecordRow> _verifiedInvoice(
  OyudentApi api,
  RecordRow row,
  List<RecordRow> branches, {
  required bool statement,
}) async {
  final detail = await api.orderDetails(row['id'].toString());
  final current = <String, dynamic>{...row, ...detail};
  if (detail['id']?.toString() != row['id'].toString() ||
      detail['status_code'] != row['status_code'] ||
      _destinationBranch(current, branches) != null ||
      (invoiceTotal(detail) != null &&
          invoiceTotal(detail) != invoiceTotal(row)) ||
      invoiceStamp(current) != invoiceStamp(row) ||
      !(statement ? eligibleBankInvoice(current) : eligibleInvoice(current))) {
    throw const FormatException(
      'Баримтын дүн эсвэл төлөв өөрчлөгдсөн байна. Дахин ачаална уу.',
    );
  }
  return current;
}
