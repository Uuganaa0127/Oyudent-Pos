import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loan_api.dart';

void main() {
  testWidgets(
    'Receiving permissions do not add stock-in navigation or invoice requests to POS',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1440, 980);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-scope-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final calls = <String>[];

      Future<http.Response> respond(http.Request request) async {
        final path = request.url.path.replaceFirst('/admin/api/v1', '');
        calls.add('${request.method} $path');
        if (request.url.host == 'api.github.com' || path.startsWith('/pos/')) {
          return http.Response('{}', 404);
        }
        final data = switch (path) {
          '/company/ref' => [
            {'id': 'c', 'name': 'Customer'},
          ],
          '/branch/ref' => [
            {'id': 'b', 'name': 'Oyudent'},
          ],
          '/order/get-available-stocks' => [
            {
              'branch_id': 'b',
              'warehouse_id': 'w',
              'warehouse_name': 'Oimon',
              'product_id': 'p',
              'product_name': 'Composite',
              'variant_id': 'v',
              'in_invoice_id': 'lot-origin',
              'quantity': 10,
              'unit_price': 100,
            },
          ],
          '/product/list' ||
          '/ref-data/PRODUCT_CATEGORY' ||
          '/order/list' => [],
          _ => throw StateError(path),
        };
        return http.Response(jsonEncode({'data': data}), 200);
      }

      Future<void> tap(Finder target) async {
        await t.ensureVisible(target.first);
        await t.tap(target.first);
        await t.pumpAndSettle();
      }

      void expectSalesOnly() {
        for (final label in [
          'Орлогын падаан',
          'Stock in',
          'Incoming invoices',
          'Орлогодох',
          'Орлого нэмэх',
          'Орлого бүртгэх',
          'New stock receipt',
        ]) {
          expect(find.text(label), findsNothing);
        }
        for (final id in [
          'incoming-new',
          'incoming-refresh',
          'receive-confirm',
        ]) {
          expect(find.byKey(ValueKey(id)), findsNothing);
        }
        expect(calls.where((call) => call.contains('/in-invoice')), isEmpty);
      }

      await http.runWithClient(() async {
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              initialToken: 'fixture',
              accountId: 'cashier',
              draftDirectory: dir,
              verifiedProfile: true,
              loanAccess: LoanAccess({
                'perms': [
                  'GET_API_V1_IN_INVOICE_LIST',
                  'POST_API_V1_IN_INVOICE',
                ],
              }),
              reportClock: () => DateTime.utc(2026, 12, 29, 1),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Composite'), findsOneWidget);
        expect(find.text('Зарлага'), findsWidgets);
        expectSalesOnly();
        await tap(find.text('English'));
        expect(find.text('Stock out'), findsWidgets);
        expectSalesOnly();
        await tap(find.text('Монгол'));

        final refreshStart = calls.length;
        await tap(find.byKey(const ValueKey('sales-download')));
        await t.pump(const Duration(seconds: 6));
        await t.pumpAndSettle();
        expect(
          calls.skip(refreshStart),
          contains('GET /order/get-available-stocks'),
        );
        expectSalesOnly();

        final syncStart = calls.length;
        await tap(find.byKey(const ValueKey('sync-all')));
        await tap(find.byKey(const ValueKey('sync-all-confirm')));
        expect(find.text('Синк дууслаа'), findsOneWidget);
        await tap(find.text('Хаах'));
        expect(
          calls.skip(syncStart),
          containsAll(['GET /order/list', 'GET /order/get-available-stocks']),
        );
        await tap(find.text('Зарлага'));
        expect(find.byType(ZarlagaInvoicePage), findsOneWidget);
        expectSalesOnly();
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
      }, () => MockClient(respond));
    },
  );
}
