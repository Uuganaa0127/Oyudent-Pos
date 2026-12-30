import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_excel.dart';
import 'package:oyudent_pos/services/loan_import.dart';
import 'package:oyudent_pos/services/loan_company_match.dart';
import 'package:oyudent_pos/services/loans.dart';

const headers = [
  'Эх файл',
  'Огноо',
  'Төлөх дүн',
  'Төлсөн дүн',
  'Үлдэх дүн',
  'Тэмдэглэл',
  'Төлсөн огноо',
];
const example = ['A.docx', '45658', '100.25', '', '=0', 'Шалгах'];

Uint8List tracker(
  List<List<String>> payments, {
  List<String> columns = headers,
  String? currency,
  String? held,
  bool date1904 = false,
}) {
  final archive = Archive();
  void add(String path, String xml) =>
      archive.addFile(ArchiveFile.string(path, xml));
  final sheets = {
    'Төлөлт': [columns, ...payments],
    if (currency != null)
      'Эх сурвалж': [
        ['Эх файл', 'Гэрээ', 'Валют', 'Мөр'],
        ['A.docx', 'A', currency, '1'],
      ],
    if (held != null)
      'Тусдаа': [
        ['Эх файл', 'Валют', 'Төлөх дүн'],
        [held, 'EUR', '456'],
      ],
  };
  final names = StringBuffer(), links = StringBuffer();
  for (final (i, entry) in sheets.entries.indexed) {
    names.write('<sheet name="${entry.key}" r:id="s$i"/>');
    links.write('<Relationship Id="s$i" Target="worksheets/s$i.xml"/>');
    final rows = StringBuffer();
    for (final (j, row) in entry.value.indexed) {
      rows.write('<row r="${j + 7}">');
      for (final (k, value) in row.indexed) {
        final col = String.fromCharCode(66 + k);
        final content = value.startsWith('=')
            ? '<f>0</f><v>0</v>'
            : '<v>$value</v>';
        rows.write('<c r="$col${j + 7}">$content</c>');
      }
      rows.write('</row>');
    }
    add(
      'xl/worksheets/s$i.xml',
      '<worksheet><sheetData>$rows</sheetData></worksheet>',
    );
  }
  add(
    'xl/workbook.xml',
    '<workbook xmlns:r="r"><workbookPr date1904="$date1904"/><sheets>$names</sheets></workbook>',
  );
  add('xl/_rels/workbook.xml.rels', '<Relationships>$links</Relationships>');
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('Offline Excel preview matches the buyer, isolates held rows and blocks duplicate contracts', () {
    final bytes = tracker([
      ['Sample №17.docx', '2025-01-02', '100', '10'],
    ], held: 'Other');
    final entries = parseLoanFile((
      file: (name: 'report.XLSX', bytes: bytes),
      seller: '',
    ));
    final directory = LoanCompanyDirectory([
      {'id': 'buyer', 'name': 'Sample'},
    ]);
    final preview = previewLoanReport(LoanBook([]), entries, directory);
    expect(preview.first.companyId, 'buyer');
    expect(preview.last.eligible, isFalse);
    expect(preview.last.item.problem, contains('Тусдаа'));
    final book = appendLoanReport(LoanBook([]), preview);
    expect(book.loans.single.recordedBalance, 9000);
    expect(previewLoanReport(book, entries, directory).first.duplicate, isTrue);
    for (final (name, duplicate) in [
      ('“Sample” ХХК № 17', true),
      ('Another company № 17', false),
      ('Sample № 18', false),
    ]) {
      final other = LoanBook([Loan(name, book.loans.single.rows)]);
      expect(
        previewLoanReport(other, entries, directory).first.duplicate,
        duplicate,
        reason: name,
      );
    }
  });
  test('Tracker reads literal amounts, ignores formulas in totals and isolates held rows', () {
    final book = readLoanTracker(
      tracker(
        [
          example,
          ['B', '2025-01-02', '100', '0'],
          ['B', '2025-01-02', '1,234.56', '0.01', '', '', '45659'],
          ['B', '2025-02-01', '123', '123'],
        ],
        currency: 'MNT',
        held: 'Held',
      ),
    );
    expect(book.rowCount, 4);
    expect(book.loans.map((l) => l.source), ['A.docx', 'B']);
    expect(book.loans.first.rows.single.toRow(), [
      '2025-01-01',
      10025,
      null,
      'Шалгах',
    ]);
    final rows = book.loans.last.rows;
    expect(rows.first.received, 0);
    expect(rows[1].toRow(), ['2025-01-02', 123456, 1, '', '2025-01-02']);
    expect(rows.last.paidDate, isNull);
    expect(book.review.single, ['A.docx', 'A', null, 'MNT', 1, null, null]);
    expect(book.excluded.single, ['Held', null, null, 'EUR', 456, null]);
  });

  test(
    'Original tracker requires no receipt-date column or optional sheets',
    () {
      final book = readLoanTracker(
        tracker([example], columns: headers.take(6).toList()),
      );
      expect(book.loans.single.total, 10025);
      expect(book.review, isEmpty);
      expect(book.excluded, isEmpty);
    },
  );

  test('Ambiguous, inconsistent or invalid tracker inputs fail closed', () {
    for (final bytes in [
      tracker([example], columns: headers.take(3).toList()),
      tracker([example], columns: [...headers, 'Төлсөн дүн']),
      tracker([example], currency: 'EUR'),
      tracker([example], held: 'A.docx'),
      tracker([example], date1904: true),
      for (final invalid in [
        ['A', '45658', '100', '=0'],
        ['A', '45658', '100', '101'],
        ['A', '45658', '100', '0', '', '', '45659'],
        ['A', '45658', '100', '1', '', '', '2099-01-01'],
        ['A', '2025-02-30', '100', '0'],
      ])
        tracker([invalid]),
    ]) {
      expect(() => readLoanTracker(bytes), throwsFormatException);
    }
  });
}
