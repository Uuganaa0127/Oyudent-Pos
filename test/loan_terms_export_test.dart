import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_docx.dart';
import 'package:oyudent_pos/services/loan_standard_clauses.dart';
import 'package:oyudent_pos/services/loan_terms.dart';
import 'package:oyudent_pos/services/loan_word_export.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:xml/xml.dart';

final _first = DateTime.utc(2027, 1, 31);

LoanDraft _agreement(
  int principal,
  int months, {
  List<Installment>? rows,
  bool regular = false,
  int down = 0,
}) => LoanDraft(
  id: 'test-terms',
  borrower: 'Жишээ эмнэлэг',
  seller: 'Жишээ нийлүүлэгч',
  contractNumber: 'T-05',
  description: 'Тоног төхөөрөмж',
  agreementDate: DateTime.utc(2027, 1, 1),
  firstDue: _first,
  months: months,
  total: principal + down,
  downPayment: down,
  customRows: rows,
  regularPlan: regular,
);

String _checkExport(LoanDraft agreement, {bool draft = false}) {
  final bytes = exportLoanWord(
    agreement,
    lenderDirector: 'Захирал',
    isDraft: draft,
  );
  final file = ZipDecoder().decodeBytes(bytes, verify: true);
  final xml = XmlDocument.parse(
    utf8.decode(file.findFile('word/document.xml')!.content),
  );
  final text = xml.rootElement.innerText;
  expect(text, contains('Зээлийн нөхцөл'));
  final paragraphs = xml.descendantElements
      .where((e) => e.name.local == 'p')
      .map((e) => e.innerText.trim())
      .toList();
  expect(standardLoanClauses, hasLength(27));
  final included = paragraphs.where(standardLoanClauses.contains);
  expect(included, orderedEquals(standardLoanClauses));
  expect(text, contains('сарын 2 /Хоёр/ хувийн хүү тооцно.'));
  expect(text, contains('хоног тутам 0,5 %-ийн алданги тооцно.'));
  expect(text, contains('3.4 Хоёр сар дараалан'));
  expect(text, contains('Тав. Нэмэлт үйлчилгээ'));
  expect(text, contains('Тав. Маргааныг шийдвэрлэх'));
  expect(text, contains('7.4 Гэрээг хоёр хувь'));
  expect(paragraphs.where((s) => s.startsWith('5.1 ')), hasLength(2));
  for (final amount in [
    agreement.total,
    agreement.downPayment,
    agreement.principal,
  ]) {
    expect(text, contains(loanAmountText(amount)));
  }
  for (final row in agreement.rows) {
    expect(text, contains(loanDate(row.due)));
    expect(text, contains(loanAmountText(row.amount)));
  }

  final review = parseLoanDocx(bytes, 'agreement.docx');
  expect(review.messages('warnings'), isEmpty);
  final parsed = review.draft('');
  expect(parsed.total, agreement.total);
  expect(parsed.downPayment, agreement.downPayment);
  expect(parsed.agreementDate, agreement.agreementDate);
  expect(
    parsed.rows.map((r) => (r.due, r.amount)),
    agreement.rows.map((r) => (r.due, r.amount)),
  );
  expect(
    parsed.rows.every((r) => r.received == null && r.paidDate == null),
    isTrue,
  );
  return text;
}

void main() {
  test('A partial legacy file cannot override the bundled agreement', () {
    expect(localLoanClauses(standardLoanClauses), standardLoanClauses);
    for (final key in ['3.2 ', '3.3 ', '5.1 ', '7.4 ']) {
      final lines = [...standardLoanClauses];
      lines.removeAt(lines.indexWhere((line) => line.startsWith(key)));
      expect(localLoanClauses(lines), isEmpty);
    }
    expect(localLoanClauses(['3.1 Old price', '4.1 Old date']), isEmpty);
  });

  test('Imported monthly schedule keeps the final payment in the terms', () {
    final original = _agreement(
      125000000,
      12,
      down: 25000000,
      regular: true,
      rows: LoanDraft.regularSchedule(
        principal: 125000000,
        months: 12,
        monthly: 10000000,
        firstDue: _first,
      ),
    );
    final imported = parseLoanDocx(
      exportLoanWord(original, lenderDirector: 'Захирал'),
      'import.docx',
    ).draft('');
    expect(imported.regularPlan, isFalse);
    expect(
      _checkExport(imported),
      contains(
        'Эхний 11 сард тус бүр 100,000 төгрөг, сүүлийн сард 150,000 төгрөг төлнө.',
      ),
    );
  });

  test(
    'Single payment draft includes terms without a separate clause file',
    () {
      final text = _checkExport(_agreement(17109, 1), draft: true);
      expect(text, contains('171.09'));
    },
  );

  test('Irregular payment dates and amounts survive without private notes', () {
    final agreement = _agreement(
      100000,
      3,
      down: 12345,
      rows: [
        Installment(_first, 23103, note: 'private-note', received: 876),
        Installment(DateTime.utc(2027, 3, 9), 45694),
        Installment(DateTime.utc(2027, 5, 21), 31203),
      ],
    );
    final text = _checkExport(agreement);
    expect(text, isNot(contains('private-note')));
    expect(text, isNot(contains('8.76')));
  });

  test('Equal payment terms preserve the rounded schedule at month end', () {
    final text = _checkExport(_agreement(100000100, 3));
    expect(text, contains('333,334'));
    expect(text, contains('333,333'));
    expect(text, contains('2027-02-28'));
    expect(text, contains('2027-03-31'));
  });
}
