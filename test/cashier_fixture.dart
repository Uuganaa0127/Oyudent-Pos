import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

Future<void> withCashier(
  WidgetTester tester,
  Future<void> Function() check, {
  bool stockUnavailable = false,
  List<Map<String, dynamic>> extraStock = const [],
  List<Map<String, dynamic>> orders = const [],
}) async {
  final dir = Directory.systemTemp.createTempSync('oyudent-cashier-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  await http.runWithClient(
    () async {
      await tester.pumpWidget(
        MaterialApp(
          home: PosShell(
            initialToken: 'fixture',
            accountId: 'cashier',
            draftDirectory: dir,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await check();
    },
    () => MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.host == 'api.github.com') return http.Response('', 404);
      expect(request.headers['Authorization'], 'Bearer fixture');
      final path = request.url.path.replaceFirst('/admin/api/v1', '');
      if (stockUnavailable && path == '/order/get-available-stocks') {
        return http.Response('{"message":"Stock unavailable"}', 503);
      }
      final rows = switch (path) {
        '/company/ref' => [
          {'id': 'customer', 'name': 'Customer'},
        ],
        '/branch/ref' => [
          {'id': 'b', 'name': 'Centech'},
        ],
        '/order/get-available-stocks' => {
          'items': [
            ...extraStock,
            {
              'product_id': 'p',
              'product_name': 'Composite',
              'variant_id': 'v',
              'barcode': '10001001',
              'warehouse_id': 'w',
              'branch_id': 'b',
              'unit_price': 100,
              'quantity': 4,
            },
            {
              'product_id': 'p2',
              'product_name': 'Other branch',
              'branch_id': 'other',
              'barcode': '10001001',
              'unit_price': 500,
              'quantity': 25,
              'variant_id': 'v2',
              'warehouse_id': 'w2',
            },
          ],
        },
        '/product/list' || '/ref-data/PRODUCT_CATEGORY' => [],
        '/order/list' => orders,
        '/order/detail/101' => {...orders.first, 'items': []},
        _ => throw StateError(path),
      };
      return http.Response(
        jsonEncode({'status': 'success', 'data': rows}),
        200,
        headers: {"content-type": "application/json; charset=utf-8"},
      );
    }),
  );
}
