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

void main() {
  testWidgets(
    'Incoming invoices separate NEG-STOCK from suppliers by prefix even at zero, across refresh, branch, denial and offline restart',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 820);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-signed-incoming-');
      addTearDown(() => dir.deleteSync(recursive: true));
      const channel = MethodChannel('test/register-receipts');
      final messenger = t.binding.defaultBinaryMessenger;
      final clock = DateTime.now().toUtc();
      String? scope;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'enroll') {
          scope = call.arguments;
          return Uint8List.fromList([9, 4, 3]);
        }
        return [clock.millisecondsSinceEpoch, scope];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final unlock = LoanUnlock.testing(dir, channel, () => clock);
      final access = LoanAccess({
        'perms': ['GET_API_V1_IN_INVOICE_LIST'],
      });
      final calls = <String>[];
      int balance = -3;
      bool denied = false;
      Future<http.Response> respond(http.Request request) async {
        final path = request.url.path.replaceFirst('/admin/api/v1', '');
        final branch = request.url.queryParameters['branch_id'] ?? '';
        calls.add('${request.method} $path');
        if (request.url.host == 'api.github.com' || path.startsWith('/pos/'))
          return http.Response('{}', 404);
        if (path == '/in-invoice/list') {
          if (denied) return http.Response('{}', 403);
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'purchase',
                  'branch_id': branch,
                  'invoice_number': 'Supplier-$branch',
                  'total_quantity': '50',
                  'product_line_count': 1,
                },
                {
                  'id': 'system',
                  'branch_id': branch,
                  'invoice_number': 'NEG-STOCK-$branch',
                  'invoice_date': '0001-01-01',
                  'created_at': '2026-12-08T12:00:00Z',
                  'total_quantity': '0',
                },
                {
                  'id': 'zero',
                  'branch_id': branch,
                  'invoice_number': 'NEG-STOCK-Zero-$branch',
                },
                {
                  'id': 'foreign',
                  'branch_id': 'outside',
                  'invoice_number': 'NEG-STOCK-FOREIGN',
                },
              ],
              'total': 4,
              'page': 0,
              'total_pages': 1,
            }),
            200,
          );
        }
        final data = switch (path) {
          '/company/ref' => [
            {'id': 'buyer', 'name': 'Buyer'},
          ],
          '/branch/ref' => [
            {'id': 'a', 'name': 'Alpha'},
            {'id': 'b', 'name': 'Beta'},
          ],
          '/order/get-available-stocks' => [
            for (final id in ['purchase', 'system', 'zero'])
              {
                'product_id': id,
                'product_name': 'SKU-$id',
                'warehouse_id': 'w',
                'warehouse_name': 'Central',
                'branch_id': branch,
                'variant_id': 'v-$id',
                'in_invoice_id': id,
                'quantity': id == 'system'
                    ? '$balance'
                    : id == 'zero'
                    ? '0'
                    : '-7',
                'unit_price': '50',
                'batch_number': 'LOT-$id',
              },
          ],
          '/order/list' ||
          '/ref-data/PRODUCT_CATEGORY' ||
          '/product/list' => [],
          _ => throw StateError(path),
        };
        return http.Response(jsonEncode({'data': data}), 200);
      }

      Finder key(String value) => find.byKey(ValueKey(value));
      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder.first);
        await t.tap(finder.first);
        await t.pumpAndSettle();
      }

      Future<void> open({bool local = false}) async {
        final grant = local ? await unlock.open() : null;
        if (local) expect(grant!.includeIncoming, true);
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              key: UniqueKey(),
              accountId: 'cashier',
              draftDirectory: dir,
              initialToken: local ? '' : 'fixture',
              loanAccess: grant?.access ?? access,
              verifiedProfile: !local,
              offlineGrant: grant,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await http.runWithClient(() async {
        await open();
        expect(calls, isNot(contains('GET /in-invoice/list')));
        await tap(find.text('Орлогын падаан'));
        expect(find.text('Supplier-a'), findsOneWidget);
        expect(find.text('-7'), findsOneWidget);
        expect(find.text('NEG-STOCK-a'), findsNothing);
        await tap(key('negative-invoices'));
        expect(find.text('NEG-STOCK-a'), findsOneWidget);
        expect(find.text('NEG-STOCK-Zero-a'), findsOneWidget);
        expect(find.text('-3'), findsOneWidget);
        expect(find.text('NEG-STOCK-FOREIGN'), findsNothing);
        expect(find.text('Supplier-a'), findsNothing);
        await tap(find.text('Зөвхөн хасахтай'));
        expect(find.text('NEG-STOCK-Zero-a'), findsNothing);
        await tap(find.text('Зөвхөн хасахтай'));
        await t.enterText(key('incoming-search'), 'LOT-system');
        await t.pumpAndSettle();
        expect(find.text('NEG-STOCK-Zero-a'), findsNothing);
        await tap(find.text('NEG-STOCK-a'));
        expect(find.textContaining('LOT-system'), findsWidgets);
        expect(find.textContaining('2026-12-08'), findsWidgets);
        await tap(find.text('Хаах'));
        balance = -1;
        await tap(key('incoming-refresh'));
        expect(find.text('-1'), findsOneWidget);
        expect(calls.where((p) => p == 'GET /in-invoice/list'), hasLength(2));
        await tap(key('menu-branch'));
        await tap(key('branch-option-b'));
        expect(find.text('Supplier-b'), findsOneWidget);
        await tap(key('negative-invoices'));
        expect(find.text('NEG-STOCK-b'), findsOneWidget);
        expect(find.text('NEG-STOCK-a'), findsNothing);
        denied = true;
        await tap(key('incoming-refresh'));
        expect(find.text('NEG-STOCK-b'), findsNothing);
        expect(find.textContaining('харах эрх'), findsOneWidget);
        expect(calls.every((s) => s.startsWith('GET ')), isTrue);
        expect(await unlock.enrollRegister('cashier', access, ['a']), true);
        calls.clear();
        await open(local: true);
        await tap(find.text('Орлогын падаан'));
        await tap(key('negative-invoices'));
        expect(find.text('NEG-STOCK-a'), findsOneWidget);
        expect(find.text('-1'), findsOneWidget);
        expect(key('incoming-refresh'), findsNothing);
        t.view.physicalSize = const Size(440, 730);
        await t.pumpAndSettle();
        expect(find.text('NEG-STOCK-a'), findsOneWidget);
        expect(t.takeException(), isNull);
        expect(calls, isEmpty);
        await t.pumpWidget(const SizedBox.shrink());
      }, () => MockClient(respond));
    },
  );
}
