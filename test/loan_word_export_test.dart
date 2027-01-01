import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_docx.dart';
import 'package:oyudent_pos/services/loan_word_export.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:xml/xml.dart';

const director = 'Ө. Үүрийн-Цолмон';
LoanDraft _draft({bool longTerm = false}) => LoanDraft(
  id: 'local-not-public',
  trackerSource: 'secret-folder.docx',
  contractNumber: 'Ө-21/Б',
  seller: 'Жишээ & Co ХХК',
  borrower: 'Үлгэр ХХК',
  phone: '99110022',
  agreementDate: DateTime.utc(2027, 1, 14),
  total: 155000099,
  downPayment: 5000000,
  products: longTerm
      ? []
      : const [
          LoanProduct(name: 'Хошуу & суурь', variant: 'А1', serial: 'TEST-<1>'),
          LoanProduct(name: 'Багаж', quantity: 5, reference: 'B-101'),
        ],
  description: 'Тайлбар А\nБ <w:instrText> & </w:t>\x01',
  firstDue: DateTime.utc(2027, 1, 31),
  months: longTerm ? 60 : 2,
  customRows: longTerm
      ? null
      : [
          Installment(
            DateTime.utc(2027, 1, 31),
            20000052,
            note: 'private-note',
            received: 450123,
            paidDate: DateTime.utc(2026, 1, 1),
          ),
          Installment(DateTime.utc(2027, 3, 4), 130000047),
        ],
);

XmlDocument _read(List<int> bytes) {
  final files = ZipDecoder().decodeBytes(bytes, verify: true);
  expect(
    files.map((f) => f.name),
    unorderedEquals([
      '[Content_Types].xml',
      '_rels/.rels',
      'word/document.xml',
    ]),
  );
  final parts = {
    for (final f in files) f.name: XmlDocument.parse(utf8.decode(f.content)),
  };
  expect(
    parts['_rels/.rels']!.rootElement.childElements.single.getAttribute(
      'Target',
    ),
    'word/document.xml',
  );
  return parts['word/document.xml']!;
}

Iterable<XmlElement> _tag(XmlNode parent, String local) =>
    parent.descendantElements.where((e) => e.name.local == local);

List<List<String>> _rows(XmlElement table) => [
  for (final row in _tag(table, 'tr'))
    [for (final cell in _tag(row, 'tc')) cell.innerText],
];

void main() {
  test('Changing a local number and signing date survives Word re-import and restart', () {
    final original = LoanDraft(
      id: 'local-5',
      borrower: 'Туршилт',
      seller: 'Oyudent',
      contractNumber: 'X-01',
      lenderDirector: director,
      total: 1800000,
      months: 3,
      agreementDate: DateTime.utc(2026, 12, 20),
      firstDue: DateTime.utc(2027, 1, 25),
    );
    final existing = Loan('Другоо', original.rows)
      ..serverId = 'server'
      ..serverNumber = 'X-02';
    final book = LoanBook([existing])
        .saveDraft(original)
        .confirmDraft(original.id);
    final local = book.loans.last;
    final signed = DateTime.utc(2027, 1, 4);
    local.rows.first.received = 250;
    expect(
      () => book.saveDraft(original.withCompany('other')),
      throwsFormatException,
    );
    expect(
      () => book.editHeader(local, '№ x-02', signed),
      throwsFormatException,
    );
    expect(
      () => book.editHeader(local, 'X-03', DateTime.utc(2027, 2)),
      throwsFormatException,
    );
    expect(
      () => book.editHeader(existing, 'X-03', signed),
      throwsFormatException,
    );
    final changed = book.editHeader(local, '№ X-03', signed);
    final recovered = LoanBook.restore(jsonEncode(changed));
    expect(recovered.loans.last.rows.first.received, 250);
    expect(book.loans.last.name, 'Туршилт №X-01');
    final revised = recovered.loans.last.agreement!;
    expect(revised.source, 'Туршилт №X-03');
    final bytes = exportLoanWord(
      revised,
      lenderDirector: revised.lenderDirector,
    );
    final parsed = parseLoanDocx(bytes, 'test.docx').draft('');
    expect(parsed.agreementDate, signed);
    expect(parsed.contractNumber, 'X-03');
    expect(parsed.rows.map((r) => r.due), original.rows.map((r) => r.due));
    expect(
      parsed.rows.map((r) => r.amount),
      original.rows.map((r) => r.amount),
    );
  });

  test('Word-only fields survive local save and linking, stay outside the sync payload', () {
    final local = LoanDraft.fromJson({
      ..._draft().toJson(),
      'lenderDirector': director,
      'lenderBank': 'Банк & ББСБ',
      'lenderAccount': 'MN-TEST-123',
      'borrowerRegister': 'РД-456',
      'borrowerAddress': 'Хаяг 1',
      'wordTitle': 'Жишээ гарчиг',
    });
    final stored = LoanDraft.fromJson(
      jsonDecode(jsonEncode(local.withCompany('buyer'))),
    );
    final text = _read(
      exportLoanWord(stored, lenderDirector: stored.lenderDirector),
    ).rootElement.innerText;
    final wire = jsonEncode(stored.toJson(includeWordDetails: false));
    for (final value in [
      director,
      'Банк & ББСБ',
      'MN-TEST-123',
      'РД-456',
      'Хаяг 1',
      'Жишээ гарчиг',
    ]) {
      expect(text, contains(value));
      expect(wire, isNot(contains(value)));
    }
  });
  test('Word agreement is editable, contains both parties and only the current director', () {
    final bytes = exportLoanWord(_draft(), lenderDirector: ' $director ');
    final doc = _read(bytes);
    final text = doc.rootElement.innerText;
    expect(_tag(doc, 'pgSz').single.getAttribute('w:w'), '11906');
    expect(_tag(doc, 'tblHeader'), hasLength(2));
    expect(_tag(doc, 'instrText'), isEmpty);
    expect(text, contains('Б <w:instrText> & </w:t>'));
    expect(text, contains('Жишээ & Co ХХК'));
    expect(text, contains('Үлгэр ХХК'));
    expect(text, contains('№Ө-21/Б'));
    expect(text, contains('Төлбөр төлөх данс'));
    expect(text, contains('TEST-<1>'));
    expect(text, contains('Хошуу & суурь'));
    expect(text, contains('5 ш'));
    expect(text, contains('B-101'));
    final tables = _tag(doc, 'tbl').toList();
    expect(_rows(tables.first).single.first, contains(director));
    expect(_rows(tables.last).single.first, contains(director));
    expect(_rows(tables.first).single.last, isNot(contains(director)));
    final products = _rows(tables[1]);
    expect(products[1].last, isEmpty);
    expect(products[2].last, isEmpty);
    expect(products.last.last, '1,550,000.99');
    final schedule = _rows(tables[2]);
    expect(schedule[1], [
      '1',
      '2027-01-31',
      '200,000.52',
      '1,300,000.47',
      '',
      '',
    ]);
    expect(schedule[2], ['2', '2027-03-04', '1,300,000.47', '0', '', '']);
    expect(schedule.last, ['', 'Нийт', '1,500,000.99', '', '', '']);
    for (final s in [
      'НООРОГ',
      'local-not-public',
      'secret-folder',
      'private-note',
      '4,501.23',
      '2026-01-01',
      'loan-clauses.txt',
    ]) {
      expect(text, isNot(contains(s)));
    }
  });
  test('Word import reads new schedules with exact cents, dates and no invented receipts', () {
    for (final original in [_draft(), _draft(longTerm: true)]) {
      final bytes = exportLoanWord(original, lenderDirector: director);
      final review = parseLoanDocx(bytes, 'test.docx');
      expect(review.messages('warnings'), isEmpty);
      expect(review.field('currency'), 'MNT');
      final parsed = review.draft('');
      expect(parsed.contractNumber, original.contractNumber);
      expect(parsed.agreementDate, original.agreementDate);
      expect(parsed.borrower, original.borrower);
      expect(parsed.seller, original.seller);
      expect(parsed.phone, original.phone);
      expect(parsed.total, original.total);
      expect(parsed.downPayment, original.downPayment);
      expect(parsed.rows.map((r) => r.due), original.rows.map((r) => r.due));
      expect(
        parsed.rows.map((r) => r.amount),
        original.rows.map((r) => r.amount),
      );
      expect(
        parsed.rows.every((r) => r.received == null && r.paidDate == null),
        isTrue,
      );
    }
  });
  test(
    'Word lists the regular payments and final balance and reimports all rows',
    () {
      final first = DateTime.utc(2027, 1, 31);
      final plan = LoanDraft(
        id: 'local-123',
        contractNumber: '123',
        borrower: 'Test',
        seller: 'Centech',
        agreementDate: DateTime.utc(2027, 1, 1),
        firstDue: first,
        total: 135000000,
        downPayment: 10000000,
        months: 12,
        regularPlan: true,
        customRows: LoanDraft.regularSchedule(
          principal: 125000000,
          months: 12,
          monthly: 10000000,
          firstDue: first,
        ),
      );
      final bytes = exportLoanWord(plan, lenderDirector: director);
      expect(
        _read(bytes).rootElement.innerText,
        contains(
          'Эхний 11 сард тус бүр 100,000 төгрөг, сүүлийн сард 150,000 төгрөг төлнө.',
        ),
      );
      final parsed = parseLoanDocx(bytes, 'test.docx').draft('');
      expect(
        parsed.rows.map((r) => r.toRow()),
        plan.rows.map((r) => r.toRow()),
      );
    },
  );

  test('Explicitly reviewed reusable clauses stay separate from draft-specific terms', () {
    final bytes = exportLoanWord(
      _draft(),
      lenderDirector: director,
      isDraft: true,
      clauses: const [
        'Хоёр. Бүлэг',
        '2.1 Нөхцөл',
        '3.1 Хуучин үнэ',
        '3.2 Заалт',
        '4.1 Хуучин хугацаа',
        '4.2 Заалт',
        'Тав. Жишээ',
      ],
    );
    final text = _read(bytes).rootElement.innerText;
    expect(text, contains('ГЭРЭЭНИЙ НООРОГ'));
    expect(text, isNot(contains('Хуучин')));
    expect(text, isNot(contains('сарын 2 /Хоёр/ хувийн хүү')));
    final sequence = [
      'Хоёр. Бүлэг',
      '2.1 Нөхцөл',
      '3.1 Нийт үнэ',
      '3.2 Заалт',
      '4.1 Эхний төлөлт',
      '4.2 Заалт',
      'Тав. Жишээ',
    ].map(text.indexOf).toList();
    expect(sequence.every((v) => v >= 0), isTrue);
    expect(sequence, orderedEquals([...sequence]..sort()));
  });
  test(
    'Blank director name is never silently populated from another document',
    () {
      expect(
        () => exportLoanWord(_draft(), lenderDirector: '   '),
        throwsFormatException,
      );
    },
  );
}
