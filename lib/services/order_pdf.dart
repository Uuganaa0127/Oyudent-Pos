import 'package:flutter/services.dart';

import 'invoice_payment.dart';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const settlementSheetTitle = 'Тооцооны хуудас';

/// Keep the original slash-delimited number on paper and in the order.
String invoiceFileNumber(Object number) =>
    number.toString().trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-');

/// Combine a list row and its detail for output only. Keep nonempty buyer and
/// VAT fields from the summary when a legacy detail omits them.
Map<String, dynamic> receiptOrder(
  Map<String, dynamic>? summary,
  Map<String, dynamic> detail,
) => {
  ...?summary,
  for (final entry in detail.entries)
    if (entry.value != null &&
        (entry.value is! String || (entry.value as String).trim().isNotEmpty))
      entry.key: entry.value,
  if (detail['is_vat'] == null && detail['isVat'] != null)
    'is_vat': detail['isVat'],
};

/// An explicit VAT choice takes precedence over inferred values on old orders.
bool receiptIncludesVat(Map<String, dynamic> order) {
  final flag = '${order['is_vat'] ?? order['isVat']}'.trim().toLowerCase();
  if (flag == 'true' || flag == '1') return true;
  if (flag == 'false' || flag == '0') return false;
  return (num.tryParse('${order['tax']}') ?? 0) > 0;
}

String _firstText(List<dynamic> values) => values
    .where((v) => v is String || v is num)
    .map((v) => v.toString().trim())
    .firstWhere((s) => s.isNotEmpty, orElse: () => '');

String receiptBuyerName(Map order) => _firstText([
  order['company_name'],
  order['companyName'],
  if (order['company'] is Map) order['company']['name'],
  '—',
]);

String receiptBuyerRegister(Map order) => _firstText([
  order['company_register_number'],
  order['companyRegisterNumber'],
  if (order['company'] is Map) ...[
    order['company']['register_number'],
    order['company']['registerNumber'],
  ],
]);

String receiptPhone(Map? company) => _firstText([
  company?['company_contact_phone_number'],
  company?['company_phone_number'],
  company?['contact_phone_number'],
  company?['contactPhoneNumber'],
  company?['phone_number'],
  company?['phoneNumber'],
  company?['phone'],
]);

Future<Uint8List> buildOrderPdf(
  Map<String, dynamic> order, {
  required PdfPageFormat format,
  required bool includeVat,
  String? buyerPhone,
}) async {
  final font = pw.Font.ttf(await rootBundle.load('assets/fonts/Inter.ttf'));
  final pdf = pw.Document(
    theme: pw.ThemeData.withFont(base: font, bold: font),
  );
  final items = (order['items'] as List).whereType<Map>();
  String value(Object? input) => input?.toString() ?? '';
  String amount(Object? input) =>
      num.tryParse(value(input))?.toStringAsFixed(2) ?? '—';
  num? unitPrice(Map item) => num.tryParse(
    value(
      item['unit_price'] ?? item['gross_unit_price'] ?? item['net_unit_price'],
    ),
  );
  num? lineTotal(Map item) {
    final recorded = num.tryParse(value(item['price']));
    if (recorded != null) return recorded;
    final quantity = num.tryParse(value(item['quantity']));
    final price = unitPrice(item);
    return quantity != null && price != null ? quantity * price : null;
  }

  final account = includeVat ? value(order['vat_bank_account_number']) : '';
  final register = receiptBuyerRegister(order);
  final phone = _firstText([
    buyerPhone,
    receiptPhone(order),
    if (order['company'] is Map) receiptPhone(order['company']),
  ]);
  pdf.addPage(
    pw.MultiPage(
      pageFormat: format,
      margin: const pw.EdgeInsets.all(32),
      build: (_) => [
        pw.Text(
          includeVat ? 'Борлуулалтын нэхэмжлэл' : settlementSheetTitle,
          style: const pw.TextStyle(fontSize: 19),
        ),
        pw.SizedBox(height: 10),
        pw.Text(
          'Дугаар ${value(order['invoice_number'] ?? order['invoiceNumber'] ?? order['id'])}',
        ),
        pw.Text(
          'Огноо ${value(order['invoice_date'] ?? order['invoiceDate'])}',
        ),
        if (includeVat) pw.Text('Салбар ${value(order['branch_name'])}'),
        pw.Text('Харилцагч ${receiptBuyerName(order)}'),
        if (!includeVat && register.isNotEmpty)
          pw.Text('Регистрийн №: $register'),
        if (!includeVat && phone.isNotEmpty) pw.Text('Утас: $phone'),
        pw.Text('Төлбөрийн төлөв: ${InvoicePayment.read(order).state.label}'),
        if (account.isNotEmpty) pw.Text('Төлбөр хүлээн авах данс $account'),
        pw.SizedBox(height: 14),
        pw.TableHelper.fromTextArray(
          headers: ['Бараа', 'Тоо', 'Нэгж үнэ (₮)', 'Нийт (₮)'],
          data: [
            for (final item in items)
              [
                [
                  item['product_name'] ?? item['name'],
                  item['variant_code'] ?? item['sku'],
                  if (includeVat) item['warehouse_name'],
                  if (!includeVat) ...[
                    item['variant_name'],
                    item['lot_number'] ?? item['lot_no'],
                    item['expiration_date'],
                  ],
                ].map(value).where((text) => text.isNotEmpty).join(' / '),
                value(item['quantity']),
                amount(unitPrice(item)),
                amount(lineTotal(item)),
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
              if (order['subtotal'] != null)
                pw.Text('Дүн: ${amount(order['subtotal'])} ₮'),
              if (!includeVat &&
                  (num.tryParse(value(order['discount'])) ?? 0) > 0)
                pw.Text('Хөнгөлөлт: ${amount(order['discount'])} ₮'),
              if (includeVat) pw.Text('НӨАТ: ${amount(order['tax'])} ₮'),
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
