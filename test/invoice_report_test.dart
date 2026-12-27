import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/invoice_excel.dart';
import 'package:oyudent_pos/services/invoice_report.dart';

void main() {
  test('Sales report keeps buyer, codes, dispatched quantities and totals', () {
    final template = File('assets/invoice_template.xlsx').readAsBytesSync();
    final bytes = invoiceReport((
      template: template,
      invoice: {
        'invoice_number': '2026-001/001/03',
        'company_name': 'Жишээ Дент',
        'total_gross': 660,
      },
      lines: [
        for (var i = 0; i < 3; i++)
          {
            'quantity': 2,
            'product_name': '=A1 & B1',
            'barcode': '000013',
            'lot': '00$i',
            'unit_price': 110,
            if (i > 0) 'net_unit_price': 100,
            'tax': 20,
          },
      ],
    ));
    final header = excelRows(bytes, 'Баримт', rawColumns: true);
    expect(header.first['A'], 'Зарлага    № 2026-001/001/03');
    expect(header[2]['A'], 'Худалдан авагч');
    expect(header[2]['B'], 'Жишээ Дент');
    expect(header[2]['H'], '6');
    expect(header[2]['J'], '660');
    final rows = excelRows(bytes, 'Баримт', headerRow: 5);
    expect(rows, hasLength(3));
    expect(rows.last['Бараа'], '=A1 & B1');
    expect(rows.last['Баркод / Код'], '000013');
    expect(rows.last['Лот'], '002');
    expect(rows.last['Тоо'], '2');
    expect(rows.first['Мөрийн дүн НӨАТ-тай'], '220');
    expect(num.parse(rows.first['Мөрийн дүн НӨАТ-гүй']!), 200);
    expect(rows.last['Мөрийн дүн НӨАТ-гүй'], '200');
  });
}
