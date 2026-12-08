import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/order_pdf.dart';
import 'package:pdf/pdf.dart';

void main() {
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
    });
  });
}
