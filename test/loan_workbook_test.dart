import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_excel.dart';
import 'package:oyudent_pos/services/loan_workbook.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:xml/xml.dart';

void main() {
  final today = DateTime.utc(2025, 5, 10);
  final template = File('assets/loan_template.xlsx').readAsBytesSync();
  final draft = LoanDraft(
    id: 'word-test',
    borrower: '=Demo & <test>',
    contractNumber: '001',
    agreementDate: DateTime.utc(2025, 1, 1),
    total: 90104,
    downPayment: 10000,
    months: 4,
    firstDue: DateTime.utc(2025, 2, 10),
    customRows: [
      Installment(DateTime.utc(2025, 2, 10), 20001),
      Installment(DateTime.utc(2025, 3, 10), 20002, received: 0),
      Installment(
        DateTime.utc(2025, 4, 10),
        20100,
        received: 5050,
        paidDate: DateTime.utc(2025, 4, 9),
        note: '=1+1 & <text>',
      ),
      Installment(today, 20001, received: 0),
    ],
  );

  XmlElement cell(Archive zip, int sheet, String ref) {
    final part = zip.findFile('xl/worksheets/sheet$sheet.xml')!;
    return XmlDocument.parse(utf8.decode(part.content))
        .findAllElements('c', namespaceUri: '*')
        .singleWhere((e) => e.getAttribute('r') == ref);
  }

  test(
    'Word schedules use the tracker sheets with exact receipts and dates',
    () {
      final loan = Loan(draft.source, draft.rows, agreement: draft);
      final other = Loan('Second', [Installment(today, 700, received: 700)]);
      final bytes = makeLoanWorkbook(template, [loan, other], today);
      final tracker = readLoanTracker(bytes);
      expect(tracker.loans, hasLength(2));
      expect(tracker.loans.first.source, draft.source);
      expect(
        tracker.loans.first.rows.map((r) => r.toRow()),
        draft.rows.map((r) => r.toRow()),
      );
      expect(tracker.loans.last.rows.single.paidDate, isNull);
      expect(tracker.review.first, [
        draft.source,
        '001',
        'Орсон',
        'MNT',
        4,
        801.04,
        null,
      ]);
      expect(tracker.excluded, isEmpty);
      final zip = ZipDecoder().decodeBytes(bytes);
      String? value(int sheet, String ref) =>
          cell(zip, sheet, ref).getElement('v', namespaceUri: '*')?.innerText;
      expect(value(2, 'I7'), 'Төлсөн огноо');
      expect(value(2, 'E8'), isNull);
      expect(num.parse(value(2, 'E9')!), 0);
      expect(value(2, 'G8'), 'Тулгах');
      expect(value(2, 'G9'), 'Хугацаа хэтэрсэн');
      expect(value(2, 'G11'), 'Төлөөгүй');
      expect(value(2, 'G12'), 'Төлсөн');
      expect(value(1, 'G8'), isEmpty);
      expect(value(1, 'H8'), '1');
      expect(num.parse(value(1, 'J8')!), 801.04);
      for (final ref in ['B8', 'H10']) {
        final c = cell(zip, 2, ref);
        expect(c.getAttribute('t'), 'str');
        expect(c.getElement('f', namespaceUri: '*'), isNull);
      }
    },
  );

  test('No receipt date column is added to a schedule with no dates', () {
    final bytes = makeLoanWorkbook(template, [
      Loan('001', [Installment(today, 99999999999999)]),
    ], today);
    expect(readLoanTracker(bytes).loans.single.total, 99999999999999);
    final zip = ZipDecoder().decodeBytes(bytes);
    expect(
      utf8.decode(zip.findFile('xl/worksheets/sheet2.xml')!.content),
      isNot(contains('Төлсөн огноо')),
    );
  });

  const held = <List<Object?>>[
    ['Foreign.docx', 1, '2025.02.30', 'EUR', 125.35, 'Тусдаа', 0, null, '=1+1'],
    [
      'Foreign.docx',
      2,
      '2025.03.',
      'EUR',
      250,
      'Тусдаа',
      30.25,
      '03/??',
      'Баримт & <1>',
    ],
    ['Foreign.docx', 3, null, 'EUR', 100, 'Тусдаа', null, null, null],
  ];
  const review = <List<Object?>>[
    ['Foreign.docx', '002', 'Тусдаа', 'EUR', 3, 475.35, 'Огноог тулгах'],
  ];

  test('Held-only workbook keeps original dates and payments outside MNT', () {
    final bytes = makeLoanWorkbook(
      template,
      [],
      today,
      excluded: held,
      heldReview: review,
    );
    final tracker = readLoanTracker(bytes);
    expect(tracker.loans, isEmpty);
    expect(tracker.rowCount, 0);
    expect(tracker.heldCount, 1);
    expect(tracker.review, review);
    expect(tracker.excluded, held);
    final zip = ZipDecoder().decodeBytes(bytes);
    String? value(int sheet, String ref) =>
        cell(zip, sheet, ref).getElement('v', namespaceUri: '*')?.innerText;
    expect(value(1, 'B5'), contains('Тусдаа'));
    for (final ref in ['E6', 'G6', 'I6']) {
      expect(num.parse(value(1, ref)!), 0);
      expect(cell(zip, 1, ref).getElement('f', namespaceUri: '*'), isNull);
    }
    final ledger = utf8.decode(
      zip.findFile('xl/worksheets/sheet2.xml')!.content,
    );
    expect(ledger, isNot(contains('dataValidation')));
    expect(ledger, isNot(contains('Foreign.docx')));
    expect(value(4, 'H7'), 'Төлсөн дүн');
    expect(value(4, 'I7'), 'Төлсөн огноо');
    expect(value(4, 'J7'), 'Тэмдэглэл');
    for (final ref in ['D8', 'D9', 'I9', 'J8']) {
      expect(cell(zip, 4, ref).getAttribute('t'), 'str');
      expect(cell(zip, 4, ref).getElement('f', namespaceUri: '*'), isNull);
    }
    expect(value(4, 'H8'), '0');
    expect(value(4, 'H10'), isNull);
  });

  test('Mixed schedules total only MNT and retain six-column held rows', () {
    final active = Loan('MNT', [Installment(today, 505)]);
    final legacy = [for (final row in held) row.sublist(0, 6)];
    final bytes = makeLoanWorkbook(
      template,
      [active],
      today,
      excluded: legacy,
      heldReview: review,
    );
    final tracker = readLoanTracker(bytes);
    expect(tracker.loans.single.total, 505);
    expect(tracker.excluded, legacy);
    expect(tracker.review.last, review.single);
    final zip = ZipDecoder().decodeBytes(bytes);
    for (final ref in ['E6', 'G6', 'J8']) {
      final amount = cell(zip, 1, ref).getElement('v', namespaceUri: '*')!;
      expect(num.parse(amount.innerText), 5.05);
    }
    expect(
      utf8.decode(zip.findFile('xl/worksheets/sheet4.xml')!.content),
      isNot(contains('Төлсөн дүн')),
    );
    expect(
      () => makeLoanWorkbook(
        template,
        [Loan('Foreign.docx', active.rows)],
        today,
        excluded: held,
      ),
      throwsFormatException,
    );
  });

  test('Empty, duplicate, overpaid and mismatched schedules are rejected', () {
    final approved = Loan(draft.source, draft.rows, agreement: draft);
    for (final loans in <List<Loan>>[
      [],
      [approved, approved],
      [
        Loan('Invalid', [Installment(today, 200, received: 201)]),
      ],
      [
        Loan(draft.source, [Installment(today, 80104)], agreement: draft),
      ],
    ]) {
      expect(
        () => makeLoanWorkbook(template, loans, today),
        throwsFormatException,
      );
    }
  });
}
