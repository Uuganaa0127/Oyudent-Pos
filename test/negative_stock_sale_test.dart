import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/sale_queue.dart';

typedef _Row = Map<String, dynamic>;

void main() {
  testWidgets(
    'Only the shortage shown at checkout may sync, once, on the exact stock row',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1540, 1180);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-negative-sale-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final key = base64Url.encode(utf8.encode(jsonEncode(['u', 'b'])));
      final file = File('${dir.path}/sale-queue/$key.json');
      final queue = SaleQueue(file, 'u', 'b');
      final posts = <_Row>[];
      final orders = <_Row>[];
      _Row lot(String name, int quantity, {bool virtual = false}) => {
        'id': 'stock-$name',
        'product_id': name,
        'product_name': name,
        'variant_id': 'variant-$name',
        'warehouse_id': 'warehouse',
        'branch_id': 'b',
        'quantity': '$quantity',
        'unit_price': '100',
        'in_invoice_id': virtual
            ? '00000000-0000-0000-0000-000000000000'
            : 'receipt-$name',
      };
      final normal = lot('Normal', 2);
      final negative = lot('Short', -1);
      final partial = lot('Partial', 1);
      final opening = lot('Unreceived', 0, virtual: true);
      final received = lot('Empty', 0);
      final stock = [normal, negative, partial, opening, received];
      http.Response data(Object value) =>
          http.Response.bytes(utf8.encode(jsonEncode({'data': value})), 200);
      Future<http.Response> respond(http.Request r) async {
        final path = r.url.path.replaceFirst('/admin/api/v1', '');
        if (r.url.host == 'api.github.com' || path.startsWith('/pos/'))
          return http.Response('{}', 404);
        if (r.method == 'POST') {
          expect(path, '/order/');
          final body = jsonDecode(utf8.decode(r.bodyBytes)) as _Row;
          posts.add(body);
          // A Go order is pending until it ships. No stock change at POST.
          orders.add({
            'id': body['requestId'],
            'invoice_number': body['invoiceNumber'],
            'branch_id': 'b',
            'company_id': 'c',
            'status_code': 'ORDER_STATUS_PENDING',
            'total': body['total'],
          });
          return data({
            'id': body['requestId'],
            'invoiceNumber': body['invoiceNumber'],
          });
        }
        return switch (path) {
          '/company/ref' => data([
            {'id': 'c', 'name': 'Buyer', 'contactPhoneNumber': ''},
          ]),
          '/branch/ref' => data([
            {'id': 'b', 'name': 'Branch'},
          ]),
          '/product/list' || '/ref-data/PRODUCT_CATEGORY' => data([]),
          '/order/list' => data(orders),
          '/order/get-available-stocks' => data(stock),
          _ => http.Response('{}', 404),
        };
      }

      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Future<void> sync({bool held = true}) async {
        await tap(find.byKey(const ValueKey('sync-all')));
        await tap(find.byKey(const ValueKey('sync-all-confirm')));
        expect(
          find.text(held ? 'Шалгах зүйл байна' : 'Синк дууслаа'),
          findsOneWidget,
        );
        if (held) {
          expect(posts, isEmpty);
          expect(queue.read().single['sent'], isFalse);
        }
        await tap(find.text('Хаах'));
      }

      await http.runWithClient(() async {
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              initialToken: 'sample',
              accountId: 'u',
              draftDirectory: dir,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Үлдэгдэл: -1'), findsOneWidget);
        await tap(find.text('Short'));
        expect(find.text('Сөрөг үлдэгдэл · -1 → -2'), findsOneWidget);
        expect(find.textContaining('NEG-STOCK'), findsNothing);
        await tap(find.text('Partial'));
        await tap(find.byIcon(Icons.add_circle_outline).last);
        expect(find.text('Сөрөг үлдэгдэл · 1 → -1'), findsOneWidget);
        await tap(find.text('Unreceived'));
        expect(find.textContaining('NEG-STOCK'), findsOneWidget);
        await tap(find.text('Normal'));
        await tap(find.text('Empty'));
        await t.tap(find.text('Баримт шалгах'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const ValueKey('shortage-review')), findsOneWidget);
        expect(
          find.textContaining('Үлдэгдэл аль хэдийн сөрөг'),
          findsOneWidget,
        );
        expect(find.textContaining('Захиалга үлдэгдлээс их'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('sale-save-offline')));
        for (var n = 0; n < 150 && !file.existsSync(); n++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await t.pump(const Duration(milliseconds: 30));
        }
        await t.pumpAndSettle();
        final entry = queue.read().single;
        final lines = (entry['receipt']['lines'] as List).cast<_Row>();
        expect(lines.map((l) => l['stockAtSale']), [-1, 1, 0, 2, 0]);
        expect(lines.map((l) => l['backorder']), [
          true,
          true,
          true,
          false,
          true,
        ]);
        expect(posts, isEmpty);
        expect(find.text('Үлдэгдэл: -2'), findsOneWidget);
        // A dropped balance, changed lot, or ambiguous match holds the whole receipt.
        negative['quantity'] = '-2';
        await sync();
        negative['quantity'] = '-1';
        partial['quantity'] = '0';
        await sync();
        partial['quantity'] = '1';
        normal['quantity'] = '0';
        await sync();
        normal['quantity'] = '2';
        opening['in_invoice_id'] = 'new-supplier';
        await sync();
        opening['in_invoice_id'] = '00000000-0000-0000-0000-000000000000';
        received['id'] = 'new-stock-row';
        await sync();
        received['id'] = 'stock-Empty';
        stock.add({...negative, 'id': 'different-row'});
        await sync();
        stock.removeLast();
        await sync(held: false);
        expect(queue.read(), isEmpty);
        final sent = (posts.single['items'] as List).cast<_Row>();
        expect(sent.map((line) => line['quantity']), [1, 2, 1, 1, 1]);
        expect(sent.map((line) => line['inInvoiceId']), [
          'receipt-Short',
          'receipt-Partial',
          '',
          'receipt-Normal',
          'receipt-Empty',
        ]);
        expect(
          sent.any(
            (line) =>
                line.containsKey('stockAtSale') ||
                line.containsKey('backorder'),
          ),
          isFalse,
        );
        expect(posts.single['requestId'], entry['body']['requestId']);
        expect(find.text('Үлдэгдэл: -1'), findsOneWidget);
        await sync(held: false);
        expect(posts, hasLength(1));
        await t.pumpWidget(const SizedBox.shrink());
      }, () => MockClient(respond));
    },
  );
}
