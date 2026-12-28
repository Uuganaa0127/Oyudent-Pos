import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_docx.dart';
import 'package:oyudent_pos/services/loan_import.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/local_loan_ai.dart';

class _HeadingModel extends LocalLoanAi {
  _HeadingModel(this.choice);
  final int? choice;
  final seen = <({String due, String amount})>[];

  @override
  Future<int?> pickSchedule(List<({String due, String amount})> pairs) async {
    seen.addAll(pairs);
    return choice;
  }
}

String _p(String text) => '<w:p><w:r><w:t>$text</w:t></w:r></w:p>';
String _table(List<List<String>> rows) =>
    '<w:tbl>${rows.map((row) => '<w:tr>${row.map((c) => '<w:tc>${_p(c)}</w:tc>').join()}</w:tr>').join()}</w:tbl>';

Uint8List _doc(String body, {String path = 'word/document.xml'}) {
  final doc = Archive()
    ..addFile(
      ArchiveFile.string(
        path,
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$body</w:body></w:document>',
      ),
    );
  return Uint8List.fromList(ZipEncoder().encode(doc));
}

void main() {
  test('Held EUR evidence keeps literal receipts and raw dates without fixing the schedule', () {
    final document = _doc(
      [
        _p('2024-12-01 № E-004'),
        _p('Зээлдэгч: Жишээ'),
        _p('Нийт үнэ 400 евро'),
        _table([
          [
            'Төлбөр төлөх хугацаа',
            'Төлөх дүн /Евро/',
            'Төлсөн дүн',
            'Төлсөн он сар',
          ],
          ['2025 оны 12 сар 15', '100', '30.25', '11.12'],
          ['2025 оны 01 сар 15', '100', '85', '8/26/2026 10:45:59'],
          ['2026 оны 02 сар 15', '100', '20', '3/4/2026'],
          ['2026 оны 03 сар 15', '100', '', ''],
        ]),
      ].join(),
    );
    final item = LoanImportItem.reviewed(
      parseLoanDocx(document, 'held.docx'),
      '',
    );
    expect(item.loan, isNull);
    expect(item.draft, isNull);
    expect(item.problem, isNotNull);
    final review = item.review!;
    expect(review.field('currency'), 'EUR');
    expect(review.data['total'], 40000);
    expect(review.rows.map((r) => r['received']), [3025, 8500, 2000, null]);
    expect(review.rows.map((r) => r['paidDate']), [
      null,
      '2026-08-26',
      null,
      null,
    ]);
    expect(review.rows.map((r) => r['rawPaidDate']), [
      '11.12',
      '8/26/2026 10:45:59',
      '3/4/2026',
      '',
    ]);
    expect(review.rows[1]['rawDue'], '2025 оны 01 сар 15');
    expect(review.rows[1]['due'], '2025-01-15');
    expect(item.warnings.any((w) => w.contains('дарааллыг')), isTrue);
    expect(() => review.draft(''), throwsFormatException);
  });

  test('Undated evidence cannot confirm a payment on an MNT schedule', () {
    final document = _doc(
      [
        _p('2024-12-01 № M-001'),
        _p('Зээлдэгч: Жишээ'),
        _p('Нийт үнэ 100 MNT'),
        _table([
          ['Төлөх огноо', 'Төлөх дүн', 'Төлсөн дүн', 'Төлсөн он сар'],
          ['2025-01-20', '100', '50', '1.09'],
        ]),
      ].join(),
    );
    final entry = parseLoanDocx(document, 'mnt.docx');
    expect(entry.field('currency'), 'MNT');
    expect(entry.rows.single['received'], isNull);
    expect(entry.rows.single['paidDate'], isNull);
    expect(entry.draft('').rows.single.received, isNull);
    expect(entry.messages('warnings'), isNotEmpty);
  });

  test('Numbered Word agreements keep ordinal months, paid dates and tracker identity', () {
    final document = _doc(
      [
        _p('2025 оны 12-р сарын 26 өдөр     №17    Улаанбаатар хот'),
        _p(
          'Нэг талаас Туршилт ХХК /1111111/ нөгөө талаас Жишээ клиник /2222222/ төлөөлж А /Захиалагч гэнэ/ нар дараах',
        ),
        _table([
          ['№', 'Материалын нэр', 'Хэмжээ', 'Үнэ /төгрөг/'],
          ['1', 'Туршилт', '№1', '2,400,0000'],
          ['', 'Нийт', '', '2,400,0000'],
        ]),
        _p('3.1 Нийт тоног төхөөрөмжийн үнэ 2,400,000 төгрөг'),
        _table([
          [
            '№',
            'Төлбөр төлөх хугацаа',
            'Төлөх дүн /Төгрөг/',
            'Үлдэгдэл /Төгрөг/',
            'Төлсөн дүн',
            'Төлсөн он сар',
          ],
          [
            '1',
            '2026 оны 01 сар 10',
            '800,000',
            '1,600,000',
            '800,000',
            '2026.03.16',
          ],
          [
            '2',
            '2026 оны 02 сар 10',
            '800,000',
            '800,000',
            '800,000',
            '2026.03.16',
          ],
          ['3', '2026 оны 03 сар 10', '800,000', '-', '', ''],
          ['', 'Нийт', '', '2,400,000', '', ''],
        ]),
      ].join(),
    );
    final entry = parseLoanDocx(
      document,
      r'C:\demo\_Example №17         .docx',
    );
    expect(entry.messages('warnings'), isEmpty);
    final draft = entry.draft('');
    expect(draft.borrower, 'Жишээ клиник');
    expect(draft.agreementDate, DateTime.utc(2025, 12, 26));
    expect(draft.source, 'Example №17 .docx');
    final loan = Loan(draft.source, draft.rows);
    expect(loan.name, 'Example №17');
    expect(loan.total, 240000000);
    expect(loan.paid, 160000000);
    expect(loan.rows.first.paidDate, DateTime.utc(2026, 3, 16));
    expect(loan.rows[1].paidDate, loan.rows.first.paidDate);
    expect(loan.rows.last.received, isNull);
    expect(
      LoanDraft.fromJson(draft.withCompany('a').toJson()).source,
      draft.source,
    );
    expect(
      parseLoanDocx(document, 'Other №18.docx').draft('').source,
      'Жишээ клиник №17',
    );
    expect(parseLoanDate('2026 оны 02-р сарын 30 өдөр'), isNull);
  });

  test(
    'AI sees only approved schedule headings, receipts stay literal',
    () async {
      final model = _HeadingModel(0);
      final bytes = _doc(
        [
          _p('2025-01-01 № A-045'),
          _p('Зээлдэгч: Жишээ Эмнэлэг РД 2222222'),
          _p('Нийт үнэ: 200.50 MNT'),
          _table([
            [
              'Paid date',
              'Paid amount',
              'Төлбөрийн тов',
              'Сарын төлбөр',
              'Contact 90123456',
            ],
            ['2025-01-29', '50.13', '2025-02-01', '100.25', 'Demo'],
            ['', '', '2025-03-01', '100.25', 'Demo'],
          ]),
        ].join(),
      );
      expect(() => parseLoanDocx(bytes, 'sample.docx'), throwsFormatException);
      final entry = await parseLoanDocxWithAi(bytes, 'sample.docx', model);
      expect(model.seen, [(due: 'төлбөрийн тов', amount: 'сарын төлбөр')]);
      expect(entry.messages('warnings').single, contains('AI'));
      final schedule = entry.draft('').rows;
      expect(schedule.first.toRow(), [
        '2025-02-01',
        10025,
        5013,
        '',
        '2025-01-29',
      ]);
      expect(schedule.last.toRow(), ['2025-03-01', 10025, null, '']);
    },
  );

  test(
    'AI cannot reinterpret a standard table, bad dates or receipts as dues',
    () async {
      final model = _HeadingModel(0);
      final standard = _doc(
        _table([
          ['Төлөх хугацаа', 'Төлөх дүн'],
          ['2025-01-02', '1000'],
        ]),
      );
      final entry = await parseLoanDocxWithAi(standard, 'normal.docx', model);
      expect(entry.data, parseLoanDocx(standard, 'normal.docx').data);
      for (final table in [
        [
          ['Paid date', 'Paid amount'],
          ['2025-01-02', '1000'],
        ],
        [
          ['Due date', 'Amount due'],
          ['2025-02-30', '1000'],
        ],
        [
          ['Due date', 'Amount due'],
          ['2025-01-02', 'invalid'],
        ],
        [
          ['Due date', 'Paid amount'],
          ['2025-01-02', '1000'],
        ],
        [
          ['Due date', 'Amount due Demo'],
          ['2025-01-02', '1000'],
        ],
      ]) {
        await expectLater(
          parseLoanDocxWithAi(_doc(_table(table)), 'invalid.docx', model),
          throwsFormatException,
        );
      }
      expect(model.seen, isEmpty);
    },
  );

  test(
    'No draft is inferred from absent or out-of-range AI selections',
    () async {
      final bytes = _doc(
        _table([
          ['Due date', 'Amount due'],
          ['2025-01-02', '1000'],
        ]),
      );
      for (final choice in [null, -1, 1]) {
        final model = _HeadingModel(choice);
        await expectLater(
          parseLoanDocxWithAi(bytes, 'check.docx', model),
          throwsFormatException,
        );
        expect(model.seen, hasLength(1));
      }
    },
  );

  test('Selectable PDF text uses POS captions, price fields and separated payment columns', () {
    final report = parseLoanContent(
      lines: const [
        'ГЭРЭЭНИЙ НООРОГ      № 2025-004/09   ·   2025-01-15',
        'ШҮДНИЙ ЭМНЭЛГИЙН ТОНОГ ТӨХӨӨРӨМЖИЙГ',
        'ЗЭЭЛЭЭР ХУДАЛДАХ, ХУДАЛДАН АВАХ ГЭРЭЭ',
        'Нэг. Ерөнхий зүйл',
        'Ханган нийлүүлэгч     Нийлүүлэгч ХХК',
        'Захиалагч     Жишээ эмнэлэг ХХК      Утас     9012 3456',
        'Бараа, тоо хэмжээ, серийн дугаар',
        '1.  Соруулагч × 1 · SN-07',
        'Гурав. Үнэ, төлбөр тооцоо',
        '3.1 Нийт үнэ  ₮10,000    Урьдчилгаа  ₮2,000    Үлдэгдэл  ₮8,000',
        '4.1 Гэрээний огноо  2025-01-15      Сүүлийн төлөлт  2025-03-15',
        'Хавсралт  ·  Төлбөрийн хуваарь',
        'Гэрээг байгуулсан',
        'Ханган нийлүүлэгч  ____________',
        'Захиалагч  ____________',
      ],
      tables: const [
        [
          [
            '№',
            'Төлбөр төлөх хугацаа',
            'Төлөх дүн (₮)',
            'Төлсөн огноо',
            'Төлсөн дүн (₮)',
          ],
          ['1', '2025-02-15', '4 000', '2025-02-16', '3 000'],
          ['2', '2025-03-15', '4 000', '', ''],
          ['', 'Нийт', '8 000', '', ''],
        ],
      ],
      filename: 'agreement.pdf',
      digest: 'a' * 64,
    );
    expect(report.field('id'), 'a' * 64);
    expect(report.number, '2025-004/09');
    expect(report.borrower, 'Жишээ эмнэлэг ХХК');
    expect(report.field('phone'), '90123456');
    expect(report.field('seller'), 'Нийлүүлэгч ХХК');
    expect(report.field('description'), 'Соруулагч × 1 · SN-07');
    expect(report.messages('warnings'), isEmpty);
    final draft = report.draft('');
    expect(draft.downPayment, 200000);
    expect(draft.principal, 800000);
    expect(draft.rows.first.received, 300000);
    expect(draft.rows.last.received, isNull);
  });

  test('Word agreement uses the buyer clause, keeps contract values and no invented receipts', () {
    final bytes = _doc(
      [
        _p('2026 оны 1 сарын 12 өдөр    № 007-18/01'),
        _p('Нэг талаас Нийлүүлэгч ХХК /РД: 1111111/'),
        _p(
          'нөгөө талаас “Жишээ” ХХК-ийг (РД: 2222222, Утас: +976 9012-3456) /Захиалагч гэх/ нар дараах',
        ),
        _p('Нийт барааны үнэ 1,250.50 төгрөг. Урьдчилгаа 250 төгрөг.'),
        _table([
          ['№', 'Барааны нэр', 'Нийт үнэ'],
          ['1', 'Соруулагч', '1,250.50'],
          ['', 'Нийт', '1,250.50'],
        ]),
        _table([
          ['№', 'Төлбөр төлөх хугацаа', 'Төлөх дүн (₮)'],
          ['1', '2026.02.12', '500 ₮'],
          ['2', '2026/03/12', '500.50'],
          ['', 'Нийт', '1,000.50'],
        ]),
      ].join(),
    );
    final item = parseLoanDocx(bytes, r'C:\Users\demo\loan.docx');
    expect(item.id, parseLoanDocx(bytes, 'renamed.docx').id);
    expect(item.field('filename'), 'loan.docx');
    expect(item.field('seller'), 'Нийлүүлэгч ХХК');
    expect(item.field('companyRegister'), '2222222');
    expect(item.borrower, 'Жишээ ХХК');
    expect(item.number, '007-18/01');
    expect(item.field('phone'), '90123456');
    expect(item.messages('warnings'), isEmpty);
    final draft = item.draft('');
    expect(draft.description, 'Соруулагч');
    expect(draft.agreementDate, DateTime.utc(2026, 1, 12));
    expect(draft.principal, 100050);
    expect(draft.rows.last.amount, 50050);
    expect(draft.rows.first.received, isNull);
    expect(draft.rows.first.paidDate, isNull);
  });

  test('Word report keeps explicit partial, zero, undated and blank receipt cells distinct', () {
    final bytes = _doc(
      [
        _p('Гэрээний дугаар: A-005'),
        _p('Гэрээний огноо: 2025-01-01'),
        _p('Нийлүүлэгчийн РД: 1111111'),
        _p('Зээлдэгч: Жишээ эмнэлэг'),
        _p('Регистрийн дугаар: 2222222'),
        _p('Утас: 90123456'),
        _p('Нийт дүн: 10 000 MNT'),
        _table([
          ['Төлөх дүн', 'Төлөх огноо', 'Төлсөн огноо', 'Төлсөн дүн', 'Төлөв'],
          ['2,500', '2025-02-01', '2025-02-02', '1,100.25', ''],
          ['2,500', '2025-03-01', '', '', 'Төлөөгүй'],
          ['2,500', '2025-04-01', '', '', ''],
          ['2,500', '2025-05-01', '', '2500', ''],
        ]),
      ].join(),
    );
    final item = parseLoanDocx(bytes, 'payments.docx');
    expect(item.field('companyRegister'), '2222222');
    expect(item.field('phone'), '90123456');
    final schedule = item.draft('').rows;
    expect(schedule.map((r) => r.received), [110025, 0, null, 250000]);
    expect(schedule.map((r) => r.paidDate), [
      DateTime.utc(2025, 2, 2),
      null,
      null,
      null,
    ]);
  });

  test('unexpected receipt values remain unverified and seller contact is not linked', () {
    final item = parseLoanDocx(
      _doc(
        [
          _p('Захиалагч: Жишээ'),
          _p('Нийлүүлэгч: Жишээ ХХК РД: 1111111'),
          _p('Утас: 90123456'),
          _p('Нийт үнэ 100 EUR'),
          _table([
            ['Төлөх хугацаа', 'Төлөх дүн', 'Төлсөн дүн', 'Төлсөн огноо'],
            ['2026-10-01', '50', '999', '2026-10-01'],
            ['2026-11-01', '50', '', '2026-11-01'],
          ]),
        ].join(),
      ),
      'quote.docx',
    );
    expect(item.field('companyRegister'), isEmpty);
    expect(item.field('phone'), isEmpty);
    expect(item.field('currency'), 'EUR');
    expect(item.editable(''), isNull);
    expect(item.messages('warnings'), isNotEmpty);
    for (final row in item.rows) {
      expect(row['received'], isNull);
      expect(row['paidDate'], isNull);
    }
  });

  test(
    'Split Word runs preserve company identity and a separate date line',
    () {
      final item = parseLoanDocx(
        _doc(
          [
            _p('Гэрээ № 15'),
            _p('2025.02.01'),
            '<w:p><w:r><w:t>Зээлдэгч: Эрдэ</w:t></w:r><w:r><w:t>нэ ХХК РД 2222222</w:t></w:r></w:p>',
            _p('Нийт үнэ 12000'),
            _table([
              ['Төлөх хугацаа', 'Төлөх дүн'],
              ['2025-03-01', '12,000 ₮'],
            ]),
          ].join(),
        ),
        'split.docx',
      );
      expect(item.field('companyRegister'), '2222222');
      expect(item.borrower, 'Эрдэнэ ХХК');
      expect(item.draft('').total, 1200000);
    },
  );

  test(
    'malformed, non-Word, unrelated and multi-agreement documents are rejected',
    () {
      final table = _table([
        ['Төлөх хугацаа', 'Төлөх дүн'],
        ['2026-12-01', '50'],
      ]);
      for (final bytes in [
        Uint8List.fromList([0, 1, 2]),
        _doc(table, path: 'other.xml'),
        _doc('<w:p>'),
        _doc(_p('Санамж')),
        _doc(table + table),
      ]) {
        expect(
          () => parseLoanDocx(bytes, 'invalid.docx'),
          throwsFormatException,
        );
      }
    },
  );
}
