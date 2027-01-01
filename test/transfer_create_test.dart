import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

typedef Row = Map<String, dynamic>;

const _branches = [
  {'id': 'o', 'name': 'Oyudent'},
  {'id': 'c', 'name': 'Centech LLC'},
];

class _Api extends OyudentApi {
  _Api() : super('test');
  final writes = <Row>[];
  final orders = <Row>[];
  int remaining = 3;
  bool lost = false;
  String branch = 'o';
  String buyer = 'Сэнтех ХХК';
  String batch = 'LOT-03';

  @override
  Future<Row> get(
    String path, {
    String stage = '',
    Duration limit = Duration.zero,
  }) async {
    final uri = Uri.parse(path);
    switch (uri.path) {
      case '/order/list':
        return {'items': orders};
      case '/branch/ref':
        return {'data': _branches};
      case '/company/ref':
        return {
          'data': [
            {'id': 'wrong', 'name': 'Centech Dentist'},
            {'id': 'billing-co', 'name': buyer},
          ],
        };
      case '/order/get-available-stocks':
        expect(uri.queryParameters['branch_id'], branch);
        expect(uri.queryParameters['only_received'], '1');
        final row = {
          'branch_id': branch,
          'stock_id': 'stock',
          'product_id': 'p',
          'variant_id': 'variant',
          'product_name': 'Instrument',
          'warehouse_id': 'warehouse',
          'warehouse_name': 'Oimon',
          'unit_price': '250.00',
          'in_invoice_id': 'receipt',
          'batch_number': batch,
          'quantity': remaining,
          'expiration_date': '2099-04-01T00:00:00Z',
        };
        return {
          'data': [
            row,
            {
              ...row,
              'stock_id': 'other',
              'branch_id': branch == 'c' ? 'o' : 'c',
              'product_name': 'Other branch',
            },
            {
              ...row,
              'stock_id': 'old',
              'expiration_date': '2002-04-01',
              'product_name': 'Expired',
            },
            {
              ...row,
              'stock_id': 'virtual',
              'in_invoice_id': '',
              'product_name': 'Virtual',
            },
            {
              ...row,
              'stock_id': 'absent',
              'quantity': 0,
              'product_name': 'Missing',
            },
          ],
        };
      default:
        throw StateError(path);
    }
  }

  @override
  Future<Row> post(String path, Row body) async {
    expect(path, '/order/');
    writes.add(body);
    if (orders.isEmpty) {
      orders.add({
        'id': body['requestId'],
        'invoice_number': 'TR-001',
        'branch_id': branch,
        'company_id': body['companyId'],
        'company_name': buyer,
        'status_code': 'ORDER_STATUS_PENDING',
        'items': [
          {
            'product_name': 'Instrument',
            'quantity': 2,
            'note': (body['items'] as List).single['note'],
          },
        ],
      });
    }
    if (lost) {
      lost = false;
      throw const SocketException('connection lost');
    }
    return {
      'data': {'id': body['requestId'], 'invoiceNumber': 'TR-001'},
    };
  }
}

void main() {
  late Directory dir;
  late _Api api;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('transfer-create');
    api = _Api();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Finder key(String key) => find.byKey(ValueKey('transfer-$key'));

  Future<void> tap(WidgetTester t, String name) async {
    await t.ensureVisible(key(name));
    await t.tap(key(name));
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t, {bool offline = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1152, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BranchTransfersPage(
            api: offline ? null : api,
            accountId: 'cashier',
            branchId: api.branch,
            branches: _branches,
            directory: dir,
            mongolian: false,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> fill(WidgetTester t) async {
    await open(t);
    await tap(t, 'create');
    expect(
      find.text(
        api.branch == 'o' ? 'Oyudent → Centech LLC' : 'Centech LLC → Oyudent',
      ),
      findsOneWidget,
    );
    await tap(t, 'add');
    for (final label in ['Other branch', 'Expired', 'Virtual', 'Missing']) {
      expect(find.text(label), findsNothing);
    }
    await t.tap(find.text('Instrument'));
    await t.pumpAndSettle();
    await t.enterText(key('units-stock'), '2');
    await t.pump();
  }

  testWidgets(
    'Creates only a pending transfer with the selected stock, expiry and destination',
    (t) async {
      await fill(t);
      await tap(t, 'submit');
      expect(api.writes, isEmpty);
      expect(find.textContaining('LOT-03 · 2099-04-01 × 2'), findsOneWidget);
      await tap(t, 'confirm');
      final body = api.writes.single;
      expect(body['requestId'], isNotEmpty);
      expect(body['branchId'], 'o');
      expect(body['companyId'], 'billing-co');
      expect(body['isLoan'], false);
      expect(body['total'], 500);
      final line = (body['items'] as List).single as Map;
      expect(line['stockId'], 'stock');
      expect(line['warehouseId'], 'warehouse');
      expect(line['inInvoiceId'], 'receipt');
      expect(line['batchNumber'], 'LOT-03');
      expect(line['expirationDate'], '2099-04-01');
      expect(line['quantity'], 2);
      expect(find.text('TR-001'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.textContaining('LOT-03'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Reverse route bills Oyudent only and keeps the chosen transfer price',
    (t) async {
      api.branch = 'c';
      api.buyer = 'Оюудент ХХК';
      await fill(t);
      await t.enterText(key('price-stock'), '11.50');
      await tap(t, 'submit');
      await tap(t, 'confirm');
      expect(api.writes.single['branchId'], 'c');
      expect(api.writes.single['total'], 23);
      expect(find.text('Centech LLC → Oyudent'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Checks each quantity on entry and revalidates the lot after confirmation',
    (t) async {
      await fill(t);
      await t.enterText(key('units-stock'), '4');
      await tap(t, 'submit');
      expect(find.text('Check quantity.'), findsOneWidget);
      await t.enterText(key('units-stock'), '1');
      await tap(t, 'submit');
      api.batch = 'OTHER';
      await tap(t, 'confirm');
      expect(find.textContaining('stock changed.'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'An interrupted save keeps a single immutable request for retry',
    (t) async {
      await fill(t);
      await tap(t, 'submit');
      api.lost = true;
      await tap(t, 'confirm');
      expect(find.text('Retry'), findsOneWidget);
      expect(t.widget<TextFormField>(key('units-stock')).enabled, isFalse);
      await tap(t, 'submit');
      expect(api.writes, hasLength(2));
      expect(api.writes[0], equals(api.writes[1]));
      expect(api.orders, hasLength(1));
      expect(find.text('TR-001'), findsOneWidget);
    },
  );

  testWidgets('An unrelated customer cannot be billed for an internal move', (
    t,
  ) async {
    api.buyer = 'Oyudent Clinic';
    await open(t);
    await tap(t, 'create');
    expect(key('add'), findsNothing);
    expect(find.textContaining('No matching customer'), findsOneWidget);
    expect(api.writes, isEmpty);
  });

  testWidgets('Cannot create a transfer from the offline snapshot', (t) async {
    await open(t, offline: true);
    expect(key('create'), findsNothing);
    expect(api.writes, isEmpty);
  });
}
