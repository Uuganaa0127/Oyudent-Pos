import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';

Map<String, dynamic> invoice(String id, {String status = 'DELIVERED'}) => {
  'id': id,
  'invoice_number': 'INV-$id',
  'company_name': 'Clinic $id',
  'company_register_number': 'REG-$id',
  'status_code': 'ORDER_STATUS_$status',
  'total_gross': '10000.50',
  'is_loan': false,
};

http.Response ok(dynamic data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': data})),
  200,
);

Future<void> open(
  WidgetTester tester, {
  Directory? directory,
  String? user,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(820, 740);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ZarlagaInvoicePage(
          key: ValueKey(user),
          apiToken: 'fixture',
          accountId: user,
          directory: directory,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Хүргэгдсэн · Төлбөр'));
  await tester.pumpAndSettle();
}

void main() {
  test(
    'Delivery, terms and missing or inconsistent evidence never prove payment',
    () {
      final order = invoice('1');
      PaymentState status(Map<String, dynamic> fields) =>
          InvoicePayment.read({...order, ...fields}).state;
      expect(status({'due_date': '2025-03-02'}), PaymentState.unknown);
      expect(status({'is_paid': false}), PaymentState.unpaid);
      expect(status({'payment_status': 'paid'}), PaymentState.paid);
      expect(status({'paid_amount': '0.00'}), PaymentState.unpaid);
      expect(status({'paid_amount': '10,000.50'}), PaymentState.paid);
      expect(status({'paid_amount': 10000}), PaymentState.partial);
      expect(status({'paid_amount': 'bad'}), PaymentState.unknown);
      expect(
        status({'total_gross': null, 'paid_amount': 12, 'is_paid': false}),
        PaymentState.partial,
      );
      expect(status({'balance': 0}), PaymentState.paid);
      expect(status({'balance': '10000.50'}), PaymentState.unpaid);
      expect(status({'balance': 12, 'is_paid': true}), PaymentState.unknown);
      expect(status({'paid_amount': 20, 'balance': 0}), PaymentState.unknown);
      expect(status({'total_gross': 0, 'balance': 0}), PaymentState.unknown);
      expect(
        paymentsByOrder([
          {'id': '1', 'status_code': 'LOAN_PAID'},
          {'order_id': '2', 'status_code': 'LOAN_PAID'},
          {'order_id': '2', 'balance': 100},
        ]),
        {'2': InvoicePayment.unknown},
      );
    },
  );

  testWidgets(
    'Delivered list filters by payment, searches within results and refreshes safely',
    (tester) async {
      final requests = <String>[];
      final orders = [
        {...invoice('A'), 'is_paid': true},
        {...invoice('B'), 'is_paid': false},
        {...invoice('C'), 'is_loan': true},
        invoice('D'),
        for (final status in [
          'SHIPPING',
          'RETURNED',
          'CANCELLED',
          'FAILED_DELIVERY',
        ])
          {...invoice(status, status: status), 'is_paid': true},
      ];
      var fail = false;
      await http.runWithClient(
        () async {
          await open(tester);
          expect(find.text('Бүгд (4)'), findsOneWidget);
          for (final state in PaymentState.values) {
            expect(find.text('${state.label} (1)'), findsOneWidget);
          }
          await tester.tap(find.text('Хэсэгчлэн (1)'));
          await tester.pumpAndSettle();
          expect(find.textContaining('INV-C'), findsOneWidget);
          expect(find.text('₮8,000.50'), findsOneWidget);
          expect(find.textContaining('INV-A'), findsNothing);
          await tester.tap(find.text('Төлөөгүй (1)'));
          await tester.pumpAndSettle();
          expect(find.textContaining('INV-B'), findsOneWidget);
          await tester.enterText(find.byType(TextField), 'reg-a');
          await tester.pumpAndSettle();
          expect(find.text('Төлөөгүй (0)'), findsOneWidget);
          await tester.tap(find.text('Төлсөн (1)'));
          await tester.pumpAndSettle();
          expect(find.textContaining('INV-A'), findsOneWidget);
          await tester.enterText(find.byType(TextField), '');
          fail = true;
          await tester.tap(find.byTooltip('Баримтуудыг шинэчлэх'));
          await tester.pumpAndSettle();
          expect(find.text('Тулгах (2)'), findsOneWidget);
          expect(find.text('Хэсэгчлэн (0)'), findsOneWidget);
          expect(find.textContaining('INV-A'), findsOneWidget);
          expect(requests, [
            'GET /order/list',
            'GET /order-loan/list',
            'GET /order/list',
            'GET /order-loan/list',
          ]);
          expect(tester.takeException(), isNull);
        },
        () => MockClient((r) async {
          final path = r.url.path.replaceFirst('/admin/api/v1', '');
          requests.add('${r.method} $path');
          if (path == '/order/list') return ok(orders);
          if (fail) return http.Response('{}', 403);
          return ok([
            {
              'id': 'different',
              'order_id': 'C',
              'total_amount': 10000.5,
              'paid_amount': 2000,
              'balance': '8000.50',
            },
          ]);
        }),
      );
    },
  );

  testWidgets(
    'Local marks stay on the account, can be cleared and defer to the server',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync('pos-notes-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final row = invoice('1');
      Future<void> mark(String choice) async {
        await tester.tap(find.text('Төлөв тэмдэглэх'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(SimpleDialogOption, choice));
        await tester.pumpAndSettle();
      }

      Future<void> refresh() async {
        await tester.tap(find.byTooltip('Баримтуудыг шинэчлэх'));
        await tester.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await open(tester, directory: directory, user: 'one');
          await mark('Төлсөн');
          await refresh();
          expect(find.text('Төлсөн · Энэ төхөөрөмж'), findsOneWidget);
          await open(tester, directory: directory, user: 'two');
          expect(find.text('Тулгах (1)'), findsOneWidget);
          await open(tester, directory: directory, user: 'one');
          await mark('Тэмдэглэл арилгах');
          await refresh();
          expect(find.text('Тулгах (1)'), findsOneWidget);
          await mark('Төлөөгүй');
          row['total_gross'] = 11000;
          await refresh();
          expect(find.text('Тулгах (1)'), findsOneWidget);
          await mark('Төлөөгүй');
          row['is_paid'] = true;
          await refresh();
          expect(find.text('Төлсөн (1)'), findsOneWidget);
          expect(find.text('Төлөв тэмдэглэх'), findsNothing);
        },
        () => MockClient((r) async {
          expect(r.method, 'GET');
          if (r.url.path.endsWith('/pos/register'))
            return http.Response('', 404);
          expect(r.url.path, endsWith('/order/list'));
          return ok([row]);
        }),
      );
    },
  );

  testWidgets(
    'An unlinked loan is checked using only its order-specific schedule',
    (tester) async {
      final calls = <String>[];
      await http.runWithClient(
        () async {
          await open(tester);
          expect(find.text('Тулгах (1)'), findsOneWidget);
          expect(find.text('Төлөв тэмдэглэх'), findsNothing);
          await tester.tap(find.text('Зээлийн хуваарь'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Хаах'));
          await tester.pumpAndSettle();
          expect(find.text('Төлсөн (1)'), findsOneWidget);
          expect(calls, [
            '/order/list',
            '/order-loan/list',
            '/order-loan/by-order/44',
          ]);
        },
        () => MockClient((r) async {
          final path = r.url.path.replaceFirst('/admin/api/v1', '');
          calls.add(path);
          expect(r.method, 'GET');
          return switch (path) {
            '/order/list' => ok([
              {...invoice('44'), 'is_loan': true},
            ]),
            '/order-loan/list' => ok([
              {
                'id': '44',
                'invoice_number': 'INV-44',
                'total_amount': 100,
                'paid_amount': 0,
              },
            ]),
            '/order-loan/by-order/44' => ok({
              'status_code': 'LOAN_PAID',
              'balance': 0,
              'schedules': [],
            }),
            _ => throw StateError(path),
          };
        }),
      );
    },
  );

  testWidgets(
    'A newly delivered order appears after the server confirms the transition',
    (tester) async {
      var status = 'SHIPPING';
      await http.runWithClient(
        () async {
          await open(tester);
          expect(find.text('Бүгд (0)'), findsOneWidget);
          await tester.tap(find.text('Бүх зарлага'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Хүргэлтийн төлөв солих'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Хүргэгдсэн төлөвт шилжүүлэх'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Хүргэгдсэн · Төлбөр'));
          await tester.pumpAndSettle();
          expect(find.text('Бүгд (1)'), findsOneWidget);
          expect(find.text('Тулгах (1)'), findsOneWidget);
          expect(find.textContaining('INV-5'), findsOneWidget);
        },
        () => MockClient((r) async {
          if (r.method == 'POST') {
            expect(r.url.path, endsWith('/order/change-status'));
            expect(jsonDecode(r.body), {
              'id': '5',
              'statusCode': 'ORDER_STATUS_DELIVERED',
            });
            status = 'DELIVERED';
            return ok({});
          }
          expect(r.url.path, endsWith('/order/list'));
          return ok([invoice('5', status: status)]);
        }),
      );
    },
  );
}
