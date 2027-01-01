import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_unlock.dart';
import 'package:oyudent_pos/services/sale_queue.dart';

typedef Row = Map<String, dynamic>;

void main() {
  testWidgets(
    'Get from backend preserves the cart. Windows offline checkout and restart, cached invoices, sync twice',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 720);
      addTearDown(t.view.reset);
      final directory = Directory.systemTemp.createTempSync('sales-roundtrip-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File(
        '${directory.path}/sale-queue/${base64Url.encode(utf8.encode(jsonEncode(["u", "b"])))}.json',
      );
      final queue = SaleQueue(file, 'u', 'b');
      final nextYear = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 8))
          .year;
      final orders = <Row>[
        {
          'id': 'saved',
          'branch_id': 'b',
          'invoice_number': '$nextYear-001/001/20',
          'company_name': 'Saved customer',
          'status_code': 'ORDER_STATUS_PENDING',
          'total': 110,
        },
      ];
      bool connected = true, newStock = false;
      final calls = <String>[];
      final posts = <Row>[];
      int qty = 4;
      Row stock(String name, int quantity) => {
        'branch_id': 'b',
        'product_id': name,
        'variant_id': 'v-$name',
        'in_invoice_id': 'in-$name',
        'warehouse_id': 'w',
        'product_name': name,
        'unit_price': 100,
        'quantity': quantity,
      };
      MockClient client() => MockClient((r) async {
        final path = r.url.path.replaceFirst('/admin/api/v1', '');
        if (r.url.host == 'api.github.com') return http.Response('', 404);
        calls.add('${r.method} $path');
        if (!connected) throw const SocketException('unplugged');
        expect(r.headers['Authorization'], 'Bearer token');
        if (path == '/pos/register' || path == '/pos/invoice-number')
          return http.Response('{}', 404);
        if (r.method == 'POST') {
          expect(path, '/order/');
          final row = jsonDecode(utf8.decode(r.bodyBytes)) as Row;
          posts.add(row);
          expect(row['items'].single['productId'], 'Disc');
          expect(row['items'].single['quantity'], 1);
          expect(row['invoiceNumber'], '$nextYear-001/001/21');
          expect(row['receipt'], null);
          qty--;
          orders.insert(0, {
            'id': row['requestId'],
            'invoice_number': row['invoiceNumber'],
            'branch_id': 'b',
            'company_id': 'c',
            'company_name': 'Customer',
            'total': row['total'],
            'status_code': 'ORDER_STATUS_PENDING',
          });
          return http.Response(jsonEncode({'data': orders.first}), 200);
        }
        final data = switch (path) {
          '/company/ref' => [
            {'id': 'c', 'name': 'Customer', 'contact_phone_number': '12345678'},
          ],
          '/branch/ref' => [
            {'id': 'b', 'name': 'Branch One'},
          ],
          '/product/list' || '/ref-data/PRODUCT_CATEGORY' => [],
          '/order/list' => orders,
          '/order/get-available-stocks' => [
            if (newStock) stock('New supply', 20),
            stock('Disc', qty),
          ],
          _ => throw StateError(path),
        };
        return http.Response(jsonEncode({'data': data}), 200);
      });
      const channel = MethodChannel('test/sale-offline-grant');
      final messenger = t.binding.defaultBinaryMessenger;
      final clock = DateTime.now().toUtc();
      String? scope;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'enroll') {
          scope = call.arguments;
          return Uint8List.fromList([6, 3, 2]);
        }
        return [clock.millisecondsSinceEpoch, scope];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final unlock = LoanUnlock.testing(directory, channel, () => clock);
      Future<void> open({bool local = false, String account = 'u'}) async {
        final grant = local ? await unlock.open() : null;
        if (local) expect(grant, isNotNull);
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              key: UniqueKey(),
              accountId: account,
              initialToken: local ? '' : 'token',
              draftDirectory: directory,
              offlineGrant: grant,
              loanAccess: grant?.access,
              reportClock: () => DateTime.utc(2026, 12, 20, 1),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> press(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Future<void> sync() async {
        await press(find.byKey(const ValueKey('sync-all')));
        await press(find.byKey(const ValueKey('sync-all-confirm')));
        expect(find.text('Синк дууслаа'), findsOneWidget);
        await press(find.text('Хаах'));
      }

      await http.runWithClient(() async {
        await open();
        await press(find.text('Disc'));
        await press(find.text('НӨАТ-тай ₮110'));
        await t.enterText(
          find.widgetWithText(TextFormField, 'НӨАТ-тай нэгж үнэ (₮)'),
          '1160',
        );
        await t.enterText(
          find.widgetWithText(TextFormField, 'НӨАТ-гүй нэгж үнэ (₮)'),
          '795.25',
        );
        await press(find.text('Хэрэглэх'));
        newStock = true;
        await press(find.byKey(const ValueKey('sales-download')));
        await t.pump(const Duration(seconds: 6));
        await t.pumpAndSettle();
        expect(find.text('New supply'), findsOneWidget);
        expect(find.text('1 ш'), findsWidgets);
        expect(posts, isEmpty);
        expect(await unlock.enrollRegister('u', LoanAccess({}), ['b']), isTrue);
        connected = false;
        calls.clear();
        await open(local: true);
        expect(find.text('Ноорог сэргээх'), findsOneWidget);
        await press(find.text('Ноорог сэргээх'));
        expect(find.text('Зээл'), findsNothing);
        expect(find.text('1 ш'), findsWidgets);
        expect(find.text('НӨАТ-тай ₮1 160'), findsOneWidget);
        await press(find.text('НӨАТ-гүй'));
        expect(find.text('НӨАТ-гүй ₮795.25'), findsOneWidget);
        await t.tap(find.text('Баримт шалгах'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.tap(find.byKey(const ValueKey('sale-save-offline')));
        for (var i = 0; i < 150 && !file.existsSync(); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await t.pump(const Duration(milliseconds: 30));
        }
        await t.pumpAndSettle();
        expect(queue.read().single['sent'], false);
        final saved = queue.read().single['body'];
        expect(saved['isVat'], isFalse);
        expect(saved['tax'], 0);
        expect(saved['total'], 795.25);
        expect(saved['items'].single['grossUnitPrice'], 795.25);
        expect(saved['items'].single['netUnitPrice'], 795.25);
        expect(
          queue.read().single['body']['items'].single['productId'],
          'Disc',
        );
        expect(find.text('Үлдэгдэл: 3'), findsOneWidget);
        await open(local: true);
        expect(find.text('Үлдэгдэл: 3'), findsOneWidget);
        await press(find.text('Зарлага'));
        expect(find.textContaining('Синк хүлээж байна'), findsOneWidget);
        expect(find.text('$nextYear-001/001/20'), findsOneWidget);
        await t.tap(find.text('Хэвлэх / PDF').first);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('PDF хадгалах'), findsOneWidget);
        await press(find.text('Хаах'));
        expect(calls, isEmpty);
        await open(account: 'someone_else');
        expect(find.text('Disc'), findsNothing);
        await open();
        expect(find.text('Disc'), findsOneWidget);
        expect(queue.read(), hasLength(1));
        expect(posts, isEmpty);
        connected = true;
        await press(find.byKey(const ValueKey('sales-download')));
        expect(find.text('Үлдэгдэл: 3'), findsOneWidget);
        expect(posts, isEmpty);
        await sync();
        expect(queue.read(), isEmpty);
        expect(posts, hasLength(1));
        expect(posts.single['total'], 795.25);
        expect(find.text('Үлдэгдэл: 3'), findsOneWidget);
        await sync();
        expect(posts, hasLength(1));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
      }, client);
    },
  );
}
