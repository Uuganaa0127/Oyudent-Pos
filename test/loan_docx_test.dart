import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_docx.dart';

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
