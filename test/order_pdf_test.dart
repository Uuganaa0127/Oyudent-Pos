import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/order_pdf.dart';
import 'package:pdf/pdf.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' as reader;

void main() {
  test('PDF and spreadsheet names use safe invoice separators', () {
    expect(invoiceFileNumber('2026-001/001/01'), '2026-001-001-01');
    expect(invoiceFileNumber(r'2026-001\001\01'), '2026-001-001-01');
  });

  test(
    'saved receipt format follows explicit flags, with a legacy tax fallback',
    () {
      expect(receiptIncludesVat({'is_vat': false, 'tax': 10}), isFalse);
      expect(receiptIncludesVat({'isVat': '0'}), isFalse);
      expect(receiptIncludesVat({'is_vat': 1}), isTrue);
      expect(receiptIncludesVat({'isVat': 'TRUE', 'tax': 0}), isTrue);
      expect(receiptIncludesVat({'tax': '12.00'}), isTrue);
      expect(receiptIncludesVat({'tax': 0}), isFalse);
      expect(receiptIncludesVat({}), isFalse);
      final summary = {'is_vat': true, 'company_name': 'Buyer', 'tax': 7};
      final merged = receiptOrder(summary, {
        'company_name': null,
        'isVat': false,
      });
      expect(receiptIncludesVat(merged), isFalse);
      expect(receiptBuyerName(merged), 'Buyer');
      expect(summary['is_vat'], isTrue);
    },
  );

  testWidgets(
    'non-VAT A4 sheet includes buyer and lines without seller details',
    (tester) async {
      await tester.runAsync(() async {
        final order = {
          'invoice_number': '2026-001/001/01',
          'invoice_date': '2026-12-08',
          'branch_name': 'SellerBranch',
          'company_name': 'BuyerClinic',
          'company_register_number': '7771001',
          'company_contact_phone_number': '99000001',
          'vat_bank_account_number': '500888000',
          'no_vat_bank_account_number': '500777000',
          'total': 250,
          'tax': 0,
          'items': [
            {
              'product_name': 'Composite',
              'variant_code': 'REF08',
              'warehouse_name': 'SellerWarehouse',
              'quantity': 2,
              'unit_price': 125,
              'price': 250,
              'lot_number': 'LOT07',
              'expiration_date': '2028-04',
            },
          ],
        };
        final bytes = await buildOrderPdf(
          order,
          format: PdfPageFormat.a4,
          includeVat: false,
        );
        await reader.pdfrxInitialize();
        final doc = await reader.PdfDocument.openData(
          bytes,
          sourceName: 'non-vat-sheet',
        );
        try {
          final text = (await doc.pages.single.loadText())!.fullText;
          for (final field in [
            'Тооцооны хуудас',
            '2026-001/001/01',
            '2026-12-08',
            'BuyerClinic',
            '7771001',
            '99000001',
            'Composite',
            'REF08',
            'LOT07',
            '2028-04',
            '250.00',
          ]) {
            expect(text, contains(field));
          }
          for (final field in [
            'SellerBranch',
            'SellerWarehouse',
            '500888000',
            '500777000',
            'НӨАТ',
          ]) {
            expect(text, isNot(contains(field)));
          }
          expect(order['branch_name'], 'SellerBranch');
          expect(order['no_vat_bank_account_number'], '500777000');
        } finally {
          await doc.dispose();
        }
      });
    },
  );

  testWidgets('a long Mongolian invoice exports on more than one A4 page', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bytes = await buildOrderPdf(
        {
          'invoice_number': 'T-20261208-000001',
          'invoice_date': '2026-12-08',
          'branch_name': 'Үндсэн салбар',
          'company_name': 'Шүдний эмнэлэг',
          'vat_bank_account_number': '94000004',
          'is_paid': false,
          'subtotal': 12000,
          'tax': 1200,
          'total': 13200,
          'items': List.generate(
            90,
            (i) => {
              'product_name': 'Сургалтын багаж ${i + 1}',
              'quantity': 1,
              'unit_price': 132,
              'price': 132,
            },
          ),
        },
        format: PdfPageFormat.a4,
        includeVat: true,
      );
      final pdf = latin1.decode(bytes);
      expect(pdf, startsWith('%PDF-'));
      expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length, greaterThan(1));
      await reader.pdfrxInitialize();
      final doc = await reader.PdfDocument.openData(
        bytes,
        sourceName: 'vat-invoice',
      );
      try {
        final header = (await doc.pages.first.loadText())!.fullText;
        expect(header, contains('Үндсэн салбар'));
        expect(header, contains('94000004'));
        expect(header, contains('Шүдний эмнэлэг'));
      } finally {
        await doc.dispose();
      }
    });
  });
}
