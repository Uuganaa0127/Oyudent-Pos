import 'dart:convert';
import 'dart:typed_data';

import 'invoice_excel.dart';

DateTime loanToday() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 8));
  return DateTime.utc(now.year, now.month, now.day);
}

String loanDate(DateTime date) => date.toIso8601String().substring(0, 10);

DateTime? parseLoanDate(String value, {bool excel = false}) {
  if (excel) {
    final days = num.tryParse(value);
    if (days != null &&
        days >= 36526 &&
        days < 73051 &&
        days == days.truncate()) {
      return DateTime.utc(1899, 12, 30).add(Duration(days: days.toInt()));
    }
  }
  final match = RegExp(r'^(20\d\d)[./-](\d{1,2})[./-](\d{1,2})\.?$').firstMatch(
    value
        .trim()
        .replaceAll(RegExp(r'\s+он(?:ы)?\s+'), '.')
        .replaceAll(RegExp(r'\s+сар(?:ын)?\s+'), '.')
        .replaceFirst(RegExp(r'\s+өдөр$'), ''),
  );

  if (match == null) return null;
  final month = int.parse(match[2]!), day = int.parse(match[3]!);
  final result = DateTime.utc(int.parse(match[1]!), month, day);
  return result.month == month && result.day == day ? result : null;
}

// Keep the contract's decimal precision, including partial payments.
int? loanMinorUnits(String text) {
  final value = text.replaceAll(RegExp(r'[\s₮]'), '');
  if (!RegExp(r'^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$').hasMatch(value))
    return null;
  final parts = value.replaceAll(',', '').split('.');
  if (parts.first.length > 12) return null;
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

class Installment {
  Installment(this.due, this.amount, {this.received, this.note = ''});
  final DateTime due;
  final int amount;
  final String note;
  int? received;
  int get open => amount - (received ?? 0);
  String status(DateTime today) {
    if (open == 0) return 'Төлсөн';
    if (due.isBefore(today))
      return received == null ? 'Тулгах' : 'Хугацаа хэтэрсэн';
    if (received != null && received! > 0) return 'Хэсэгчлэн төлсөн';
    return due == today ? 'Өнөөдөр' : 'Хүлээгдэж буй';
  }
}

class Loan {
  Loan(this.source, this.rows) {
    if (rows.isEmpty || source.isEmpty) {
      throw const FormatException('Хуваарь эсвэл нэр дутуу байна.');
    }
  }
  final String source;
  final List<Installment> rows;
  String get name => source
      .replaceFirst(RegExp(r'\.docx$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  int get total => rows.fold(0, (s, r) => s + r.amount);
  int get paid => rows.fold(0, (s, r) => s + (r.received ?? 0));
  int get recordedBalance => total - paid;
  int unverified(DateTime today) =>
      rows.where((r) => r.due.isBefore(today) && r.received == null).length;
  int scheduled(DateTime today) =>
      rows.where((r) => !r.due.isBefore(today)).fold(0, (s, r) => s + r.amount);
  bool get checkDates =>
      rows.indexed.skip(1).any((e) => !e.$2.due.isAfter(rows[e.$1 - 1].due));
  Installment? next(DateTime today) {
    DateTime? first;
    int amount = 0;
    for (final row in rows) {
      if (row.open == 0 || row.due.isBefore(today)) continue;
      if (first == null || row.due.isBefore(first)) {
        first = row.due;
        amount = row.open;
      } else if (row.due == first) {
        amount += row.open;
      }
    }
    return first == null ? null : Installment(first, amount);
  }

  String? companyId;
  int overdue(DateTime today) => rows
      .where((r) => r.received != null && r.due.isBefore(today))
      .fold(0, (sum, r) => sum + r.open);
  bool sameSchedule(Loan other) =>
      source == other.source &&
      rows.length == other.rows.length &&
      rows.indexed.every(
        (e) =>
            e.$2.due == other.rows[e.$1].due &&
            e.$2.amount == other.rows[e.$1].amount,
      );
}

// Reference sheets are a snapshot of the source review. They never enter
// payment calculations and are retained on export.
const reviewColumns = [
  'Эх файл',
  'Гэрээ',
  'Ангилал',
  'Валют',
  'Мөр',
  'Хуваарийн дүн',
  'Тайлбар',
];
const excludedColumns = [
  'Эх файл',
  'Мөр',
  'Эхийн огноо',
  'Валют',
  'Төлөх дүн',
  'Ангилал',
];

/// A filename alone is never proof of customer identity. Offer only unique
/// normalized matches, then let the cashier approve each suggestion.
Map<Loan, String> suggestLoanCompanies(
  LoanBook book,
  Map<String, String> names,
) {
  String normalize(String name) => name
      .toLowerCase()
      .replaceAll('и\u0306', 'й')
      .replaceFirst(RegExp(r'^зээлийн гэрээ\s+'), '')
      .replaceAll(RegExp(r'№\s*\d+'), '')
      .replaceFirst(RegExp(r'\s+зээлийн гэрээ\s*$'), '')
      .replaceFirst(RegExp(r'\s+(ххк|llc)\s*$'), '')
      .replaceAll(RegExp(r'[\s"“”]'), '');
  final unique = <String, String?>{};
  for (final entry in names.entries) {
    final name = normalize(entry.value);
    if (name.length < 3) continue;
    unique[name] = unique.containsKey(name) ? null : entry.key;
  }
  final result = <Loan, String>{};
  for (final loan in book.loans) {
    final id = unique[normalize(loan.name)];
    if (loan.companyId == null && id != null) result[loan] = id;
  }
  return result;
}

/// Read the raw schedule, never the potentially stale cached Excel formulas.
LoanBook readLoanTracker(Uint8List bytes) {
  if (bytes.length > 40 * 1024 * 1024)
    throw const FormatException('Файл 40 МБ-аас том байна.');
  final groups = <String, List<Installment>>{};
  final ledger = excelRows(
    bytes,
    'Төлөлт',
    headerRow: 7,
    requiredHeaders: const {'Эх файл', 'Огноо', 'Төлөх дүн', 'Төлсөн дүн'},
  );
  for (final (i, row) in ledger.indexed) {
    final source = row['Эх файл'] ?? '';
    final due = parseLoanDate(row['Огноо'] ?? '', excel: true);
    final amount = loanMinorUnits(row['Төлөх дүн'] ?? '');
    final received = loanMinorUnits(row['Төлсөн дүн'] ?? '');
    if (source.isEmpty ||
        due == null ||
        amount == null ||
        amount <= 0 ||
        (row.containsKey('Төлсөн дүн') &&
            (received == null || received > amount))) {
      throw FormatException(
        'Төлөлт • ${i + 8}-р мөрийн нэр, огноо эсвэл дүн буруу байна.',
      );
    }
    (groups[source] ??= []).add(
      Installment(
        due,
        amount,
        received: received,
        note: row['Тэмдэглэл'] ?? '',
      ),
    );
  }
  if (groups.isEmpty) throw const FormatException('Хоосон хуваарь байна.');
  if (groups.keys.map((k) => k.toLowerCase()).toSet().length != groups.length) {
    throw const FormatException('Гэрээний нэр давхардсан байна.');
  }
  List<List<Object?>> reference(String sheet, List<String> headers) => [
    for (final r in excelRows(bytes, sheet, headerRow: 7, optional: true))
      [
        for (final h in headers)
          if (const ['Мөр', 'Хуваарийн дүн', 'Төлөх дүн'].contains(h))
            num.tryParse(r[h] ?? '') ?? r[h]
          else
            r[h],
      ],
  ];
  final review = reference('Эх сурвалж', reviewColumns);
  final excluded = reference('Тусдаа', excludedColumns);
  for (final row in review) {
    if (!groups.containsKey(row.first)) continue;
    if (row[3] != null && row[3] != 'MNT')
      throw const FormatException('Зөвхөн төгрөгийн хуваарь оруулна уу.');
  }
  if (excluded.any((row) => groups.containsKey(row.first))) {
    throw const FormatException('Ижил гэрээ Тусдаа ба Төлөлт хуудсанд байна.');
  }
  return LoanBook(
    [for (final e in groups.entries) Loan(e.key, e.value)],
    review: review,
    excluded: excluded,
  );
}

class LoanBook {
  LoanBook(this.loans, {this.review = const [], this.excluded = const []});
  final List<Loan> loans;
  final List<List<Object?>> review, excluded;
  int get rowCount => loans.fold(0, (sum, l) => sum + l.rows.length);
  int get heldCount => excluded.map((r) => r.first).toSet().length;
  int week(DateTime today) => loans
      .expand((l) => l.rows)
      .where(
        (r) => !r.due.isBefore(today) && r.due.difference(today).inDays < 7,
      )
      .fold(0, (n, r) => n + r.open);
  List<Loan> forCompany(String? id) =>
      id == null ? [] : loans.where((l) => l.companyId == id).toList();

  // Reuse local links only when the entire ordered schedule still matches.
  // Dates alone are ambiguous when a source lists the same day twice.
  ({int replaced, int conflicts, int kept}) reconcile(LoanBook previous) {
    final old = {for (final loan in previous.loans) loan.source: loan};
    int matched = 0, conflicts = 0, kept = 0;
    for (final loan in loans) {
      final existing = old[loan.source];
      if (existing == null || !loan.sameSchedule(existing)) continue;
      matched++;
      loan.companyId = existing.companyId;
      for (final (i, row) in loan.rows.indexed) {
        final paid = existing.rows[i].received;
        if (paid == null) continue;
        if (row.received == null) {
          row.received = paid;
          kept++;
        } else if (row.received != paid) {
          conflicts++;
        }
      }
    }
    return (replaced: old.length - matched, conflicts: conflicts, kept: kept);
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'loans': [
      for (final l in loans)
        {
          'source': l.source,
          'company': l.companyId,
          'rows': [
            for (final r in l.rows)
              [loanDate(r.due), r.amount, r.received, r.note],
          ],
        },
    ],
    'review': review,
    'excluded': excluded,
  };
  factory LoanBook.restore(String text) {
    final data = jsonDecode(text) as Map;
    if (data['version'] != 1) throw const FormatException();
    return LoanBook(
      [
        for (final entry in data['loans'])
          Loan(entry['source'], [
            for (final r in entry['rows'])
              Installment(
                parseLoanDate(r[0])!,
                r[1],
                received: r[2],
                note: r[3],
              ),
          ])..companyId = entry['company'],
      ],
      review: List<List<Object?>>.from(data['review']),
      excluded: List<List<Object?>>.from(data['excluded']),
    );
  }
}
