import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

void main() {
  testWidgets(
    'One card per product; checkout preserves the selected zero-stock and stocked lines',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1500, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final posted = <Map<String, dynamic>>[];
      final drafts = Directory.systemTemp.createTempSync(
        'oyudent-checkout-test',
      );
      addTearDown(() => drafts.deleteSync(recursive: true));
      var acceptPrint = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      const printer = MethodChannel('oyudent/printing');
      messenger.setMockMethodCallHandler(printer, (call) async => acceptPrint);
      addTearDown(() => messenger.setMockMethodCallHandler(printer, null));
      final stock = [
        for (var i = 0; i < 12; i++)
          {
            'product_id': 'p',
            'product_name': 'Ceramic Disc',
            'variant_id': 'variant-$i',
            'barcode': 'SCAN-$i-REF',
            'warehouse_id': 'w-$i',
            'warehouse_name': 'Warehouse $i',
            'unit_price': 100,
            'quantity': i == 1 ? 1 : 0,
            'in_invoice_id': i == 1
                ? 'receipt-1'
                : '00000000-0000-0000-0000-000000000000',
          },
        {
          'product_id': 'different-id',
          'product_name': 'Ceramic Disc',
          'variant_id': 'other',
          'warehouse_id': 'w-1',
          'quantity': 0,
          'in_invoice_id': '00000000-0000-0000-0000-000000000000',
        },
      ];
      for (final lot in ['A', 'B']) {
        stock.add({
          ...stock.first,
          'warehouse_id': 'w-annex',
          'warehouse_name': 'Annex',
          'lot_number': lot,
          'expiration_date': '2028-05-01',
          'quantity': 1,
          'id': 'stock-$lot',
          'batch_number': lot,
          'in_invoice_id': 'receipt-AB',
        });
      }
      Future<http.Response> respond(http.Request r) async {
        final path = r.url.path.replaceFirst('/admin/api/v1', '');
        if (path.startsWith('/pos/')) return http.Response('', 404);
        if (r.method == 'POST' && path == '/order/') {
          posted.add(jsonDecode(r.body));
          return http.Response(
            jsonEncode({
              'status': 'success',
              'data': {
                'id': posted.last['requestId'],
                'invoiceNumber': posted.last['invoiceNumber'],
              },
            }),
            200,
          );
        }
        final data = switch (path) {
          '/company/ref' => [
            {'id': 'c', 'name': 'Customer', 'isTakeLoan': true},
          ],
          '/company/list' => [
            {'id': 'other', 'contact_phone_number': '11111111'},
            {
              'id': 'c',
              'contact_phone_number': '',
              'contactPhoneNumber': '99000001',
            },
          ],
          '/branch/ref' => [
            {'id': 'b', 'name': 'Test branch'},
          ],
          '/ref-data/PRODUCT_CATEGORY' ||
          '/product/list' ||
          '/order/list' => [],
          '/order/get-available-stocks' => stock,
          _ => throw StateError(path),
        };
        return http.Response(jsonEncode({'data': data}), 200);
      }

      await http.runWithClient(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: PosShell(
              draftDirectory: drafts,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
              initialToken: 'fixture',
              accountId: 'checkout-test-fixture',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 бараа'), findsOneWidget);
        expect(find.text('Ceramic Disc'), findsNWidgets(2));
        expect(find.text('Үлдэгдэл: 3'), findsOneWidget);
        expect(find.text('12 хувилбар · 13 агуулах'), findsOneWidget);
        await tester.tap(find.text('Ceramic Disc').first);
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(TextFormField)),
          'SCAN-0-REF',
        );
        await tester.pumpAndSettle();
        // A line for each lot and one for the zero-stock warehouse.
        expect(
          find.byWidgetPredicate((w) => w is Text && w.data == 'SCAN-0-REF'),
          findsNWidgets(3),
        );
        expect(find.textContaining('Дуусах: 2028-05-01'), findsNWidgets(2));
        await tester.tap(find.text('Үлдэгдэлтэй'));
        await tester.pumpAndSettle();
        expect(find.text('Warehouse 0'), findsNothing);
        expect(find.text('Annex'), findsNWidgets(2));
        await tester.tap(find.text('Үлдэгдэлтэй'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Warehouse 0'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.add_circle_outline));
        await tester.pumpAndSettle();

        await tester.tap(find.text('НӨАТ-тай ₮110'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'НӨАТ-тай нэгж үнэ (₮)'),
          '1000.01',
        );
        await tester.tap(find.text('Хэрэглэх'));
        await tester.pumpAndSettle();
        expect(find.text('НӨАТ-тай ₮1 000.01'), findsOneWidget);
        expect(find.text('₮2 000.02'), findsWidgets);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Мөрийн тэмдэглэл'),
          'Шалгасан',
        );
        await tester.tap(find.text('Дуусах хугацаа: Оруулах'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Савлагаан дээрх лот дугаар'),
          '007-A/4',
        );
        final expiry = find.widgetWithText(TextField, 'Савлагаан дээрх огноо');
        await tester.enterText(expiry, '2027-02-29');
        await tester.tap(find.text('Хэрэглэх'));
        await tester.pump();
        expect(find.textContaining('Зөв огноо оруулна уу'), findsOneWidget);
        await tester.enterText(expiry, '2028-4');
        await tester.tap(find.text('Хэрэглэх'));
        await tester.pumpAndSettle();
        expect(find.text('Дуусах хугацаа: 2028-04'), findsOneWidget);
        final savedDraft = jsonDecode(
          Directory('${drafts.path}/drafts')
              .listSync()
              .whereType<File>()
              .single
              .readAsStringSync(),
        );
        expect(savedDraft['lines'].single['lotOverride'], '007-A/4');
        await tester.tap(find.text('Лот дугаар: 007-A/4'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Савлагаан дээрх лот дугаар'),
          'DISCARD',
        );
        await tester.tap(find.text('Болих'));
        await tester.pumpAndSettle();
        expect(find.text('Лот дугаар: 007-A/4'), findsOneWidget);
        expect(savedDraft['lines'].single['expiry'], '2028-04');
        final search = find.widgetWithText(
          TextField,
          'Барааны нэр, код эсвэл баркод',
        );
        await tester.enterText(search, 'SCAN-0-REF');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ceramic Disc').first);
        await tester.pumpAndSettle();
        expect(find.text('Annex'), findsNWidgets(2));
        await tester.tap(find.textContaining('Лот: B ·'));
        await tester.pumpAndSettle();
        await tester.enterText(search, 'SCAN-1-REF');
        await tester.pumpAndSettle();
        expect(find.text('1 бараа'), findsOneWidget);
        await tester.tap(find.text('Ceramic Disc').first);
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.text('Зээлээр борлуулах', skipOffstage: false),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Зээлээр борлуулах'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Хэрэглэх'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Зээл • 3 сар'), findsOneWidget);
        await tester.ensureVisible(find.text('Баримт шалгах'));
        await tester.tap(find.text('Баримт шалгах'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.bySemanticsLabel(
            RegExp(
              r'^Test branch\n[^\n]+\nХудалдан авагч: Customer\nУтас: 99000001$',
            ),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ChoiceChip>(
                find.widgetWithText(ChoiceChip, '½ A4 · Дээд тал'),
              )
              .selected,
          isTrue,
        );
        expect(posted, isEmpty);
        await tester.tap(find.text('Сагс руу буцах'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Баримт шалгах'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        Future<void> printAndWait(String label) async {
          await tester.tap(find.text('Хэвлээд хадгалах'));
          for (var i = 0; i < 150; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 30));
            if (find.textContaining(label).evaluate().isNotEmpty) return;
          }
          fail('Expected print result: $label');
        }

        await printAndWait('Хэвлэхийг цуцаллаа.');
        expect(posted, isEmpty);
        acceptPrint = true;
        await printAndWait('Захиалга хадгалагдлаа');
        expect(posted, isEmpty);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('sync-all')));
        await tester.pumpAndSettle();
        expect(posted, isEmpty);
        await tester.tap(find.byKey(const ValueKey('sync-all-confirm')));
        await tester.pumpAndSettle();
        expect(posted, hasLength(1));
        expect(
          posted.single['invoiceNumber'],
          '${DateTime.now().toUtc().add(const Duration(hours: 8)).year}-001/001/01',
        );
        expect(
          posted.single['requestId'],
          isA<String>().having((v) => v.length, 'UUID length', 36),
        );
        expect(posted.single['isLoan'], true);
        expect(posted.single['loanMonths'], 3);
        expect(
          posted.single['loanStart'],
          matches(RegExp(r'^20\d\d-\d\d-\d\d$')),
        );
        final items = posted.single['items'] as List;
        expect(items, hasLength(3));
        expect(items.first['grossUnitPrice'], 1000.01);
        expect(items.first['netUnitPrice'], closeTo(1000.01 / 1.1, 0.000001));
        expect(items.first['tax'], 181.82);
        expect(posted.single['total'], 2220.02);
        expect(
          items.first['note'],
          'Шалгасан\n[Падааны лот: 007-A/4]\n[Падааны дуусах огноо: 2028-04]',
        );
        // Keep an unedited lot on reprint even when order details omit it.
        expect(items[1]['note'], '[Падааны лот: B]');
        expect(items.last['note'], '');
        expect(items[1], containsPair('variantId', 'variant-0'));
        expect(items[1], containsPair('warehouseId', 'w-annex'));
        expect(items[1], containsPair('inInvoiceId', 'receipt-AB'));
        // One receipt holds both lots, so only the stock ID tells them apart.
        expect(items[1], containsPair('stockId', 'stock-B'));
        expect(items.first, isNot(contains('stockId')));
        expect(items.first, containsPair('productId', 'p'));
        expect(items.first, containsPair('variantId', 'variant-0'));
        expect(items.first, containsPair('warehouseId', 'w-0'));
        expect(items.first, containsPair('inInvoiceId', ''));
        expect(items.first, containsPair('quantity', 2));
        expect(items.last, containsPair('inInvoiceId', 'receipt-1'));
        expect(items.last, containsPair('warehouseId', 'w-1'));
      }, () => MockClient(respond));
    },
  );
  testWidgets(
    'A dispatched order can be reprinted and cancellation requires confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final writes = <Map<String, dynamic>>[];
      final order = <String, dynamic>{
        'id': 'out',
        'status_code': 'ORDER_STATUS_SHIPPING',
        'invoice_number': 'OUT-01',
        'company_name': 'Customer',
        'company_id': 'c',
        'branch_id': 'b',
        'total': 110,
        'tax': 10,
      };
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: ZarlagaInvoicePage(
                  apiToken: 'fixture',
                  branches: [
                    {'id': 'b', 'name': 'Centech', 'company_name': 'Oyudent'},
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Захиалга харах'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.textContaining('Лот: 007-A/4'), findsOneWidget);
          expect(find.textContaining('Дуусах: 2028-04'), findsOneWidget);
          await tester.tap(find.text('Хаах'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Хэвлэх / PDF'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text('PDF хадгалах'), findsOneWidget);
          expect(
            find.bySemanticsLabel(
              RegExp(
                r'^Centech\n[^\n]*\nХудалдан авагч: Customer\nУтас: 99000002$',
              ),
            ),
            findsOneWidget,
          );
          await tester.tap(find.text('Хаах'));
          await tester.pumpAndSettle();
          order['company_id'] = 'buyer-without-phone';
          await tester.tap(find.text('Хэвлэх / PDF'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.text('Худалдан авагчийн утас оруулах'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Худалдан авагчийн утас'),
            '99000003',
          );
          await tester.tap(find.text('Хэрэглэх'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.text('A5 · Хөндлөн'));
          await tester.pump();
          expect(
            find.bySemanticsLabel(RegExp(r'Утас: 99000003$')),
            findsOneWidget,
          );
          await tester.tap(find.text('Хаах'));
          await tester.pumpAndSettle();
          order.addAll({
            'is_vat': false,
            'tax': 0,
            'company_id': 'c',
            'company_register_number': '7771001',
            'no_vat_bank_account_number': '500777000',
            'invoice_date': '2026-12-08',
          });
          await tester.tap(find.text('Хэвлэх / PDF'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text('Тооцооны хуудас'), findsOneWidget);
          expect(
            find.bySemanticsLabel(
              RegExp(
                r'^Тооцооны хуудас № OUT-01\nОгноо: 2026-12-08\nХудалдан авагч: Customer\nРегистрийн №: 7771001\nУтас: 99000002$',
              ),
            ),
            findsOneWidget,
          );
          await tester.tap(find.text('Хаах'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Хүргэлт цуцлах'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.text('Буцах'));
          await tester.pumpAndSettle();
          expect(writes, isEmpty);
          await tester.tap(find.text('Хүргэлт цуцлах'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.text('Тийм, цуцлах'));
          await tester.pumpAndSettle();
          expect(writes, [
            {'id': 'out', 'statusCode': 'ORDER_STATUS_CANCELLED'},
          ]);
          expect(find.text('Хүргэлт цуцлах'), findsNothing);
        },
        () => MockClient((request) async {
          final path = request.url.path.split('/v1/').last;
          if (path == 'order/change-status' && request.method == 'POST') {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            writes.add(payload);
            order['status_code'] = payload['statusCode'];
            return http.Response('{"status":"success"}', 200);
          }
          final data = switch (path) {
            'company/list' => [
              {'id': 'c', 'contact_phone_number': '99000002'},
            ],
            'order/list' => [order],
            'order/detail/out' => {
              ...order,
              'items': [
                {
                  'product_name': 'Disc',
                  'lot_no': 'OLD',
                  'expiration_date': '2025-01-01',
                  'note': 'Staff note\n[Падааны лот: 007-A/4]\n[Падааны дуусах огноо: 2028-04]',
                  'unit_price': 110,
                  'quantity': 1,
                  'tax': 10,
                },
              ],
            },
            _ => throw StateError(path),
          };
          return http.Response.bytes(
            utf8.encode(jsonEncode({'data': data})),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
    },
  );
  testWidgets(
    'A returned order accepts a positive quantity for a zero-stock warehouse variant',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1500, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final order = {
        'id': 'old',
        'branch_id': 'b',
        'company_id': 'c',
        'status_code': 'ORDER_STATUS_RETURNED',
        'invoice_number': 'original',
        'items': [],
        'total': 0,
        'tax': 0,
        'is_vat': false,
      };
      final posted = <Map<String, dynamic>>[];
      Future<http.Response> respond(http.Request r) async {
        final path = r.url.path.replaceFirst('/admin/api/v1', '');
        if (r.method == 'POST' && path == '/order/') {
          posted.add(jsonDecode(r.body));
          return http.Response('{"status":"success"}', 200);
        }
        final data = switch (path) {
          '/order/list' => [order],
          '/order/detail/old' => order,
          '/order/get-available-stocks' => [
            for (final location in ['w', 'other'])
              {
                'product_id': 'p',
                'variant_id': 'v',
                'warehouse_id': location,
                'warehouse_name': 'Warehouse $location',
                'barcode': 'RETURN-BARCODE',
                'branch_id': 'b',
                'product_name': 'Replacement',
                'quantity': 0,
                'unit_price': 25,
                'in_invoice_id': '00000000-0000-0000-0000-000000000000',
              },
          ],
          _ => throw StateError(path),
        };
        return http.Response(jsonEncode({'data': data}), 200);
      }

      await http.runWithClient(() async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: ZarlagaInvoicePage(apiToken: 'fixture')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Буцаагдсан захиалгыг засах'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Бараа нэмэх'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Replacement'), findsOneWidget);
        expect(find.text('1 хувилбар · 2 агуулах'), findsOneWidget);
        await tester.tap(find.text('Replacement'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('RETURN-BARCODE'), findsNWidgets(2));
        await tester.tap(find.text('Warehouse w'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Дуусах хугацаа: Оруулах'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.enterText(
          find.widgetWithText(TextField, 'Савлагаан дээрх огноо'),
          '2028-02-29',
        );
        await tester.tap(find.text('Хэрэглэх'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Дуусах хугацаа: 2028-02-29'), findsOneWidget);
        final qty = find.widgetWithText(TextFormField, 'Тоо хэмжээ');
        await tester.enterText(qty, '0');
        await tester.tap(find.text('Өөрчлөлт хадгалах'));
        await tester.pump();
        expect(posted, isEmpty);
        await tester.enterText(qty, '4');
        await tester.tap(find.text('Өөрчлөлт хадгалах'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(posted.single['id'], 'old');
        final item = posted.single['items'].single;
        expect(item['quantity'], 4);
        expect(item['note'], '[Падааны дуусах огноо: 2028-02-29]');
        expect(item['inInvoiceId'], '');
        expect(item['warehouseId'], 'w');
        expect(posted.single['total'], 100);
      }, () => MockClient(respond));
    },
  );
}
