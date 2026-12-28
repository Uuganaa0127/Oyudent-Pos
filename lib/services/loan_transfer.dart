import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import 'loan_api.dart';
import 'loan_excel.dart';
import 'loan_review.dart';
import 'loan_workbook.dart';
import 'loans.dart';
import 'oyudent_api.dart';

/// A generated workbook is re-read before leaving the PC. Only the selected
/// schedules are included. The Word file is never sent to the API.
class LoanWorkbookDraft {
  LoanWorkbookDraft._(this.bytes, this.book, {bool serverNotes = false})
    : _serverNotes = serverNotes;

  final Uint8List bytes;
  final LoanBook book;
  final bool _serverNotes;
  static const filename = 'Oyudent-Loan-Tracker.xlsx';

  static LoanWorkbookDraft build(
    ({Uint8List template, List<Loan> loans}) input,
  ) => buildWithHeld((
    template: input.template,
    loans: input.loans,
    held: const [],
  ));

  /// Include the native paid-date column and a receipt line for older
  /// importers. The regular workbook and local notes remain unmodified.
  static LoanWorkbookDraft forServer(
    ({Uint8List template, List<Loan> loans}) input,
  ) {
    final upload = build((
      template: input.template,
      loans: [
        for (final loan in input.loans)
          loan.withRows([
            for (final row in loan.rows)
              Installment(
                row.due,
                row.amount,
                received: row.received,
                paidDate: row.paidDate,
                note: loanUploadNote(row),
              ),
          ]),
      ],
    ));
    // build() already compared every encoded cell against the bytes just
    // written. Compare the server response to the original receipt instead.
    return LoanWorkbookDraft._(
      upload.bytes,
      upload.book.copyWith(
        loans: [
          for (final loan in input.loans)
            loan.withRows([for (final row in loan.rows) row.copy()]),
        ],
      ),
      serverNotes: true,
    );
  }

  bool matchesUpload(Loan loan) =>
      book.excluded.isEmpty &&
      book.loans.length == 1 &&
      book.loans.single.sameSchedule(loan) &&
      book.review.single[1] == loan.agreement?.contractNumber &&
      book.loans.single.rows.indexed.every(
        (pair) => listEquals(pair.$2.toRow(), loan.rows[pair.$1].toRow()),
      );

  static bool canHold(ReviewedAgreement? record) {
    if (record == null ||
        !const {'USD', 'EUR'}.contains(record.field('currency')) ||
        record.field('filename').isEmpty)
      return false;
    final rows = record.rows;
    return rows.isNotEmpty &&
        rows.length <= 600 &&
        rows.every(
          (row) =>
              row['amount'] is int &&
              (row['received'] == null || row['received'] is int),
        );
  }

  static LoanWorkbookDraft buildWithHeld(
    ({Uint8List template, List<Loan> loans, List<ReviewedAgreement> held})
    input,
  ) {
    final excluded = <List<Object?>>[];
    final review = <List<Object?>>[];
    final names = <String>{};
    for (final record in input.held) {
      final source = record
          .field('filename')
          .split(RegExp(r'[/\\]'))
          .last
          .replaceFirst(RegExp(r'^[_\s]+'), '')
          .replaceAll(RegExp(r'\s+'), ' ');
      if (!canHold(record) || !names.add(source.toLowerCase())) {
        throw const FormatException(
          'Тусдаа гэрээний нэр, валют, хуваарийг шалгана уу.',
        );
      }
      final currency = record.field('currency');
      final rows = record.rows;
      var total = 0;
      DateTime? previous = parseLoanDate(record.field('agreementDate'));
      String? literal(Object? value) {
        final text = value?.toString().trim() ?? '';
        return text.isEmpty ? null : text;
      }

      for (final (i, row) in rows.indexed) {
        final due = parseLoanDate('${row['due']}');
        final amount = row['amount'] as int;
        final received = row['received'] as int?;
        final paid = literal(row['rawPaidDate']) ?? literal(row['paidDate']);
        final notes = [
          if (literal(row['note']) case final note?) note,
          if (due == null || (previous != null && !due.isAfter(previous)))
            'Төлөх огноог нягтлах',
          if (paid != null && row['paidDate'] == null) 'Төлсөн огноог нягтлах',
        ];
        previous = due ?? previous;
        total += amount;
        excluded.add([
          source,
          i + 1,
          literal(row['rawDue']) ?? literal(row['due']),
          currency,
          amount / 100,
          'Тусдаа',
          received == null ? null : received / 100,
          paid,
          notes.isEmpty ? 'Валютын гэрээ' : notes.join(' · '),
        ]);
      }
      review.add([
        source,
        literal(record.number),
        'Тусдаа',
        currency,
        rows.length,
        total / 100,
        'Төгрөгийн үлдэгдэлд ороогүй',
      ]);
    }
    final bytes = makeLoanWorkbook(
      input.template,
      input.loans,
      loanToday(),
      excluded: excluded,
      heldReview: review,
    );
    final decoded = readLoanTracker(bytes);
    if (decoded.loans.length != input.loans.length ||
        decoded.review.length != input.loans.length + review.length ||
        decoded.excluded.length != excluded.length ||
        excluded.indexed.any(
          (e) => !listEquals(e.$2, decoded.excluded[e.$1]),
        ) ||
        review.indexed.any(
          (e) => !listEquals(e.$2, decoded.review[input.loans.length + e.$1]),
        )) {
      throw const FormatException(
        'Excel файлын гэрээ, мөр эсвэл дүн эх баримттай зөрлөө.',
      );
    }
    for (final (i, expected) in input.loans.indexed) {
      final actual = decoded.loans[i];
      final source = decoded.review[i];
      if (!actual.sameSchedule(expected) ||
          source.first != expected.source ||
          source[1] != expected.agreement?.contractNumber ||
          actual.rows.indexed.any(
            (pair) =>
                jsonEncode(pair.$2.toRow()) !=
                jsonEncode(expected.rows[pair.$1].toRow()),
          )) {
        throw const FormatException(
          'Excel файл эх хуваарьтай таарахгүй байна.',
        );
      }
    }
    return LoanWorkbookDraft._(bytes, decoded);
  }

  /// A foreign-currency workbook contains only evidence in Тусдаа. Never
  /// use a returned token, even if the server offers one for an empty import.
  Future<bool> previewHeld(OyudentApi api) async {
    if (book.loans.isNotEmpty || book.excluded.isEmpty) {
      throw const FormatException('Зөвхөн Тусдаа хуудас илгээнэ үү.');
    }
    final body = await api.uploadWorkbook(
      '${LoanApi.root}/import/preview',
      bytes,
      filename: filename,
    );
    final data = body['data'];
    return body['status'] == 'success' &&
        data is LoanRow &&
        data['errors'] is List &&
        (data['errors'] as List).isEmpty &&
        int.tryParse('${data['excludedCount']}') == book.excluded.length &&
        data['loans'] != null &&
        loanRows(data['loans']).isEmpty;
  }

  Future<LoanUploadPreview> preview(OyudentApi api) async {
    if (book.excluded.isNotEmpty || book.loans.isEmpty) {
      throw const FormatException(
        'Серверт зөвхөн төгрөгийн хуваарийг бүртгэнэ.',
      );
    }
    final body = await api.uploadWorkbook(
      '${LoanApi.root}/import/preview',
      bytes,
      filename: filename,
    );
    final data = body['data'];
    if (body['status'] != 'success' ||
        data is! LoanRow ||
        data['errors'] is! List ||
        data['warnings'] is! List) {
      throw const FormatException(
        'Серверийн урьдчилсан шалгалтын хариу дутуу байна.',
      );
    }
    final errors = {for (final e in data['errors']) '$e'.trim()};
    final warnings = {for (final w in data['warnings']) '$w'.trim()};
    final token = data['token'];
    final fresh = <String>[], existing = <String>[];
    final expected = <String, Loan>{};
    final seen = <Loan>{};
    final problems = <String>{};
    for (final loan in book.loans) {
      final key = _previewKey({'sourceFile': loan.source});
      if (key == null || key.isEmpty) {
        problems.add('Excel файлд гэрээний нэр эсвэл дугаар дутуу байна.');
      } else if (expected.containsKey(key)) {
        problems.add(
          '${loan.name} · Excel файлд гэрээний нэр давхардсан байна.',
        );
      } else {
        expected[key] = loan;
      }
    }
    Object? rows = data['loans'];
    while (rows is Map) {
      rows = rows['items'] ?? rows['rows'] ?? rows['data'];
    }
    if (rows is! List) {
      problems.add('Серверийн гэрээний жагсаалт дутуу эсвэл буруу байна.');
      rows = const [];
    }
    for (final value in rows) {
      if (value is! LoanRow) {
        problems.add('Серверийн гэрээний жагсаалтад буруу мөр байна.');
        continue;
      }
      final key = _previewKey(value);
      if (key == '') {
        problems.add('Сервер гэрээний нэр, эх файлын нэрийг буцаасангүй.');
        continue;
      }
      final loan = expected[key];
      if (loan == null) {
        final label =
            value['name'] ?? value['sourceFile'] ?? value['source_file'];
        final returned = label is String && label.trim().isNotEmpty
            ? ' “${label.trim()}”'
            : '';
        problems.add(
          'Серверээс ирсэн$returned гэрээний нэр эсвэл дугаар Excel файлтай зөрж байна.',
        );
        continue;
      }
      if (!seen.add(loan)) {
        problems.add('${loan.name} · Сервер нэг гэрээг давхар буцаасан байна.');
        continue;
      }
      if (value['exists'] is! bool) {
        problems.add('${loan.name} · Сервер бүртгэлтэй эсэхийг буцаасангүй.');
        continue;
      }
      if (value['exists'] == true) {
        existing.add(loan.name);
        continue;
      }
      fresh.add(loan.name);
      // Older previews provide only the names. Never assume a missing
      // receipt, including a confirmed zero, survived a summary-only import.
      if (value['schedules'] == null &&
          loan.rows.every((r) => r.received == null && r.note.isEmpty)) {
        warnings.add(
          '${loan.name} · Сервер зөвхөн нэрийг буцаалаа. Хуваарийг Excel файлтай энэ компьютерт тулгасан.',
        );
      } else if (value['schedules'] == null) {
        errors.add(
          '${loan.name} · Серверээс хуваарь ирээгүй тул төлсөн дүн, огноог баталгаажуулж чадсангүй.',
        );
      } else if (!_matches(loan, value['schedules'])) {
        errors.add(
          '${loan.name} · Серверийн хуваарь Excel файлтай зөрж байна.',
        );
      }
    }
    // A mismatched or malformed row already explains why a name is missing.
    if (errors.isEmpty &&
        problems.isEmpty &&
        seen.length != book.loans.length) {
      final missing = book.loans
          .where((l) => !seen.contains(l))
          .map((l) => l.name);
      problems.add('Сервер дараах гэрээг буцаасангүй · ${missing.join(', ')}');
    }
    errors.addAll(problems);
    if (data['rowCount'] != null &&
        errors.isEmpty &&
        existing.isEmpty &&
        int.tryParse('${data['rowCount']}') != book.rowCount) {
      errors.add('Серверийн төлөлтийн мөрийн тоо Excel файлтай зөрж байна.');
    }
    if (fresh.isNotEmpty && (token is! String || token.trim().isEmpty)) {
      errors.add('Баталгаажуулах код дутуу байна. Дахин шалгана уу.');
    }
    if ((int.tryParse('${data['excludedCount'] ?? 0}') ?? -1) != 0) {
      errors.add('Сервер төлөлтийн мөр хассан байна.');
    }
    return LoanUploadPreview._(
      api,
      token is String ? token : '',
      fresh,
      existing,
      errors.toList(),
      warnings.difference(errors).toList(),
    );
  }

  // Retain all letters, punctuation and leading zeros. A borrower alone must
  // never identify a numbered contract, even if its schedule happens to match.
  static String? _previewKey(LoanRow row) {
    String clean(String text) => text
        .toLowerCase()
        .replaceAll(RegExp(r'[\u200B-\u200D\u2060\uFEFF]'), '')
        .replaceAll(RegExp(r'[\s_]+'), ' ')
        .trim();
    final names = <String>{}, numbers = <String>{};
    for (final field in ['name', 'sourceFile', 'source_file']) {
      final raw = row[field];
      if (raw == null) continue;
      if (raw is! String) return null;
      final name = clean(raw).replaceFirst(RegExp(r'\.docx$'), '').trim();
      if (name.isEmpty) continue;
      final mark = name.lastIndexOf('№');
      if (mark == -1) {
        names.add(name);
      } else {
        if (mark == 0 || mark == name.length - 1) return null;
        names.add(name.substring(0, mark).trim());
        numbers.add(name.substring(mark + 1).trim());
      }
    }
    if (names.isEmpty) return '';
    for (final field in ['contractNumber', 'contract_number']) {
      final raw = row[field];
      if (raw == null) continue;
      if (raw is! String && raw is! int) return null;
      final number = clean('$raw');
      if (number.isNotEmpty)
        numbers.add(number.replaceFirst(RegExp(r'^№ *'), ''));
    }
    if (names.length != 1 || numbers.length > 1 || numbers.contains('')) {
      return null;
    }
    return numbers.isEmpty
        ? names.single
        : '${names.single} №${numbers.single}';
  }

  bool _matches(Loan loan, Object? rows) {
    if (rows is! List || rows.length != loan.rows.length) return false;
    final byDate = {for (final row in loan.rows) loanDate(row.due): row};
    if (byDate.length != loan.rows.length) return false;
    for (final record in rows) {
      if (record is! LoanRow) return false;
      final actual = serverInstallment({
        'paidAmount': null,
        ...record,
      }, preview: true);
      if (actual == null) return false;
      if (!_serverNotes && actual.note != (record['note']?.toString() ?? '')) {
        return false;
      }
      final paidDate =
          record['paidDate'] ??
          record['paid_date'] ??
          record['paidAt'] ??
          record['paid_at'];
      if (paidDate != null &&
          paidDate.toString().isNotEmpty &&
          actual.paidDate == null) {
        return false;
      }
      final expected = byDate.remove(loanDate(actual.due));
      if (expected == null ||
          expected.amount != actual.amount ||
          actual.received != expected.received ||
          actual.paidDate != expected.paidDate ||
          actual.note != expected.note) {
        return false;
      }
    }
    return byDate.isEmpty;
  }
}

/// The server-issued preview token belongs to one session and one workbook.
/// Never repeat a commit after a timeout. Start with a new preview instead.
class LoanUploadPreview {
  LoanUploadPreview._(
    this._api,
    this._token,
    List<String> added,
    List<String> skipped,
    List<String> failures,
    List<String> notices,
  ) : fresh = List.unmodifiable(added),
      existing = List.unmodifiable(skipped),
      errors = List.unmodifiable(failures),
      warnings = List.unmodifiable(notices);

  final OyudentApi _api;
  final String _token;
  final List<String> fresh, existing, errors, warnings;
  bool _used = false;
  bool get ready =>
      !_used && errors.isEmpty && fresh.isNotEmpty && _token.isNotEmpty;

  Future<int> commit() async {
    if (!ready) throw const FormatException('Excel файлыг дахин шалгана уу.');
    _used = true;
    final result = await _api.post('${LoanApi.root}/import/commit', {
      'token': _token,
    });
    final data = result['data'];
    final created = data is LoanRow ? int.tryParse('${data['created']}') : null;
    if (result['status'] != 'success' ||
        created == null ||
        created < 0 ||
        created > fresh.length) {
      throw const FormatException(
        'Хадгалсан эсэхийг серверийн гэрээ цэсээс шалгана уу.',
      );
    }
    return created;
  }
}
