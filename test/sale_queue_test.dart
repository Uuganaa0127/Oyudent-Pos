import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';
import 'package:oyudent_pos/services/sale_queue.dart';

typedef _Row = Map<String, dynamic>;

_Row _sale([int serial = 1]) => {
  'requestId': '00000000-0000-4000-8000-00000000000$serial',
  'id': '',
  'invoiceNumber': '2026-001/001/0$serial',
  'branchId': 'branch',
  'companyId': 'buyer',
  'isVat': true,
  'total': 220,
  'tax': 20,
  'items': [
    {
      'productId': 'ceramic',
      'variantId': 'A2',
      'warehouseId': 'warehouse',
      'inInvoiceId': 'lot-A',
      'quantity': 2,
      'netUnitPrice': 100,
      'grossUnitPrice': 110,
    },
  ],
};

_Row _detail(_Row sale) => {
  'id': sale['requestId'],
  'invoice_number': sale['invoiceNumber'],
  'branch_id': sale['branchId'],
  'company_id': sale['companyId'],
  'items': sale['items'],
  'total': sale['total'],
};

class _Backend extends OyudentApi {
  _Backend([super.token = 'fixture-token']);
  final writes = <_Row>[];
  final reads = <String>[];
  final orders = <String, _Row>{};
  String? fault, refusedNumber;
  Completer<void>? block;
  bool active = true;

  @override
  Future<_Row> orderDetails(String id) async {
    reads.add(id);
    if (fault == 'lookup') throw const SocketException('offline');
    if (fault == 'logout') active = false;
    return orders[id] ?? (throw const OyudentApiException(404, 'missing'));
  }

  @override
  Future<_Row> post(String path, _Row payload) async {
    writes.add({'path': path, 'body': payload});
    await block?.future;
    if (refusedNumber == payload['invoiceNumber'])
      throw const OyudentApiException(409, 'Сонгосон лот өөрчлөгдсөн');
    if (fault == 'reject') throw const OyudentApiException(422, 'invalid');
    if (fault == 'offline') throw const SocketException('offline');
    final row = _detail(payload);
    orders[row['id']] = row;
    if (fault == 'lost') throw const SocketException('lost reply');
    return {
      'data': {
        'id': fault == 'id' ? 'different' : row['id'],
        if (fault == 'branch') 'branch_id': 'foreign',
        if (fault != 'missingNumber')
          'invoiceNumber': fault == 'renumbered'
              ? 'NEW'
              : row['invoice_number'],
      },
    };
  }
}

void main() {
  late File file;
  late Directory directory;
  late _Backend api;
  SaleQueue queue() => SaleQueue(file, 'staff', 'branch');
  const receipt = {'seller': 'shop', 'buyer': 'Эмнэлэг', 'title': 'Зарлага'};
  Future<void> sync({List<_Row> orders = const [], String? conflict}) =>
      queue().sync(
        api,
        orders: orders,
        active: () => api.active,
        sameOrder: (sale, row) =>
            sale['total'] == row['total'] &&
            sale['branchId'] == row['branch_id'] &&
            sale['companyId'] == row['company_id'] &&
            jsonEncode(sale['items']) == jsonEncode(row['items']),
        checkStock: (_) => conflict,
      );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('oyudent-sales-');
    file = File('${directory.path}/orders/queue.json');
    api = _Backend();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'A delayed upload keeps the printed date and the original queue body',
    () async {
      final body = _sale()..['invoiceDate'] = '2026-11-20 09:15';
      queue().enqueue(body, receipt);
      await sync();
      expect(api.writes.single['body']['invoiceDate'], '2026-11-20T09:15');
      expect(queue().read().single['body'], body);
    },
  );

  test(
    'A lost response is confirmed once from actual Go detail fields',
    () async {
      final body = _sale();
      body['items'][0]['note'] = 'A2\n[Падааны лот: B-10]';
      final id = body['requestId'] as String;
      queue().enqueue(body, receipt);
      api.fault = 'lost';
      await sync();
      expect(queue().read().single['sent'], false);
      final line = {
        'product_id': 'ceramic',
        'variant_id': 'A2',
        'warehouse_id': 'warehouse',
        'quantity': 2.0,
        'unit_price': 110.0,
        'note': body['items'][0]['note'],
      };
      final detail = api.orders[id] = {
        ..._detail(body),
        'items': [line],
      };
      await queue().sync(
        api,
        orders: [
          {'id': id, 'total_gross': 123},
        ],
        sameOrder: SaleQueue.samePrintedOrder,
        checkStock: (_) => fail('Already committed'),
      );
      expect(api.writes, hasLength(1));
      expect(queue().read().single['sent'], true);
      for (final change in [
        {'in_invoice_id': 'lot-B'},
        {'note': 'Different'},
        {'unit_price': 105},
        {'quantity': 1},
        {'warehouse_id': 'foreign'},
      ]) {
        expect(
          SaleQueue.samePrintedOrder(body, {
            ...detail,
            'items': [
              {...line, ...change},
            ],
          }),
          isFalse,
        );
      }
      expect(
        SaleQueue.samePrintedOrder({...body}..remove('requestId'), detail),
        isFalse,
      );
      expect(
        SaleQueue.samePrintedOrder(body, {
          ...detail,
          'id': _sale(2)['requestId'],
        }),
        isFalse,
      );
      expect(
        SaleQueue.samePrintedOrder(body, {...detail, 'total': 230}),
        isFalse,
      );
      final ambiguous = {
        ...body,
        'items': [
          body['items'][0],
          {...body['items'][0], 'inInvoiceId': 'lot-B'},
        ],
      };
      expect(
        SaleQueue.samePrintedOrder(ambiguous, {
          ...detail,
          'items': [line, line],
        }),
        isFalse,
      );
    },
  );

  test(
    'A second open retains the printed receipt and original request, once',
    () {
      expect(queue().read(), isEmpty);
      final body = _sale();
      queue().enqueue(body, receipt);
      body['items'][0]['quantity'] = 100;
      queue().enqueue(_sale(), {});
      expect(queue().read().single, containsPair('body', _sale()));
      expect(queue().read().single, containsPair('receipt', receipt));
      expect(queue().read().single['sent'], isFalse);
      expect(api.writes, isEmpty);
      expect(() => queue().enqueue(body, receipt), throwsFormatException);
      expect(
        () => queue().enqueue({
          ..._sale(2),
          'invoiceNumber': _sale()['invoiceNumber'],
        }, receipt),
        throwsFormatException,
      );
      expect(
        () => SaleQueue(file, 'other', 'branch').read(),
        throwsFormatException,
      );
      expect(
        () => SaleQueue(file, 'staff', 'other').read(),
        throwsFormatException,
      );
      expect(queue().read(), hasLength(1));
    },
  );

  test('Malformed, wrong-branch and non-create requests are blocked', () async {
    for (final patch in [
      {'requestId': ''},
      {'requestId': 'invalid'},
      {'id': 'editing-an-existing-sale'},
      {'branchId': 'other'},
      {'companyId': ' '},
      {'items': []},
      {'invoiceNumber': ''},
      {
        'items': [
          {..._sale()['items'][0], 'quantity': -1},
        ],
      },
    ]) {
      expect(
        () => queue().enqueue({..._sale(), ...patch}, receipt),
        throwsFormatException,
      );
    }
    queue().enqueue(_sale(), receipt);
    file.writeAsStringSync('{"version":1');
    expect(() => queue().enqueue(_sale(2), receipt), throwsFormatException);
    await expectLater(sync(), throwsFormatException);
    expect(file.readAsStringSync(), '{"version":1');
    expect(api.writes, isEmpty);
  });

  test(
    'Only manual sync posts, sent rows survive stale downloads until verified',
    () async {
      queue().enqueue(_sale(), receipt);
      queue().reconcile([_detail(_sale(2))]);
      expect(queue().read(), hasLength(1));
      await sync();
      await sync();
      expect(api.writes, [
        {'path': '/order/', 'body': _sale()},
      ]);
      expect(queue().read().single['sent'], isTrue);
      expect(file.readAsStringSync(), isNot(contains(api.token)));
      final saved = _detail(_sale());
      for (final invalid in <List<_Row>>[
        [],
        [
          {...saved, 'id': 'other'},
        ],
        [
          {...saved, 'branch_id': 'foreign'},
        ],
        [
          {...saved, 'invoice_number': 'other'},
        ],
        [saved, saved],
      ]) {
        queue().reconcile(invalid);
        expect(queue().read(), hasLength(1));
      }
      queue().reconcile([saved]);
      expect(queue().read(), isEmpty);
    },
  );

  for (final fault in ['lost', 'id', 'missingNumber', 'branch']) {
    test(
      'Ambiguous $fault reply reads by UUID despite stale order list and never resends',
      () async {
        queue().enqueue(_sale(), receipt);
        api.fault = fault;
        await sync();
        final pending = queue().read().single;
        expect(pending['sent'], isFalse);
        expect(pending['attempted'], isTrue);
        expect(pending['issue'], isNotEmpty);
        api.fault = 'lookup';
        await sync();
        expect(queue().read().single['sent'], isFalse);
        api.fault = null;
        await sync(conflict: 'stock already consumed');
        expect(queue().read().single['sent'], isTrue);
        expect(api.writes, hasLength(1));
        expect(api.reads, List.filled(2, _sale()['requestId']));
      },
    );
  }

  test(
    'Only a confirmed absence retries the original request ID and body',
    () async {
      queue().enqueue(_sale(), receipt);
      api.fault = 'offline';
      await sync();
      api.fault = 'lookup';
      await sync();
      expect(api.writes, hasLength(1));
      expect(queue().read().single['sent'], isFalse);
      api.fault = null;
      await sync();
      expect(api.reads, hasLength(2));
      expect(api.writes, hasLength(2));
      expect(api.writes.first, api.writes.last);
      expect(queue().read().single['sent'], isTrue);
    },
  );

  test(
    'An incomplete acknowledgment prevents a retry after a stale 404',
    () async {
      queue().enqueue(_sale(), receipt);
      api.fault = 'missingNumber';
      await sync();
      api.orders.clear();
      await sync();
      expect(api.writes, hasLength(1));
      expect(queue().read().single['sent'], isFalse);
      expect(queue().read().single['issue'], isNotEmpty);
    },
  );

  test(
    'An observed server order is never recreated from stale snapshots',
    () async {
      queue().enqueue(_sale(), receipt);
      await sync(orders: [_detail(_sale())]);
      expect(queue().read().single['sent'], isFalse);
      await sync();
      expect(queue().read().single['sent'], isFalse);
      expect(api.writes, isEmpty);
      expect(api.reads, hasLength(2));
    },
  );

  test('Matching server ID requires a matching payload, never overwrites a conflict', () async {
    queue().enqueue(_sale(), receipt);
    final existing = _detail(_sale());
    for (final patch in [
      {'id': 'foreign'},
      {'total': 999},
      {'branch_id': 'other'},
    ]) {
      api.orders[existing['id']] = {...existing, ...patch};
      await sync(orders: [existing]);
      final row = queue().read().single;
      expect(row['sent'], isFalse);
      expect(row['issue'], isNotEmpty);
    }
    api.orders[existing['id']] = existing;
    await sync(orders: [existing]);
    expect(queue().read().single['sent'], isTrue);
    expect(api.writes, isEmpty);
  });

  test(
    'Duplicates, cross-branch number collisions and stock issues stay queued',
    () async {
      queue().enqueue(_sale(), receipt);
      queue().enqueue(_sale(2), receipt);
      queue().enqueue(_sale(3), receipt);
      final existing = _detail(_sale());
      await sync(
        orders: [
          existing,
          existing,
          {
            ..._detail(_sale(2)),
            'id': 'a-different-sale',
            'branch_id': 'other',
          },
        ],
      );
      final rows = queue().read();
      expect(api.writes.single['body'], _sale(3));
      expect(rows[0]['issue'], isNotEmpty);
      expect(rows[1]['issue'], contains('давхцсан'));
      api.orders[existing['id']] = existing;
      await sync(conflict: 'Insufficient stock');
      expect(queue().read()[1]['issue'], 'Insufficient stock');
      expect(api.writes, hasLength(1));
    },
  );

  test('A refused lot is held for review and later sales still sync', () async {
    queue().enqueue(_sale(), receipt);
    queue().enqueue(_sale(2), receipt);
    api.refusedNumber = _sale()['invoiceNumber'];
    await sync();
    var rows = queue().read();
    expect(rows.first['sent'], isFalse);
    expect(rows.first['attempted'], isFalse);
    expect(rows.first['issue'], contains('Сонгосон лот өөрчлөгдсөн'));
    expect(rows.last['sent'], isTrue);
    api.refusedNumber = null;
    await sync();
    rows = queue().read();
    expect(rows.every((r) => r['sent'] == true), isTrue);
    expect(api.writes, hasLength(3));
  });

  test(
    'Rejected order remains visible, corrected server data can be retried',
    () async {
      queue().enqueue(_sale(), receipt);
      api.fault = 'reject';
      await sync();
      expect(queue().read().single['issue'], contains('422'));
      expect(queue().read().single['sent'], isFalse);
      api.fault = 'renumbered';
      await sync();
      final row = queue().read().single;
      expect(row['sent'], isTrue);
      expect(row['serverNumber'], 'NEW');
      expect(row['issue'], contains('NEW'));
      expect(row['body'], _sale());
    },
  );

  test(
    'A durable intent and lock protect the queue throughout an in-flight POST',
    () async {
      queue().enqueue(_sale(), receipt);
      api.block = Completer<void>();
      final first = sync();
      expect(queue().read().single['attempted'], isTrue);
      await expectLater(sync(), throwsFormatException);
      expect(() => queue().enqueue(_sale(2), receipt), throwsFormatException);
      expect(() => queue().reconcile([]), throwsFormatException);
      api.block!.complete();
      await first;
      expect(api.writes, hasLength(1));
      queue().enqueue(_sale(2), receipt);
      expect(queue().read(), hasLength(2));
    },
  );

  test(
    'Logged-out sessions never post, including logout during recovery',
    () async {
      queue().enqueue(_sale(), receipt, attempted: true);
      api = _Backend('');
      await expectLater(sync(), throwsFormatException);
      api = _Backend()..fault = 'logout';
      await sync();
      expect(api.reads, hasLength(1));
      expect(api.writes, isEmpty);
      expect(queue().read().single['sent'], isFalse);
    },
  );
}
