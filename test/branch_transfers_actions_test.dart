import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

typedef Row = Map<String, dynamic>;
const line = {
  'id': 'item-1',
  'product_id': 'p',
  'variant_id': 'v',
  'warehouse_id': 'w',
  'product_name': 'Filler',
  'lot_number': 'ABC',
  'quantity': 3,
  'unit_price': 100,
};

class _TransferApi extends OyudentApi {
  _TransferApi() : super('test-token');
  String status = 'ORDER_STATUS_SHIPPING';
  bool refused = false,
      stale = false,
      timeout = false,
      foreign = false,
      split = false;
  String? deadline = '2020-04-03';
  // Set for servers that keep goods in transit until they are counted.
  String state = '';
  String? received, receivedLot;
  bool loseReply = false;
  Row get transfer => {
    'state': state,
    'to_branch_id': 'c',
    'shipped_by_name': 'Sam',
    'shipped_at': '2020-04-02T10:00:00Z',
    'received_at': received == null ? null : '2020-04-03T10:00:00Z',
    'received_by_name': received == null ? '' : 'Bat',
    'receiver': received == null ? '' : 'Ari',
    'lines': [
      {
        'id': 'lot-line',
        'product_id': 'p',
        'variant_id': 'v',
        'product_name': 'Filler',
        'batch_number': 'ABC',
        'sent': '3',
        'received': received,
        'received_batch_number': receivedLot ?? '',
      },
    ],
  };
  final writes = <(String, Row)>[];
  Row get doc => {
    'id': 'order-1',
    'invoice_number': 'INV-1',
    'branch_id': 'o',
    'company_id': 'buyer',
    'company_name': 'Centech',
    'branch_name': 'Oyudent',
    'status_code': status,
    'created_at': '2020-04-02',
    'created_by_name': 'Ariun',
    'invoice_date': '2020-04-02',
    'due_date': '2020-04-02',
    'total': 300,
    'delivery_due_date': deadline,
    if (status == 'ORDER_STATUS_SHIPPING') 'shipped_by_name': 'Sam',
    if (state.isNotEmpty) 'transfer_state': state,
    'items': [line],
  };
  @override
  Future<Row> get(
    String path, {
    String stage = '',
    Duration limit = Duration.zero,
  }) async {
    final uri = Uri.parse(path);
    switch (uri.path) {
      case '/order/list':
        return {
          'items': [doc],
        };
      case '/order/detail/order-1':
        return {
          'data': {
            ...doc,
            if (stale) 'note': 'changed',
            if (state.isNotEmpty) 'transfer': transfer,
          },
        };
      case '/in-invoice/list':
        return {
          'items': [
            {
              'invoice_number': 'TR-order-1',
              'id': 'destination',
              'branch_id': foreign ? 'other' : 'c',
              'created_by_name': 'Generated',
            },
          ],
        };
      case '/in-invoice/stock-detail/list':
        return {
          'items': [
            {
              ...line,
              'in_invoice_id': 'destination',
              'branch_id': 'c',
              'lot_number': 'BAD',
              'first_quantity': 2,
              'quantity': 0,
            },
          ],
        };
      case '/in-invoice/stock-txn/list':
        return {
          'items': [
            {
              ...line,
              if (split) 'moved_qty': -1,
              'direction_code': 'VARIANT_STOCK_TXN_DIRECTION_OUT',
              'order_id': 'order-1',
              'branch_id': 'o',
              'created_by_name': 'Issuer',
            },
            if (split)
              {
                ...line,
                'moved_qty': -2,
                'lot_number': 'DEF',
                'direction_code': 'VARIANT_STOCK_TXN_DIRECTION_OUT',
                'order_id': 'order-1',
                'branch_id': 'o',
              },
          ],
        };
      default:
        throw StateError(path);
    }
  }

  @override
  Future<Row> post(String path, Row payload) async {
    writes.add((path, payload));
    if (refused && path.endsWith('/ship'))
      throw const OyudentApiException(409, 'Resin: үлдэгдэл 2, шаардлагатай 3');
    if (timeout) throw const SocketException('no response');
    switch (path) {
      case '/order/change-status':
        status = payload['statusCode'];
      case '/order/order-1/ship':
        status = 'ORDER_STATUS_SHIPPING';
      case '/order/order-1/receive':
        if (received == null) {
          final row = (payload['lines'] as List).single as Map;
          received = '${row['quantity']}';
          if (row['batchNumber'] != 'ABC' && row['batchNumber'] != '')
            receivedLot = row['batchNumber'];
          state = received == '3' && receivedLot == null
              ? 'RECEIVED'
              : 'DIFFERENT';
          status = 'ORDER_STATUS_DELIVERED';
        }
        if (loseReply) {
          loseReply = false;
          throw const SocketException('lost');
        }
        return {'data': transfer};
      case '/order/':
        status = 'ORDER_STATUS_PENDING';
      default:
        throw StateError(path);
    }
    return {};
  }
}

void main() {
  late Directory dir;
  late _TransferApi api;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pos-transfer-test-');
    api = _TransferApi();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Finder key(String name) => find.byKey(ValueKey('transfer-$name'));
  Future<void> tap(WidgetTester t, String name) async {
    final item = key(name);
    await t.ensureVisible(item);
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(item);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.pump();
  }

  Future<void> show(
    WidgetTester t, {
    bool offline = false,
    String branch = 'c',
  }) async {
    t.view.physicalSize = const Size(1000, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BranchTransfersPage(
            api: offline ? null : api,
            accountId: 'account',
            branchId: branch,
            branches: const [
              {'id': 'o', 'name': 'Oyudent'},
              {'id': 'c', 'name': 'Centech'},
            ],
            directory: dir,
            operatorName: 'Cashier',
            mongolian: false,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, 'order-1');
  }

  Future<void> count(WidgetTester t, String qty, String lot) async {
    await tap(t, 'count');
    await t.enterText(key('receiver'), 'Ari');
    await t.enterText(key('count-0'), qty);
    await t.enterText(key('lot-0'), lot);
    await tap(t, 'save-count');
    await tap(t, 'confirm');
  }

  testWidgets(
    'Compare original posting, missing counts, lot and history through offline confirmation',
    (t) async {
      await show(t);
      expect(find.textContaining('Overdue · 2020-04-03'), findsOneWidget);
      expect(find.textContaining('Sent 3 → Received 2'), findsOneWidget);
      expect(find.textContaining('Short 1 · Lot mismatch'), findsOneWidget);
      expect(find.textContaining('Transferred by · Sam'), findsOneWidget);
      expect(find.textContaining('Received by · —'), findsOneWidget);
      expect(
        find.textContaining('Stock out · Filler · 3 · ABC · Issuer'),
        findsOneWidget,
      );
      expect(key('edit'), findsNothing);
      await count(t, '0', '');
      expect(find.textContaining('Missing product 3'), findsOneWidget);
      expect(find.textContaining('Confirmed by · —'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await show(t, offline: true);
      expect(find.textContaining('Missing product 3'), findsOneWidget);
      await count(t, '3', 'ABC');
      expect(find.textContaining('Overdue ·'), findsNothing);
      expect(find.textContaining('Confirmed by · Cashier'), findsOneWidget);
      expect(find.textContaining('Received by · Ari'), findsOneWidget);
      expect(find.textContaining('Counted, unconfirmed'), findsOneWidget);
      expect(find.textContaining('Short 1 · Lot mismatch'), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Financial due date is not a deadline and other branch receipts are ignored',
    (t) async {
      api.deadline = null;
      api.foreign = true;
      await show(t);
      expect(find.textContaining('Overdue'), findsNothing);
      expect(find.textContaining('Delivery deadline · —'), findsOneWidget);
      expect(
        find.textContaining('Original receipt quantities unavailable'),
        findsOneWidget,
      );
      expect(find.textContaining('BAD'), findsNothing);
      await tap(t, 'deadline');
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(find.textContaining('This PC · Deadline'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'Source can edit existing order then prepare and ship only after confirmation',
    (t) async {
      api.status = 'ORDER_STATUS_PROCESSING';
      await show(t, branch: 'o');
      await tap(t, 'edit');
      await t.enterText(find.widgetWithText(TextFormField, 'Тоо хэмжээ'), '4');
      await t.tap(find.text('Өөрчлөлт хадгалах'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(api.writes, isEmpty);
      await tap(t, 'confirm');
      final (path, payload) = api.writes.single;
      expect(path, '/order/');
      expect(payload['id'], 'order-1');
      expect(payload['items'].single['quantity'], 4);
      await tap(t, 'order-1');
      expect(find.textContaining('Edited · Cashier'), findsOneWidget);
      await tap(t, 'advance');
      await tap(t, 'confirm');
      expect(api.writes.last.$1, '/order/change-status');
      expect(api.writes.last.$2, {
        'id': 'order-1',
        'statusCode': 'ORDER_STATUS_PROCESSING',
      });
      await tap(t, 'order-1');
      await tap(t, 'advance');
      expect(api.writes.length, 2);
      await tap(t, 'confirm');
      expect(api.writes.last.$1, '/order/order-1/ship');
      expect(api.writes.length, 3);
      await tap(t, 'order-1');
      expect(key('edit'), findsNothing);
      expect(key('advance'), findsNothing);
      expect(key('count'), findsNothing);
      expect(
        find.textContaining('This PC · Shipped · Cashier'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A short transfer is received on the server once', (t) async {
    api.state = 'IN_TRANSIT';
    await show(t);
    expect(find.textContaining('In transit · Stock is added'), findsOneWidget);
    expect(find.textContaining('Automatic posting'), findsNothing);
    await tap(t, 'count');
    await t.enterText(key('receiver'), 'Ari');
    await t.enterText(key('count-0'), '4');
    await tap(t, 'save-count');
    expect(find.text('More than sent.'), findsOneWidget);
    await t.enterText(key('count-0'), '2');
    await tap(t, 'save-count');
    expect(find.textContaining('Sent 3 → Received 2'), findsOneWidget);
    expect(api.writes, isEmpty);
    await tap(t, 'confirm');
    final (path, body) = api.writes.single;
    expect(path, '/order/order-1/receive');
    expect(body['requestId'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(body['receiver'], 'Ari');
    expect(body['lines'], [
      {'id': 'lot-line', 'quantity': '2', 'batchNumber': ''},
    ]);
    await tap(t, 'order-1');
    expect(find.textContaining('Short 1'), findsOneWidget);
    expect(find.text('Discrepancy'), findsOneWidget);
    expect(find.textContaining('Received by · Ari'), findsOneWidget);
    expect(find.textContaining('Confirmed by · Bat'), findsOneWidget);
    expect(key('count'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('A lost receive reply shows the saved result, not a retry', (
    t,
  ) async {
    api.state = 'IN_TRANSIT';
    api.loseReply = true;
    await show(t);
    await count(t, '3', '');
    expect(find.textContaining('Result unconfirmed'), findsOneWidget);
    expect(api.writes, hasLength(1));
    await tap(t, 'order-1');
    expect(find.text('Received in full'), findsOneWidget);
    expect(key('count'), findsNothing);
  });

  testWidgets('Nothing arrived, so nothing is received', (t) async {
    api.state = 'IN_TRANSIT';
    await show(t);
    await tap(t, 'count');
    await t.enterText(key('receiver'), 'Ari');
    await t.enterText(key('count-0'), '0');
    await tap(t, 'save-count');
    expect(find.textContaining('stays in transit'), findsOneWidget);
    expect(api.writes, isEmpty);
  });

  testWidgets('The sender and an offline till cannot receive', (t) async {
    api.state = 'IN_TRANSIT';
    await show(t, branch: 'o');
    expect(key('count'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await show(t);
    await t.pumpWidget(const SizedBox.shrink());
    await show(t, offline: true);
    expect(key('count'), findsNothing);
    expect(find.textContaining('In transit · Stock is added'), findsOneWidget);
  });

  testWidgets(
    'FIFO splits are counted per issued lot even if dispatch printed a single label',
    (t) async {
      api.split = true;
      await show(t);
      expect(find.textContaining('Printed lot differs'), findsOneWidget);
      expect(find.textContaining('ABC × 1, DEF × 2'), findsOneWidget);
      await tap(t, 'count');
      await t.enterText(key('receiver'), 'Receiver');
      await t.enterText(key('count-0'), '1');
      await t.enterText(key('lot-0'), 'ABC');
      await t.enterText(key('count-1'), '2');
      await t.enterText(key('lot-1'), 'DEF');
      await tap(t, 'save-count');
      await tap(t, 'confirm');
      expect(find.textContaining('Confirmed by · Cashier'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('Cancelled or changed details do not post a transfer', (t) async {
    api.status = 'ORDER_STATUS_PENDING';
    await show(t, branch: 'o');
    await tap(t, 'cancel');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(api.writes, isEmpty);
    await tap(t, 'advance');
    api.stale = true;
    await tap(t, 'confirm');
    expect(api.writes, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('A refused ship shows the balance and leaves no guard', (
    t,
  ) async {
    api.status = 'ORDER_STATUS_PROCESSING';
    api.refused = true;
    await show(t, branch: 'o');
    await tap(t, 'advance');
    await tap(t, 'confirm');
    expect(find.textContaining('үлдэгдэл 2, шаардлагатай 3'), findsOneWidget);
    await tap(t, 'order-1');
    expect(key('recheck'), findsNothing);
    expect(key('advance'), findsOneWidget);
    expect(api.writes, hasLength(1));
  });

  testWidgets('Uncertain ship is never silently retried', (t) async {
    api.status = 'ORDER_STATUS_PROCESSING';
    api.timeout = true;
    await show(t, branch: 'o');
    await tap(t, 'advance');
    await tap(t, 'confirm');
    expect(api.writes.length, 1);
    await tap(t, 'order-1');
    expect(key('advance'), findsNothing);
    await tap(t, 'recheck');
    await tap(t, 'confirm');
    await tap(t, 'order-1');
    expect(key('advance'), findsOneWidget);
    expect(api.writes.length, 1);
    expect(key('confirm'), findsNothing);
  });
}
