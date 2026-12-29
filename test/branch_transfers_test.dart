import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

typedef Row = Map<String, dynamic>;
const branches = [
  {'id': 'o', 'name': 'Oyudent'},
  {'id': 'c', 'name': 'Centech'},
  {'id': 'x', 'name': 'Other'},
];
const outgoing = {
  'id': 'move-1',
  'invoice_number': 'INV-7',
  'branch_id': 'o',
  'company_name': 'Centech',
  'status_code': 'ORDER_STATUS_SHIPPING',
  'updated_at': '2026-08-20T10:50:00Z',
  'company_phone': 'secret-phone',
};
const incoming = {
  'id': 'move-2',
  'invoice_number': 'INV-8',
  'branch_id': 'c',
  'company_name': 'Оюудент ХХК',
  'status_code': 'ORDER_STATUS_DELIVERED',
};
const base = {'product_id': 'p', 'warehouse_id': 'w', 'variant_id': 'v'};
const movement = {
  ...base,
  'branch_id': 'o',
  'order_id': 'move-1',
  'quantity': '1',
  'direction_code': 'VARIANT_STOCK_TXN_DIRECTION_OUT',
};

class _Api extends OyudentApi {
  _Api() : super('private-token');
  final calls = <Uri>[];
  bool deny = false, ambiguous = false, legacy = false;
  @override
  Future<Row> get(
    String path, {
    String stage = '',
    Duration limit = Duration.zero,
  }) async {
    final url = Uri.parse(path);
    calls.add(url);
    final q = url.queryParameters;
    if (deny) throw const OyudentApiException(403, 'No access');
    switch (url.path) {
      case '/order/list':
        return {
          'items': [
            outgoing,
            incoming,
            {
              ...outgoing,
              'id': 'cash',
              'invoice_number': 'NOT-A-TRANSFER',
              'company_name': 'Centech Dentist',
            },
            {
              ...incoming,
              'id': 'other',
              'invoice_number': 'UNRELATED',
              'company_name': 'Other',
            },
          ],
        };
      case '/order/internal-transfer/list':
        if (legacy) throw const OyudentApiException(404, 'Old API');
        return {
          'items': [
            {
              'id': 'line-1',
              'order_id': 'move-1',
              'branch_id': 'o',
              'product_id': 'p',
              'warehouse_id': 'w',
              'product_variant_id': 'v',
              'product_name': 'Composite',
              'barcode': 'NOT-A-LOT',
              'quantity': '2.5',
            },
            {
              'id': 'line-2',
              'order_id': 'move-2',
              'branch_id': 'c',
              'product_name': 'Scan tips',
              'batch_number': 'original',
              'note': 'secret-note\n[Падааны лот: S-42]\n[Падааны дуусах огноо: 2029-03]',
              'quantity': '1',
            },
            {
              'id': 'bad',
              'order_id': 'move-1',
              'branch_id': 'c',
              'product_name': 'Wrong branch',
            },
            {
              'id': 'bad2',
              'order_id': 'cash',
              'branch_id': 'o',
              'product_name': 'Wrong order',
            },
          ],
        };
      case '/in-invoice/stock-txn/list':
        return {
          'items': [
            {...movement, 'in_invoice_id': 'r1'},
            {...movement, 'in_invoice_id': 'r2', 'moved_qty': '-1.5'},
            {
              ...movement,
              'in_invoice_id': 'r3',
              'direction_code': 'VARIANT_STOCK_TXN_DIRECTION_OPENING',
            },
            {...movement, 'in_invoice_id': 'r4', 'branch_id': 'c'},
            {...movement, 'in_invoice_id': 'r5', 'order_id': 'ignored'},
            {...movement, 'in_invoice_id': 'r6', 'warehouse_id': 'abc'},
          ],
        };
      case '/in-invoice/stock-detail/list':
        final id = q['in_invoice_id'];
        return {
          'items': [
            {
              ...base,
              'in_invoice_id': id,
              'branch_id': 'o',
              'batch_number': 'LOT-$id',
            },
            {
              ...base,
              'in_invoice_id': id,
              'branch_id': 'c',
              'batch_number': 'wrong-branch',
            },
            if (ambiguous)
              {
                ...base,
                'in_invoice_id': id,
                'branch_id': 'o',
                'batch_number': 'other-lot',
              },
          ],
        };
      case '/order/detail/move-1':
        return {
          'data': {
            ...outgoing,
            'items': [
              {
                'product_name': 'Implant',
                'lot_number': 'GI-09',
                'quantity': '1',
              },
              {'product_name': 'Cap', 'lot_number': 'GI-10', 'quantity': '2'},
            ],
          },
        };
      default:
        throw StateError(url.path);
    }
  }
}

void main() {
  late Directory dir;
  late _Api api;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pos-transfer-');
    api = _Api();
  });
  tearDown(() => dir.deleteSync(recursive: true));
  Future<void> show(
    WidgetTester tester, {
    bool offline = false,
    String account = 'cashier',
    String branch = 'o',
    double width = 1300,
  }) async {
    tester.view.physicalSize = Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BranchTransfersPage(
            api: offline ? null : api,
            branchId: branch,
            accountId: account,
            branches: branches,
            directory: dir,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    final found = find.byKey(ValueKey(key));
    await t.ensureVisible(found);
    await t.tap(found);
    await t.pumpAndSettle();
  }

  testWidgets(
    'Both directions use exact server labels, delivery statuses and authorized lines',
    (t) async {
      await show(t);
      expect(find.text('Oyudent → Centech'), findsOneWidget);
      expect(find.text('Centech → Oyudent'), findsOneWidget);
      expect(find.text('Хүргэлтэд гарсан'), findsOneWidget);
      expect(find.text('Хүргэгдсэн'), findsOneWidget);
      expect(find.text('Composite'), findsOneWidget);
      expect(find.text('Scan tips'), findsOneWidget);
      expect(find.textContaining('S-42'), findsOneWidget);
      expect(find.textContaining('2029-03'), findsOneWidget);
      expect(find.textContaining('Wrong'), findsNothing);
      expect(find.text('NOT-A-TRANSFER'), findsNothing);
      expect(find.text('UNRELATED'), findsNothing);
      expect(api.calls.where((u) => u.path.contains('in-invoice')), isEmpty);
      expect(
        api.calls.any(
          (u) => u.queryParameters['entity_b_name'] == 'Оюудент ХХК',
        ),
        isTrue,
      );
      await tap(t, 'transfers-out');
      expect(find.text('Scan tips'), findsNothing);
      await tap(t, 'transfers-in');
      expect(find.text('Composite'), findsNothing);
      await tap(t, 'transfers-');
      await t.enterText(find.byKey(const ValueKey('transfers-search')), 's-42');
      await t.pumpAndSettle();
      expect(find.text('INV-8'), findsOneWidget);
      expect(find.text('INV-7'), findsNothing);
      final content = dir
          .listSync(recursive: true)
          .whereType<File>()
          .single
          .readAsStringSync();
      for (final secret in ['secret-note', 'secret-phone', 'private-token']) {
        expect(content, isNot(contains(secret)));
      }
    },
  );
  testWidgets(
    'Only matching outbound lot movements survive restart and account/branch switches',
    (t) async {
      await show(t, width: 360);
      await tap(t, 'transfer-move-1');
      expect(find.textContaining('LOT-r1, LOT-r2'), findsOneWidget);
      expect(find.textContaining('NOT-A-LOT'), findsNothing);
      final tx = api.calls
          .where((u) => u.path.endsWith('stock-txn/list'))
          .single;
      expect(tx.queryParameters['order_id'], 'move-1');
      expect(tx.queryParameters['branch_id'], 'o');
      expect(
        api.calls.where((u) => u.path.endsWith('stock-detail/list')).length,
        2,
      );
      await tap(t, 'transfers-refresh');
      expect(find.textContaining('LOT-r1, LOT-r2'), findsOneWidget);
      final count = api.calls.length;
      await t.pumpWidget(const SizedBox.shrink());
      await show(t, offline: true);
      expect(find.textContaining('LOT-r1, LOT-r2'), findsOneWidget);
      await show(t, offline: true, account: 'other');
      expect(find.text('Composite'), findsNothing);
      await show(t, offline: true, branch: 'c');
      expect(find.text('Composite'), findsNothing);
      expect(api.calls.length, count);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Status filters follow the order rather than the stock transaction',
    (t) async {
      await show(t);
      await tap(t, 'transfers-status');
      await t.tap(find.text('Хүргэгдсэн').last);
      await t.pumpAndSettle();
      expect(find.text('INV-7'), findsNothing);
      expect(find.text('INV-8'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Unresolved duplicate batches stay unknown and access denial clears saved data',
    (t) async {
      api.ambiguous = true;
      await show(t);
      await tap(t, 'transfer-move-1');
      expect(find.textContaining('LOT-r1'), findsNothing);
      expect(find.textContaining('other-lot'), findsNothing);
      api.deny = true;
      await tap(t, 'transfers-refresh');
      expect(find.text('Composite'), findsNothing);
      await show(t, offline: true);
      expect(find.text('INV-7'), findsNothing);
    },
  );

  testWidgets(
    'Old order servers open product details on demand with a visible lot per line',
    (t) async {
      api.legacy = true;
      await show(t);
      expect(
        api.calls.where((u) => u.path.startsWith('/order/detail/')),
        isEmpty,
      );
      await tap(t, 'transfer-move-1');
      expect(find.textContaining('GI-09'), findsOneWidget);
      expect(find.textContaining('GI-10'), findsOneWidget);
      expect(api.calls.where((u) => u.path.contains('in-invoice')), isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
