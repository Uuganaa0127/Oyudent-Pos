import 'package:flutter/services.dart';

import 'invoice_payment.dart';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

Future<Uint8List> buildOrderPdf(
  Map<String, dynamic> order, {
  required PdfPageFormat format,
  required bool includeVat,
}) async {
  final font = pw.Font.ttf(await rootBundle.load('assets/fonts/Inter.ttf'));
  final pdf = pw.Document(
    theme: pw.ThemeData.withFont(base: font, bold: font),
  );
  final items = (order['items'] as List).whereType<Map>();
  String value(Object? input) => input?.toString() ?? '';
  String amount(Object? input) =>
      num.tryParse(value(input))?.toStringAsFixed(2) ?? '—';
  final account = value(
    order[includeVat
        ? 'vat_bank_account_number'
        : 'no_vat_bank_account_number'],
  );
  pdf.addPage(
    pw.MultiPage(
      pageFormat: format,
      margin: const pw.EdgeInsets.all(32),
      build: (_) => [
        pw.Text(
          'Борлуулалтын нэхэмжлэл',
          style: const pw.TextStyle(fontSize: 19),
        ),
        pw.SizedBox(height: 10),
        pw.Text('Дугаар ${value(order['invoice_number'])}'),
        pw.Text('Огноо ${value(order['invoice_date'])}'),
        pw.Text('Салбар ${value(order['branch_name'])}'),
        pw.Text('Харилцагч ${value(order['company_name'])}'),
        pw.Text('Төлбөрийн төлөв: ${InvoicePayment.read(order).state.label}'),
        if (account.isNotEmpty) pw.Text('Төлбөр хүлээн авах данс $account'),
        pw.SizedBox(height: 14),
        pw.TableHelper.fromTextArray(
          headers: ['Бараа', 'Тоо', 'Нэгж үнэ (₮)', 'Нийт (₮)'],
          data: [
            for (final item in items)
              [
                [
                  item['product_name'],
                  item['variant_code'],
                  item['warehouse_name'],
                ].map(value).where((text) => text.isNotEmpty).join(' / '),
                value(item['quantity']),
                amount(item['unit_price']),
                amount(item['price']),
              ],
          ],
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          headerStyle: const pw.TextStyle(fontSize: 10),
          cellStyle: const pw.TextStyle(fontSize: 9),
          columnWidths: const {
            0: pw.FlexColumnWidth(4),
            1: pw.FlexColumnWidth(),
            2: pw.FlexColumnWidth(1.6),
            3: pw.FlexColumnWidth(1.6),
          },
        ),
        pw.SizedBox(height: 14),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text('Дүн: ${amount(order['subtotal'])} ₮'),
              pw.Text('НӨАТ: ${amount(order['tax'])} ₮'),
              pw.Text(
                'Нийт төлөх: ${amount(order['total_gross'] ?? order['total_amount'] ?? order['total'])} ₮',
                style: const pw.TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  return pdf.save();
}
