import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';

Future<Uint8List> sample({
  bool plain = false,
  bool continuation = false,
}) async {
  final font = pw.Font.ttf(
    ByteData.sublistView(File('assets/fonts/Inter.ttf').readAsBytesSync()),
  );
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: font, bold: font),
  );
  pw.Widget table(List<List<String>> rows) => pw.TableHelper.fromTextArray(
    headers: ['№', 'Төлөх огноо', 'Төлөх дүн', 'Төлсөн огноо', 'Төлсөн дүн'],
    cellStyle: pw.TextStyle(font: font, fontSize: 10),
    headerStyle: pw.TextStyle(font: font, fontSize: 10),
    columnWidths: {
      0: const pw.FixedColumnWidth(25),
      for (int i = 1; i < 5; i++) i: const pw.FixedColumnWidth(100),
    },
    cellPadding: const pw.EdgeInsets.all(6),
    data: rows,
  );
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (final label in [
            'Гэрээний дугаар: PDF-17',
            'Гэрээний огноо: 2025-01-01',
            'Зээлдэгч: Жишээ эмнэлэг',
            'Регистрийн дугаар: 0123456',
            'Нийт дүн: 10,000 MNT',
            'Урьдчилгаа: 1,000 MNT',
          ])
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: pw.Text(label),
            ),
          if (!plain)
            table([
              ['1', '2025-02-01', '3,000', '2025-02-03', '1,500'],
              ['2', '2025-03-01', '3,000', '', '0'],
              if (!continuation) ['3', '2025-04-01', '3,000', '', ''],
            ]),
        ],
      ),
    ),
  );
  if (continuation)
    doc.addPage(
      pw.Page(
        build: (_) => table([
          ['3', '2025-04-01', '3,000', '', ''],
        ]),
      ),
    );
  return doc.save();
}

void main() {
  for (final continued in [false, true]) {
    test(
      'reads selectable Mongolian PDF with paid columns and continuation=$continued',
      () async {
        final agreement = await parseLoanPdf(
          await sample(continuation: continued),
          'example.pdf',
        );
        expect(agreement.borrower, 'Жишээ эмнэлэг');
        expect(agreement.field('companyRegister'), '0123456');
        expect(agreement.number, 'PDF-17');
        expect(agreement.issue, isNull);
        final d = agreement.draft('');
        expect(d.principal, 900000);
        expect(d.rows.map((r) => r.received), [150000, 0, null]);
        expect(d.rows.first.paidDate, DateTime.utc(2025, 2, 3));
      },
    );
  }
  test('rejects unrelated text and image-only PDFs', () async {
    await expectLater(
      parseLoanPdf(await sample(plain: true), 'plain.pdf'),
      throwsFormatException,
    );
    final doc = pw.Document()
      ..addPage(
        pw.Page(
          build: (_) =>
              pw.Container(width: 80, height: 20, color: PdfColors.blue),
        ),
      );
    await expectLater(
      parseLoanPdf(await doc.save(), 'scan.pdf'),
      throwsFormatException,
    );
  });
}
