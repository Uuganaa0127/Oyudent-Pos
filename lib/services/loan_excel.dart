import 'dart:typed_data';

import 'invoice_excel.dart';
import 'loans.dart';

/// Read the tracker’s original installments, never the cached balances in Зээл.
/// Monetary values stay in hundredths. Blank, zero and partial receipts differ.
LoanBook readLoanTracker(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > 12 * 1024 * 1024) {
    throw const FormatException('Хоосон эсвэл 12 МБ-аас том файл байна.');
  }
  try {
    return _tracker(bytes);
  } on FormatException {
    rethrow;
  } on Exception {
    throw const FormatException('Зээлийн Excel файлыг уншиж чадсангүй.');
  } on RangeError {
    throw const FormatException('Excel нүдний өгөгдөл буруу байна.');
  }
}

LoanBook _tracker(Uint8List bytes) {
  final ledger = excelRows(
    bytes,
    'Төлөлт',
    headerRow: 7,
    requiredHeaders: const {'Эх файл', 'Огноо', 'Төлөх дүн', 'Төлсөн дүн'},
    optionalHeaders: const {'Тэмдэглэл', 'Төлсөн огноо'},
  );
  final schedules = <String, List<Installment>>{};
  final today = loanToday();
  for (final (index, row) in ledger.indexed) {
    final source = row['Эх файл'];
    final due = parseLoanDate(row['Огноо'] ?? '', excel: true);
    final amount = loanMinorUnits(row['Төлөх дүн'] ?? '');
    final received = loanMinorUnits(row['Төлсөн дүн'] ?? '');
    final paidDate = parseLoanDate(row['Төлсөн огноо'] ?? '', excel: true);
    if (source == null ||
        due == null ||
        amount == null ||
        amount <= 0 ||
        (row.containsKey('Төлсөн дүн') &&
            (received == null || received > amount)) ||
        (row.containsKey('Төлсөн огноо') &&
            (paidDate == null ||
                paidDate.isAfter(today) ||
                (received ?? 0) <= 0))) {
      throw FormatException(
        'Төлөлт • ${index + 8}-р мөрийн нэр, огноо эсвэл дүнг шалгана уу.',
      );
    }
    (schedules[source] ??= []).add(
      Installment(
        due,
        amount,
        received: received,
        paidDate: paidDate,
        note: row['Тэмдэглэл'] ?? '',
      ),
    );
  }
  final loans = [for (final e in schedules.entries) Loan(e.key, e.value)];
  final names = loans.map((l) => l.name.toLowerCase()).toSet();
  if (names.contains('') || names.length != loans.length) {
    throw const FormatException('Гэрээний нэр дутуу эсвэл давхардсан байна.');
  }

  // Source and held sheets are metadata only. Never merge their amounts
  // into live contracts or infer a payment from a status label.
  List<List<Object?>> reference(String sheet, List<String> columns) {
    final rows = excelRows(
      bytes,
      sheet,
      optional: true,
      headerRow: 7,
      requiredHeaders: const {'Эх файл', 'Валют'},
      optionalHeaders: columns.toSet(),
    );
    return [
      for (final row in rows)
        [
          for (final key in columns)
            if (const {
              'Мөр',
              'Хуваарийн дүн',
              'Төлөх дүн',
              'Төлсөн дүн',
            }.contains(key))
              num.tryParse(row[key] ?? '') ?? row[key]
            else
              row[key],
        ],
    ];
  }

  final review = reference('Эх сурвалж', const [
    'Эх файл',
    'Гэрээ',
    'Ангилал',
    'Валют',
    'Мөр',
    'Хуваарийн дүн',
    'Тайлбар',
  ]);
  final held = reference('Тусдаа', const [
    'Эх файл',
    'Мөр',
    'Эхийн огноо',
    'Валют',
    'Төлөх дүн',
    'Ангилал',
    'Төлсөн дүн',
    'Төлсөн огноо',
    'Тэмдэглэл',
  ]);
  if (ledger.isEmpty &&
      (held.isEmpty || held.any((r) => r.first == null || r[3] == null))) {
    throw const FormatException('Хоосон хуваарь байна.');
  }
  // Preserve the original six fields for older workbooks without receipts.
  final excluded = held.any((r) => r[6] != null || r[7] != null || r[8] != null)
      ? held
      : [for (final row in held) row.sublist(0, 6)];
  for (final row in review) {
    if (schedules.containsKey(row.first) &&
        row[3] != null &&
        !const {
          'MNT',
          '₮',
          'ТӨГРӨГ',
        }.contains(row[3].toString().toUpperCase())) {
      throw const FormatException('Зөвхөн төгрөгийн хуваарь оруулна уу.');
    }
  }
  if (excluded.any((row) => schedules.containsKey(row.first))) {
    throw const FormatException('Ижил гэрээ Тусдаа ба Төлөлт хуудсанд байна.');
  }
  return LoanBook(loans, review: review, excluded: excluded);
}
