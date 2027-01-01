import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/invoice_cache.dart';

void main() {
  late Directory dir;
  late File file;
  late InvoiceCache cache;
  final summary = <String, dynamic>{
    'id': 'one',
    'branch_id': 'a',
    'company_id': 'clinic',
    'invoice_number': '123',
    'total_gross': 1100,
    'updated_at': '2026-12-07',
  };
  final detail = <String, dynamic>{
    ...summary,
    'items': [
      {'product_name': 'Composite', 'quantity': 1, 'unit_price': 1100},
    ],
  };
  setUp(() {
    dir = Directory.systemTemp.createTempSync('oyudent-invoice-cache-');
    file = File('${dir.path}/invoice-cache/account.json');
    cache = InvoiceCache(file, 'cashier', 'a');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('Background cache validates and scrubs before publishing and old results cannot win', () async {
    final rows = List.generate(
      3000,
      (i) => {
        ...summary,
        'id': 'invoice-$i',
        'name': 'Шүдний эмнэлэг $i',
        'note': 'x' * 100,
        'user': {'access_token': 'credential'},
      },
    );
    await cache.saveResponsive(rows, active: () => true);
    expect(file.lengthSync(), greaterThan(512 * 1024));
    final saved = await cache.readResponsive();
    expect(saved, hasLength(3000));
    expect(saved.last['name'], rows.last['name']);
    expect(saved.last['user'], isEmpty);
    final older = cache.saveResponsive(rows, active: () => true);
    cache.save([summary]);
    await older;
    expect(cache.read(), [summary]);
    var current = true;
    final cancelled = cache.saveResponsive(rows, active: () => current);
    current = false;
    await cancelled;
    expect(cache.read(), [summary]);
    expect(file.parent.listSync(), hasLength(1));
    await expectLater(
      cache.saveResponsive([...rows, rows.last], active: () => true),
      throwsFormatException,
    );
    expect(cache.read(), [summary]);
  });

  test(
    'rejects cross-branch, cross-account, duplicate and incomplete records',
    () {
      expect(cache.exists, isFalse);
      expect(cache.read(), isEmpty);
      cache.save([summary]);
      expect(cache.exists, isTrue);
      expect(cache.updatedAt, isNotNull);
      expect(InvoiceCache(file, 'other', 'a').read, throwsFormatException);
      expect(
        InvoiceCache(file, 'cashier', 'other').read,
        throwsFormatException,
      );
      for (final row in [
        summary,
        {...summary, 'branch_id': 'other'},
        {...summary, 'id': ''},
        {...summary, 'id': 'b', 'anything': Object()},
      ]) {
        expect(() => cache.save([summary, row]), throwsA(anything));
        expect(cache.read(), [summary]);
      }
      cache.save([]);
      expect(cache.read(), isEmpty);
      file.writeAsStringSync('{"orders":[');
      expect(cache.read, throwsFormatException);
    },
  );

  test('credentials in expanded metadata are not cached', () {
    cache.save([
      {
        ...summary,
        'user': {
          'access_token': 'credential',
          'passwordHash': 'credential',
          'name': 'seller',
        },
      },
    ]);
    expect(file.readAsStringSync(), isNot(contains('credential')));
    expect(cache.read().single['user'], {'name': 'seller'});
  });

  test('cached lines belong only to a matching invoice revision', () {
    cache.save([summary]);
    expect(cache.readDetail(summary), isNull);
    expect(cache.readDetail(detail), detail);
    cache.saveDetail(summary, detail);
    expect(InvoiceCache(file, 'cashier', 'a').readDetail(summary), detail);
    expect(InvoiceCache(file, 'other', 'a').readDetail(summary), isNull);
    expect(cache.readDetail({...summary, 'total_gross': 99}), isNull);
    expect(cache.readDetail({...summary, 'updated_at': '2026-12-08'}), isNull);
    for (final row in [
      {...detail, 'id': 'wrong'},
      {...detail, 'branch_id': 'other'},
      {...detail, 'items': []},
      {
        ...detail,
        'items': ['broken'],
      },
    ]) {
      expect(() => cache.saveDetail(summary, row), throwsFormatException);
      expect(cache.readDetail(summary), detail);
    }
  });

  test('confirmed local receipt preserves the exact lot and prices once, only by matching ID and invoice', () {
    final entry = <String, dynamic>{
      'sent': true,
      'serverNumber': '123',
      'body': {
        'requestId': 'one',
        'branchId': 'a',
        'companyId': 'clinic',
        'invoiceNumber': 'first-print',
        'total': 1100,
        'tax': 100,
        'isVat': true,
        'items': [
          {
            'quantity': 2,
            'netUnitPrice': 500,
            'grossUnitPrice': 550,
            'tax': 100,
          },
        ],
      },
      'receipt': {
        'buyer': 'Clinic',
        'phone': '99110000',
        'lines': [
          {
            'name': 'Composite',
            'lot': '00001',
            'expiry': '2028-06',
            'category_code': 'A',
            'category_name': 'Resin',
            'shelf_label': 'R-02',
          },
        ],
      },
    };
    cache.save([summary]);
    cache.saveReceipts(
      [summary],
      [
        {...entry, 'sent': false},
      ],
    );
    expect(cache.readDetail(summary), isNull);
    cache.saveReceipts([summary, summary], [entry]);
    expect(cache.readDetail(summary), isNull);
    for (final mismatch in [
      {...summary, 'id': 'other'},
      {...summary, 'company_id': 'other'},
      {...summary, 'invoice_number': '124'},
      {...summary, 'total_gross': 1200},
    ]) {
      cache.saveReceipts([mismatch], [entry]);
      expect(cache.readDetail(mismatch), isNull);
    }
    cache.saveReceipts([summary], [entry]);
    cache.saveReceipts([summary], [entry]);
    final saved = cache.readDetail(summary)!;
    expect(saved['invoice_number'], '123');
    expect(saved['company_contact_phone_number'], '99110000');
    expect(saved['items'], hasLength(1));
    final item = saved['items'].single;
    expect(item['lot_number'], '00001');
    expect(item['category_code'], 'A');
    expect(item['category_name'], 'Resin');
    expect(item['shelf_label'], 'R-02');
    expect(item['unit_price'], 550);
    expect(item['net_unit_price'], 500);
    expect(item['quantity'], 2);
    expect(item['tax'], 100);
    expect(item['expiration_date'], '2028-06');
  });
}
