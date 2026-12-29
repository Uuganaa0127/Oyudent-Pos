import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/sales_warehouse.dart';

const _categories = [
  {'code': 'RES', 'name': 'Ломбо'},
  {'code': 'INS', 'name': 'Багаж'},
];
const _catalog = [
  {
    'id': 'p',
    'name': 'Composite',
    'mn_name': 'Композит',
    'category_code': 'RES',
  },
];
const _line = {
  'id': 'item',
  'product_id': 'p',
  'product_name': 'Композит',
  'variant_id': 'v',
  'warehouse_id': 'w',
  'expiration_date': '2028-06-15',
};

StockRow _stock(String stock, String batch, String shelf) => {
  ..._line,
  'id': stock,
  'product_name': 'Composite',
  'product_mn_name': 'Композит',
  'product_display_name': 'Композит',
  'in_invoice_id': 'in-$stock',
  'branch_id': 'b',
  'warehouse_name': 'Oimon',
  'batch_number': batch,
  'shelf_label': shelf,
  'quantity': 7,
  'unit_price': 200,
};

void main() {
  final first = _stock('s1', '0017', 'A-1 × 3, A-2 × 4');
  final other = _stock('s2', '0020', 'C-1 × 7');
  ProductLookup lookup(List<StockRow> stock) => ProductLookup(
    stock.map(Product.fromApi),
    catalog: _catalog,
    categories: _categories,
    branchId: 'b',
  );

  test(
    'Stock labels have separate names, shelf quantities and no fake lot',
    () {
      final p = Product.fromApi({
        ...first,
        'section_name': 'North',
        'lot_no': ' ',
      });
      expect(p.mongolianName, 'Композит');
      expect(p.englishName, 'Composite');
      expect(p.lotNumber, '0017');
      expect(p.shelfLabel, 'A-1 × 3, A-2 × 4');
      expect(p.locationLabel, 'Oimon · North · A-1 × 3, A-2 × 4');
      expect(p.searchText, contains('north'));
      expect(p.searchText, contains('a-2'));
      expect(Product.fromApi(_line).lotNumber, isEmpty);
      expect(Product.fromApi(other).sectionName, isEmpty);
    },
  );

  test('New stock keeps live quantities, empty shelf and blank batch', () {
    final index = lookup([first]);
    final live = index.forStock({
      ...first,
      'batch_number': '',
      'shelf_label': '',
      'quantity': 0,
      'unit_price': 68,
    });
    expect(live.categoryName, 'Ломбо');
    expect(live.lotNumber, isEmpty);
    expect(live.shelfLabel, isEmpty);
    expect(live.price, 68);
    expect(live.quantity, 0);
    expect(live.apiStock['id'], 's1');
  });

  test(
    'Historical lines use product metadata across lots and only exact shelves',
    () {
      final index = lookup([first, other]);
      final historic = index.resolve(_line);
      expect(historic.categoryName, 'Ломбо');
      expect(historic.categoryCode, 'RES');
      expect(historic.englishName, 'Composite');
      expect(historic.mongolianName, 'Композит');
      expect(historic.lotNumber, isEmpty);
      expect(historic.shelfLabel, isEmpty);
      expect(
        lookup([first]).resolve({..._line, 'id': 's1'}).lotNumber,
        isEmpty,
      );
      final line = index.resolve({
        ..._line,
        'note': '[Падааны лот: 0017]\n[Падааны дуусах огноо: 2028-06]',
      });
      expect(line.lotNumber, '0017');
      expect(line.shelfLabel, first['shelf_label']);
      expect(line.warehouseName, 'Oimon');
      final saved = index.resolve({
        'name': 'Композит',
        'stockRowId': 's2',
        'lot': '0020',
      });
      expect(saved.categoryName, 'Ломбо');
      expect(saved.shelfLabel, other['shelf_label']);
      final renamed = index.resolve({
        ..._line,
        'category_name': 'Printed category',
      });
      expect(renamed.categoryName, 'Printed category');
      expect(
        index.resolve({..._line, 'category_code': 'INS'}).categoryName,
        'Багаж',
      );
      expect(
        index.resolve({..._line, 'in_invoice_id': 'in-s2'}).lotNumber,
        '0020',
      );
    },
  );

  test(
    'No cross-branch shelf, wrong lot, alternate warehouse or ambiguous match',
    () {
      final index = lookup([
        first,
        other,
        {...first, 'id': 's3', 'branch_id': 'x'},
      ]);
      final item = {..._line, 'lot_number': '0017'};
      for (final changed in [
        {'variant_id': 'other'},
        {'warehouse_id': 'other'},
        {'branch_id': 'x'},
        {'product_id': 'other'},
        {'stock_id': 's2'},
        {'stock_id': 's3'},
        {'note': '[Падааны лот: 0022]'},
      ]) {
        expect(
          index.resolve({...item, ...changed}).shelfLabel,
          isEmpty,
          reason: '$changed',
        );
      }
      expect(index.resolve(item, branchId: 'x').shelfLabel, isEmpty);
      final duplicate = lookup([
        first,
        {...first, 'id': 'duplicate'},
      ]);
      expect(duplicate.resolve(item).shelfLabel, isEmpty);
      expect(
        duplicate.resolve({...item, 'stock_id': 's1'}).shelfLabel,
        first['shelf_label'],
      );
    },
  );

  test(
    'Warehouse ref uses code as ID and never treats a shelf as a warehouse',
    () async {
      final rows = await SalesWarehouse.oimon.select(
        'b',
        [
          {...first, 'warehouse_name': ''},
          {...first, 'warehouse_name': '', 'warehouse_id': 'A-1'},
        ],
        () async => [
          {
            'code': 'w',
            'name': 'Oimon',
            'locations': [
              {'code': 'A-1'},
            ],
          },
        ],
      );
      expect(rows.single['warehouse_id'], 'w');
      expect(rows.single['warehouse_name'], 'Oimon');
    },
  );

  testWidgets(
    'Search the same shelf, LOT and category online and after a cached restart',
    (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-locations-');
      addTearDown(() => dir.deleteSync(recursive: true));
      var online = true;
      final unexpected = <String>[];
      Future<http.Response> read(http.Request r) async {
        if (r.url.host == 'api.github.com') return http.Response('', 404);
        final path = r.url.path.replaceFirst('/admin/api/v1', '');
        if (!online) throw const SocketException('offline');
        if (path.startsWith('/pos/')) return http.Response('{}', 404);
        if (r.method != 'GET') unexpected.add(r.method);
        final Object? rows = switch (path) {
          '/product/list' => _catalog,
          '/ref-data/PRODUCT_CATEGORY' => _categories,
          '/order/get-available-stocks' => [first, other],
          '/company/ref' || '/order/list' => [],
          '/branch/ref' => [
            {'id': 'b', 'name': 'Oyudent'},
          ],
          _ => null,
        };
        if (rows == null) unexpected.add(path);
        return http.Response.bytes(
          utf8.encode(jsonEncode({'data': rows})),
          200,
        );
      }

      await http.runWithClient(() async {
        for (final state in [true, false]) {
          online = state;
          await t.pumpWidget(
            MaterialApp(
              home: PosShell(
                key: UniqueKey(),
                accountId: 'test',
                initialToken: 'sample',
                draftDirectory: dir,
                reportClock: () => DateTime.utc(2026, 12, 29, 1),
              ),
            ),
          );
          await t.pumpAndSettle();
          final search = find.byWidgetPredicate(
            (w) => w is EditableText && w.focusNode.hasFocus,
          );
          await t.enterText(search, 'Composite Ломбо A-2 0017');
          await t.pump(const Duration(milliseconds: 150));
          await t.pumpAndSettle();
          expect(find.text('1 бараа'), findsOneWidget);
          await t.enterText(search, 'Composite Ломбо A-2 0020');
          await t.pump(const Duration(milliseconds: 150));
          await t.pumpAndSettle();
          expect(find.text('0 бараа'), findsOneWidget);
        }
        expect(unexpected, isEmpty);
        await t.pumpWidget(const SizedBox.shrink());
      }, () => MockClient(read));
    },
  );
}
