import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

void main() {
  testWidgets(
    'Dispatch advances only when selected, and shipment retains its date picker',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 768);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var status = 'ORDER_STATUS_PENDING';
      final writes = <Map<String, dynamic>>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(body: ZarlagaInvoicePage(apiToken: 'test')),
            ),
          );
          await tester.pumpAndSettle();
          Color? labelColor(String label) =>
              tester.widget<Text>(find.text(label)).style?.color;
          expect(labelColor('Хүлээгдэж буй'), Colors.white);
          expect(labelColor('Бэлтгэж байна'), isNot(Colors.white));
          await tester.tap(find.text('Бэлтгэж эхлэх'));
          await tester.pumpAndSettle();
          expect(writes, isEmpty);
          final prepare = find.text('Бэлтгэж байна төлөвт шилжүүлэх');
          expect(
            tester.getTopLeft(prepare).dy,
            lessThan(tester.getTopLeft(find.text('Захиалга цуцлах')).dy),
          );
          await tester.tap(prepare);
          await tester.pumpAndSettle();
          expect(writes, [
            {'id': 'test-101', 'statusCode': 'ORDER_STATUS_PROCESSING'},
          ]);
          expect(labelColor('Бэлтгэж байна'), Colors.white);
          expect(labelColor('Хүлээгдэж буй'), isNot(Colors.white));
          await tester.tap(find.text('Зарлагын баримт үүсгэх'));
          await tester.pumpAndSettle();
          expect(find.byType(DatePickerDialog), findsOneWidget);
          Navigator.pop(tester.element(find.byType(DatePickerDialog)));
          await tester.pumpAndSettle();
          expect(writes, hasLength(1));
          expect(tester.takeException(), isNull);
        },
        () => MockClient((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, endsWith('/order/change-status'));
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            writes.add(body);
            status = body['statusCode'] as String;
            return http.Response('{"status":"success"}', 200);
          }
          expect(request.url.path, endsWith('/order/list'));
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'test-101',
                  'invoice_number': 'INV-101',
                  'company_name': 'Test',
                  'status_code': status,
                  'total_gross': '100',
                },
              ],
            }),
            200,
          );
        }),
      );
    },
  );
}
