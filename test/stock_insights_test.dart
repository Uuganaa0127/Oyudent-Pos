import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

final _instant = DateTime.utc(2026, 12, 31, 16);
const _url = 'https://api.oyudent.com/photos/pack.png';
Map<String, dynamic> _line(
  String lot,
  String date, {
  int quantity = 2,
  String variant = 'v',
}) => {
  'id': 'line-$lot',
  'product_id': 'p',
  'product_name': 'Composite',
  'variant_id': variant,
  'branch_id': 'b',
  'warehouse_id': 'w',
  'in_invoice_id': 'receipt-$lot',
  'warehouse_name': 'Oimon',
  'quantity': quantity,
  'batch_number': lot,
  'expiration_date': date,
  'unit_price': 99,
};

void main() {
  test(
    'Expiry uses Ulaanbaatar business days and inclusive warning windows',
    () {
      final expiry = StockExpiry(_instant);
      int? days(String date) =>
          expiry.days(Product.fromApi(_line('lot', date)));
      expect(days('2026-12-31T23:59:59Z'), -1);
      expect(days('2027-01-01'), 0);
      expect(days('2027-01'), 30);
      expect(days('0001-01-01T00:00:00Z'), isNull);
      expect(days('2027-02-29'), isNull);
      expect(days(''), isNull);
      expect([null, -1, 0, 30, 31, 60, 61, 90, 91].map(StockExpiry.window), [
        null,
        0,
        30,
        30,
        60,
        60,
        90,
        90,
        null,
      ]);
      final item = Product.fromApi(_line('one', '2027-09-01'));
      expect(expiry.days(item, printedDate: '2027-01-02'), 1);
      expect(
        expiry.nearest([
          item,
          Product.fromApi(_line('zero', '2027-01-02', quantity: 0)),
        ]),
        isNull,
      );
    },
  );

  test('FEFO is per variant, skips expired/unknown/reserved and leaves all original choices', () {
    final expiry = StockExpiry(_instant);
    final later = Product.fromApi(_line('B', '2027-02-17'));
    final earlier = Product.fromApi(_line('A', '2027-01-15'));
    final secondVariant = Product.fromApi(
      _line('C', '2027-05-06', variant: 'v2'),
    );
    final rows = [
      later,
      secondVariant,
      earlier,
      Product.fromApi(_line('D', '2026-12-30')),
      Product.fromApi(_line('E', '', quantity: 4)),
      Product.fromApi(_line('F', '2027-01-04', quantity: 0)),
      Product.fromApi(_line('G', '2027-01-05', quantity: -1)),
    ];
    expect(expiry.suggestions(rows), {earlier, secondVariant});
    expect(expiry.suggestions(rows, reserved: {earlier: 2}), {
      later,
      secondVariant,
    });
    expect(rows.map((p) => p.lotNumber), ['B', 'C', 'A', 'D', 'E', 'F', 'G']);
    expect(earlier.quantity, 2);
  });

  test(
    'Product photo uses catalogue list, nested detail and exact variant ID',
    () {
      expect(StockPhotos.url(Product.fromCatalog({'image_path': _url})), _url);
      expect(
        StockPhotos.url(
          Product.fromApi({
            'images': [
              {'imagePath': '/media/first.png'},
            ],
          }),
        ),
        'https://admin.oyudent.com/media/first.png',
      );
      expect(
        StockPhotos.url(
          Product.fromApi({
            'variant_id': 'v',
            'image_path': _url,
            'variants': [
              {'id': 'other', 'imagePath': '/other.png'},
              {'id': 'v', 'imagePath': '/match.png'},
            ],
          }),
        ),
        'https://admin.oyudent.com/match.png',
      );
    },
  );

  test(
    'Photo is cached once and an offline miss never opens a connection',
    () async {
      final dir = Directory.systemTemp.createTempSync('pos-stock-photos-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
      );
      final requests = <Uri>[];
      await http.runWithClient(
        () async {
          Future<List<int>?> load(String url, {bool offline = false}) =>
              StockPhotos.load(url, offline: offline, directory: dir);
          expect(await load(_url, offline: true), isNull);
          expect(await load('https://invalid.example.com/image.jpg'), isNull);
          expect(await load(_url), png);
          expect(await load(_url, offline: true), png);
          expect(await load('$_url?v=2', offline: true), isNull);
          expect(await load(_url), png);
          expect(requests, [Uri.parse(_url)]);
        },
        () => MockClient((r) async {
          expect(r.method, 'GET');
          expect(r.headers.containsKey('Authorization'), isFalse);
          requests.add(r.url);
          return http.Response.bytes(png, 200);
        }),
      );
    },
  );

  testWidgets(
    'Available earliest lot is visible and another lot remains selectable',
    (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-stock-options-');
      addTearDown(() => dir.deleteSync(recursive: true));
      await http.runWithClient(
        () async {
          await t.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'test',
                accountId: 'cashier',
                draftDirectory: dir,
                reportClock: () => _instant,
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(find.text('14 хоног үлдсэн'), findsOneWidget);
          await t.tap(find.text('Composite').first);
          await t.pumpAndSettle();
          final first = find.textContaining('Лот: A ·');
          final second = find.textContaining('Лот: B ·');
          expect(find.text('Эхэлж сонгох · FEFO'), findsOneWidget);
          expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(second).dy));
          await t.tap(second);
          await t.pumpAndSettle();
          expect(find.text('Лот дугаар: B'), findsOneWidget);
          expect(find.text('47 хоног үлдсэн'), findsOneWidget);
          await t.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((r) async {
          final path = r.url.path.replaceFirst('/admin/api/v1', '');
          if (r.url.host == 'api.github.com' || path.startsWith('/pos/'))
            return http.Response('', 404);
          final rows = switch (path) {
            '/branch/ref' => [
              {'id': 'b', 'name': 'Oyudent'},
            ],
            '/product/list' => [
              {'id': 'p', 'name': 'Composite'},
            ],
            '/order/get-available-stocks' => [
              _line('B', '2027-02-17'),
              _line('A', '2027-01-15'),
            ],
            _ => [],
          };
          return http.Response.bytes(
            utf8.encode(jsonEncode({'data': rows})),
            200,
          );
        }),
      );
    },
  );
}
