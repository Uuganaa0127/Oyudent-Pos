import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';
import 'package:oyudent_pos/services/pos_backup.dart';
import 'package:oyudent_pos/services/sales_insights.dart';

void main() {
  test('Confirmed sales, unknown debt, duplicate IDs, cancelled transfers and 30-day forecast', () {
    final s = SalesInsights(DateTime.utc(2026, 12, 30), 'b');
    s.branches['b'] = BranchFigures('b', 'Centech');
    s.branches['a'] = BranchFigures('a', 'Oyudent');
    void sale(
      String id, {
      String branch = 'b',
      String status = 'DELIVERED',
      bool transfer = false,
      String date = '2026-12-30',
      bool incomplete = false,
      InvoicePayment payment = InvoicePayment.unknown,
    }) {
      s.include(
        {
          'id': id,
          'invoice_date': date,
          'total': 100,
          'branch_id': branch,
          'status_code': 'ORDER_STATUS_$status',
          'company_name': 'Клиник',
          'company_id': id == '2' ? 'new' : 'old',
        },
        payment,
        incomplete
            ? []
            : [
                {
                  'product_id': 'p',
                  'variant_id': 'v',
                  'product_name': 'GI implant',
                  'quantity': '15',
                },
              ],
        transfer: transfer,
      );
    }

    sale(
      '1',
      payment: const InvoicePayment(PaymentState.partial, remaining: 5000),
    );
    sale('1');
    sale('2');
    sale('3', transfer: true);
    sale('4', status: 'RETURNED');
    sale('5', status: 'CANCELLED');
    sale('6', status: 'PENDING');
    sale('7', branch: 'a');
    sale(
      '8',
      date: '2026-11-30',
      payment: const InvoicePayment(PaymentState.paid),
    );
    expect(s.selected.daily, 20000);
    expect(s.selected.delivered, 2);
    expect(s.selected.pending, 1);
    expect(s.selected.outstanding, 5000);
    expect(s.selected.unknown, 1);
    expect(s.branches['a']!.daily, 10000);
    expect(s.buyers, hasLength(2));
    expect(s.buyers.first.favorite, 'GI implant');
    expect(s.top().single.value, 30);
    expect(s.top(days: 30).single.value, 30);
    final need = s.restock({
      ('p', 'v'): (name: 'Implant', stock: 2),
      ('p', 'other'): (name: 'Other', stock: 100),
    });
    expect(need.single.forecast, 7);
    expect(need.single.suggested, 5);
    expect(s.complete, isTrue);
    sale('9', incomplete: true);
    expect(s.complete, isFalse);
  });

  test(
    'Mongolian POS questions separate location, forecast and customer history',
    () {
      expect(
        ShopQuestion('Өнөөдөр ямар бараа хамгийн их зарагдсан бэ?').intent,
        ShopIntent.bestseller,
      );
      final q = ShopQuestion(
        'GI implant аль агуулахын ямар тавиур дээр байна?',
      );
      expect(q.terms, ['gi', 'implant']);
      expect(q.matches('GI-Implant 4.2'), isTrue);
      expect(q.matches('GI cement'), isFalse);
      expect(ShopQuestion('DemoDent ХХК юу авсан бэ?').terms, ['demodent']);
      expect(ShopQuestion('Нөхөх бараа').intent, ShopIntent.forecast);
      expect(ShopQuestion('Харилцагчийн худалдан авалт').terms, isEmpty);
    },
  );

  test('The previous good sync time survives a failure; snapshots rotate and never overwrite the primary file', () {
    final dir = Directory.systemTemp.createTempSync('pos-resilience');
    addTearDown(() => dir.deleteSync(recursive: true));
    final source = File('${dir.path}/queue.json');
    for (var version = 1; version <= 4; version++) {
      source.writeAsStringSync('$version');
      PosBackup.save(source);
      if (version == 2) PosBackup.save(source, beforeSync: true);
    }
    expect(PosBackup.location(source).readAsStringSync(), '4');
    expect(PosBackup.location(source, 'previous').readAsStringSync(), '3');
    expect(PosBackup.location(source, 'before-sync').readAsStringSync(), '2');
    expect(source.readAsStringSync(), '4');
    final clock = DateTime.utc(2026, 12, 30, 6, 7);
    final log = const PosSyncLog().record(clock, [], complete: true).record(
      clock.add(const Duration(hours: 1)),
      ['missing stock', 'missing stock'],
      complete: false,
    );
    final file = File('${dir.path}/log.json')
      ..writeAsStringSync(jsonEncode(log.json('u')));
    expect(PosSyncLog.read(file, 'u').lastSuccess, clock);
    expect(PosSyncLog.read(file, 'u').issues, ['missing stock']);
    expect(PosSyncLog.read(file, 'other').lastSuccess, isNull);
  });

  testWidgets(
    'Comparison, overview, local queries, sync log and offline reopen are scoped to the active till',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('shop-report-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      t.view.physicalSize = const Size(1360, 875);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var offline = false;
      var reads = 0;
      http.Response result(Object data) => http.Response(
        jsonEncode({'data': data}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      Future<http.Response> respond(http.Request req) async {
        expect(req.method, 'GET');
        final path = req.url.path.replaceFirst('/admin/api/v1', '');
        if (req.url.host == 'api.github.com' || path.startsWith('/pos/'))
          return http.Response('{}', 404);
        final branch = req.url.queryParameters['branch_id'];
        reads++;
        if (offline && path == '/order/get-available-stocks')
          return http.Response('{}', 503);
        return result(switch (path) {
          '/company/ref' => [
            {'id': 'c', 'name': 'DemoDent'},
          ],
          '/branch/ref' => [
            {'id': 'b', 'name': 'Centech'},
            {'id': 'a', 'name': 'Oyudent'},
          ],
          '/ref-data/PRODUCT_CATEGORY' || '/product/list' => [],
          '/warehouse/ref/list' => [
            for (final b in ['a', 'b'])
              {
                'id': 'w-$b',
                'branch_id': b,
                'name': b == 'a' ? 'Oimon' : 'River Garden',
              },
          ],
          '/order/get-available-stocks' => {
            'items': [
              {
                'product_id': 'p',
                'product_name': 'GI implant',
                'variant_id': 'v',
                'quantity': branch == 'a' ? 9 : 3,
                'branch_id': branch,
                'warehouse_name': branch == 'a' ? 'Oimon' : 'River Garden',
                'warehouse_id': 'w-$branch',
                'batch_number': 'LOT-$branch',
                'shelf_label': 'rack-$branch',
                'unit_price': 100,
              },
            ],
          },
          '/order/list' => [
            for (final b in ['a', 'b'])
              {
                'id': 's-$b',
                'invoice_date': '2026-12-30',
                'branch_id': b,
                'company_id': 'c',
                'company_name': 'DemoDent',
                'invoice_number': 'INV-$b',
                'total': b == 'b' ? 7000 : 5000,
                'balance': 200,
                'updated_at': 'v1',
                'status_code': 'ORDER_STATUS_DELIVERED',
              },
          ],
          '/order/item/list' => [
            {
              'order_id': 's-b',
              'product_id': 'p',
              'product_variant_id': 'v',
              'product_name': 'GI implant',
              'quantity': 30,
              'branch_id': 'b',
            },
          ],
          _ => throw StateError(path),
        });
      }

      Future<void> press(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Future<void> show() async {
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              key: UniqueKey(),
              initialToken: 'fixture',
              accountId: 'cashier',
              draftDirectory: dir,
              reportClock: () => DateTime.utc(2026, 12, 30, 9, 45),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('sync-status')), findsOneWidget);
        final n = reads;
        await press(find.byKey(const ValueKey('compare-stock')));
        expect(find.textContaining('Oimon  ·  9'), findsOneWidget);
        expect(find.textContaining('River Garden  ·  3'), findsOneWidget);
        expect(find.textContaining('rack-a'), findsOneWidget);
        await press(find.text('Хаах'));
        await press(find.text('Хяналт'));
        expect(find.text('₮7,000'), findsWidgets);
        expect(find.textContaining('₮5,000'), findsWidgets);
        expect(find.textContaining('Нөхөх 4'), findsOneWidget);
        Future<String> ask(String text) async {
          final q = find.byKey(const ValueKey('insight-query'));
          await t.ensureVisible(q);
          await t.enterText(q, text);
          await t.testTextInput.receiveAction(TextInputAction.done);
          await t.pumpAndSettle();
          return t
              .widget<SelectableText>(
                find.byKey(const ValueKey('insight-answer')),
              )
              .data!;
        }

        expect(
          await ask('Өнөөдөр ямар бараа хамгийн их зарагдсан бэ?'),
          contains('GI implant · 30'),
        );
        final a = await ask('GI implant аль агуулахын ямар тавиур дээр байна?');
        expect(a, contains('rack-a'));
        expect(a, contains('rack-b'));
        expect(await ask('DemoDent юу авсан бэ?'), contains('DemoDent'));
        if (offline) expect(reads, n);
        await press(find.byKey(const ValueKey('sync-status')));
        expect(find.text('Автомат нөөц хуулбар'), findsOneWidget);
        await press(find.text('Хаах'));
        expect(t.takeException(), isNull);
      }

      await http.runWithClient(() async {
        await show();
        await t.pumpWidget(const SizedBox.shrink());
        offline = true;
        await show();
      }, () => MockClient(respond));
    },
  );
}
