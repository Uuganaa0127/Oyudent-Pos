import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/incoming_invoices.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

typedef _Row = Map<String, dynamic>;

class _Backend extends OyudentApi {
  _Backend(this.response) : super('fixture');
  final FutureOr<_Row> response;
  final requests = <String>[];

  @override
  Future<_Row> get(
    String path, {
    String stage = '',
    Duration limit = Duration.zero,
  }) async {
    requests.add(path);
    return response;
  }

  @override
  Future<_Row> post(String path, _Row payload) => fail('Unexpected write');
}

_Row _invoice(String id, String number, {String branch = 'b'}) => {
  'id': id,
  'invoice_number': number,
  'branch_id': branch,
  'invoice_date': '2026-12-26',
  'created_at': '2026-12-27T12:00:00Z',
  'warehouses': 'Oimon',
  'products_summary_text': 'Циркон · 98 mm',
  'product_line_count': 1,
  'total_quantity': '0.000',
  'products_summary': '[{"unit_cost":"private"}]',
  'total_net_amount': 'private',
  'access_token': 'private',
  'created_by': 'private',
};

void main() {
  late Directory dir;
  late File file;
  late IncomingInvoices cache;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('incoming-pos-');
    file = File('${dir.path}/invoices/scope.json');
    cache = IncomingInvoices(file, 'cashier', 'b');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<IncomingSnapshot?> refresh(_Row payload) =>
      cache.refresh(_Backend(payload), active: () => true);

  test('Go headers use distinct IDs and classify internal invoices by prefix alone', () async {
    expect(await cache.read(), isNull);
    const key = '77AE407A-F211-45B5-884A-BA0F63508DF3';
    final api = _Backend({
      'items': [
        {
          ..._invoice(key, '  neg-Stock-123  '),
          'invoice_date': '0001-01-01T00:00:00Z',
        },
        {..._invoice('real', 'SUP-NEG-STOCK-12'), 'total_quantity': '-2.5'},
        _invoice('real-2', 'SUP-NEG-STOCK-12'),
        _invoice('foreign', 'NEG-STOCK-B', branch: 'other'),
      ],
      'total': 4,
      'page': 0,
      'size': 20,
      'total_pages': 1,
    });
    final data = (await cache.refresh(api, active: () => true))!;
    expect(api.requests, [
      '/in-invoice/list?branch_id=b&no_paginate=1&sort=-created_at,-id',
    ]);
    expect(data.negative.single.id, key.toLowerCase());
    expect(data.negative.single.number, 'neg-Stock-123');
    expect(data.negative.single.quantity, 0);
    expect(data.negative.single.date, '2026-12-27T12:00:00Z');
    expect(data.suppliers.map((r) => r.id), ['real', 'real-2']);
    expect(data.suppliers.first.quantity, -2.5);
    expect(data.suppliers.first.date, '2026-12-26');
    expect(data.suppliers.first.lineCount, 1);
    expect(data.suppliers.first.summary, 'Циркон · 98 mm');
    expect(data.invoices.every((r) => r.branch == 'b'), isTrue);
    final offline = (await cache.read())!;
    expect(api.requests, hasLength(1));
    expect(offline.downloaded, data.downloaded);
    expect(offline.negative.single.id, key.toLowerCase());
    expect(offline.suppliers, hasLength(2));
    expect(file.readAsStringSync(), isNot(contains('private')));
    expect(file.readAsStringSync(), isNot(contains('foreign')));
    expect(IncomingInvoice.isNegativeNumber('NEG-STOCK'), isFalse);
    expect(IncomingInvoice.isNegativeNumber('NEG-STOCK-7'), isTrue);
    expect(IncomingInvoice.isNegativeNumber(null), isFalse);
  });

  test(
    'Scope and list validation preserve the last complete snapshot',
    () async {
      final row = _invoice('A', 'A');
      await refresh({
        'data': [row],
      });
      final saved = file.readAsStringSync();
      for (final bad in <_Row>[
        {},
        {'items': null, 'total': 0},
        {
          'items': [_invoice('foreign', 'A', branch: 'other')],
        },
        {
          'items': [
            {...row}..remove('branch_id'),
          ],
        },
        {
          'items': [row],
          'total': 2,
        },
        {
          'items': [row],
          'page': 1,
        },
        {
          'items': [row],
          'total_pages': 2,
        },
        {
          'data': {
            'items': [row],
            'total': 2,
          },
        },
        {
          'items': [row, _invoice('a', 'NEG-STOCK-A')],
        },
        {
          'items': [row, null],
        },
        {
          'items': [_invoice('', 'NEG-STOCK-A')],
        },
        {
          'items': [
            {...row, 'invoice_number': null},
          ],
        },
      ]) {
        await expectLater(refresh(bad), throwsFormatException);
        expect(file.readAsStringSync(), saved);
      }
      for (final code in [401, 403, 503]) {
        final error = OyudentApiException(code, 'unavailable');
        await expectLater(
          cache.refresh(_Backend(Future.error(error)), active: () => true),
          throwsA(same(error)),
        );
        expect(file.readAsStringSync(), saved);
      }
      await expectLater(cache.read(), throwsA(isA<OyudentApiException>()));
      await expectLater(
        IncomingInvoices(file, 'someone', 'b').read(),
        throwsFormatException,
      );
      await expectLater(
        IncomingInvoices(file, 'cashier', 'other').read(),
        throwsFormatException,
      );
      final tampered = jsonDecode(saved);
      tampered['items'][0]['branch_id'] = 'other';
      file.writeAsStringSync(jsonEncode(tampered));
      await expectLater(cache.read(), throwsFormatException);
      expect((await refresh({'items': [], 'total': 0}))!.invoices, isEmpty);
      expect((await cache.read())!.invoices, isEmpty);
    },
  );

  test(
    'A stale response or a locked session cannot overwrite a newer read',
    () async {
      final inactive = _Backend({});
      expect(await cache.refresh(inactive, active: () => false), isNull);
      expect(inactive.requests, isEmpty);
      final later = Completer<_Row>();
      final old = cache.refresh(_Backend(later.future), active: () => true);
      await IncomingInvoices(file, 'cashier', 'b').refresh(
        _Backend({
          'data': {
            'items': [_invoice('new', 'NEG-STOCK-1')],
            'total': 1,
          },
        }),
        active: () => true,
      );
      later.complete({
        'items': [_invoice('old', 'A')],
      });
      expect(await old, isNull);
      var active = true;
      final stale = cache.refresh(
        _Backend({'items': []}),
        active: () => active,
      );
      active = false;
      expect(await stale, isNull);
      expect((await cache.read())!.negative.single.id, 'new');
      expect(file.parent.listSync(), hasLength(1));
    },
  );

  test(
    'A full Go no_paginate response with multiple nominal pages works offline',
    () async {
      final rows = [
        for (int i = 0; i < 2500; i++)
          _invoice(
            '77ae407a-f211-45b5-884a-${i.toString().padLeft(12, '0')}',
            i.isEven ? 'NEG-STOCK-$i' : 'SUP-$i',
          ),
      ];
      final full = await refresh({
        'items': rows,
        'total': 2500,
        'page': 0,
        'size': 20,
        'total_pages': 125,
      });
      expect(full!.negative, hasLength(1250));
      expect(file.lengthSync(), greaterThan(512 * 1024));
      final copy = await cache.read();
      expect(copy!.suppliers, hasLength(1250));
      expect(copy.suppliers.last.number, 'SUP-2499');
    },
  );
}
