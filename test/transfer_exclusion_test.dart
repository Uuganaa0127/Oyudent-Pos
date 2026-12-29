import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/payment_register.dart';

const walkIn = <String, dynamic>{
  'id': 'i',
  'branch_id': 'c',
  'company_id': null,
  'invoice_number': 'INV-123',
  'status_code': 'ORDER_STATUS_DELIVERED',
  'total_gross': '100',
  'is_paid': false,
};

void main() {
  test('A missing buyer has the same stamp in the list and details, including old receipts', () {
    expect(invoiceStamp(walkIn), invoiceStamp({...walkIn, 'company_id': ''}));
    final key = orderKey(walkIn);
    final register = RegisterSnapshot([
      for (final id in [null, ''])
        {
          'id': 'receipt-$id',
          'kind': 'payment',
          'order': key,
          'stamp': fingerprint([key, id, 'INV-123', 10000]),
          'amount': 2000,
        },
    ]);
    expect(register.due(walkIn), 6000);
    expect(register.due({...walkIn, 'company_id': ''}), 6000);
    expect(register.due({...walkIn, 'company_id': 'buyer'}), isNull);
    expect(register.due({...walkIn, 'total_gross': '150'}), isNull);
  });

  testWidgets(
    'Transfer invoices are read-only and excluded from customer receipts online and offline',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('transfer-exclusion-');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1250, 1700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final history = [
        for (final stage in ['PROCESSING', 'SHIPPING', 'RETURNED', 'DELIVERED'])
          <String, dynamic>{
            ...walkIn,
            'id': stage,
            'invoice_number': 'MOVE-$stage',
            'company_name': 'Оюудент ХХК',
            'status_code': 'ORDER_STATUS_$stage',
          },
        <String, dynamic>{...walkIn, 'company_name': 'Oyudent Dentist'},
      ];
      await http.runWithClient(
        () async {
          for (final offline in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: ZarlagaInvoicePage(
                    key: ValueKey(offline),
                    apiToken: 'fixture',
                    accountId: 'cashier',
                    branchId: 'c',
                    directory: dir,
                    offline: offline,
                    branches: [
                      {'id': 'c', 'name': 'Centech'},
                      if (!offline) {'id': 'o', 'name': 'Oyudent'},
                    ],
                    initialHistory: offline ? null : Future.value(history),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('MOVE-PROCESSING'), findsOneWidget);
            expect(find.text('MOVE-SHIPPING'), findsOneWidget);
            expect(find.text('MOVE-RETURNED'), findsOneWidget);
            expect(find.text('MOVE-DELIVERED'), findsOneWidget);
            expect(find.byTooltip('Хүргэлтийн төлөв солих'), findsNothing);
            expect(find.text('Зарлагын баримт үүсгэх'), findsNothing);
            expect(find.text('Хүргэлт цуцлах'), findsNothing);
            expect(find.text('Буцаагдсан захиалгыг засах'), findsNothing);
            expect(
              find.text('Төлсөн болгох'),
              offline ? findsNothing : findsOneWidget,
            );
            await tester.tap(find.text('Хүргэгдсэн · Төлбөр'));
            await tester.pumpAndSettle();
            expect(find.textContaining('MOVE-'), findsNothing);
            expect(find.textContaining('INV-123'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        },
        () => MockClient((request) async {
          expect(request.method, 'GET');
          return http.Response('{"message":"No register"}', 404);
        }),
      );
    },
  );
}
