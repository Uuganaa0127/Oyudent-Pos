import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/invoice_excel.dart';
import 'package:oyudent_pos/services/invoice_report.dart';

void main() {
  test('Invoice Excel keeps codes as text and uses original receipts and per-unit extras', () {
    final template = File('assets/invoice_template.xlsx').readAsBytesSync();
    for (final incoming in [true, false]) {
      final bytes = invoiceReport((
        incoming: incoming,
        template: template,
        invoice: {'invoice_number': '003', 'total_gross': 123},
        lines: [
          for (var i = 0; i < 3; i++)
            {
              'first_quantity': 5,
              'quantity': 2,
              'product_name': '=A1 & B1',
              'barcode': '000013',
              'lot': '00$i',
              'unit_price': 110,
              'net_unit_price': 100,
              'tax': 20,
              'extra_cost_per_unit': 2,
            },
        ],
      ));
      final rows = excelRows(bytes, 'Баримт', headerRow: 5);
      expect(rows, hasLength(3));
      expect(rows.last['Бараа'], '=A1 & B1');
      expect(rows.last['Баркод / Код'], '000013');
      expect(rows.last['Лот'], '002');
      expect(rows.last['Тоо'], incoming ? '5' : '2');
      expect(rows.first['Мөрийн дүн НӨАТ-тай'], incoming ? '560' : '220');
      expect(rows.first['Мөрийн дүн НӨАТ-гүй'], incoming ? '510' : '200');
    }
  });
}
