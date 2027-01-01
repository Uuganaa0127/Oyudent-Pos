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
  String branchName = 'Centech',
  List<Map<String, dynamic>> extraStock = const [],
  List<Map<String, dynamic>> orders = const [],
  bool Function(String id, String status)? onChangeStatus,
  DateTime Function()? reportClock,
  // Answers /pos requests. Without it the server predates the register.
  Object? Function(String method, Uri url, Map<String, dynamic> body)? pos,
  void Function(Directory dir)? prepare,
}) async {
  final dir = Directory.systemTemp.createTempSync('oyudent-cashier-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  prepare?.call(dir);
  await http.runWithClient(
    () async {
      await tester.pumpWidget(
        MaterialApp(
          home: PosShell(
            initialToken: 'fixture',
            accountId: 'cashier',
            draftDirectory: dir,
            reportClock: reportClock ?? () => DateTime.utc(2026, 12, 27, 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await check();
    },
    () => MockClient((request) async {
      if (request.url.host == 'api.github.com') return http.Response('', 404);
      expect(request.headers['Authorization'], 'Bearer fixture');
      final path = request.url.path.replaceFirst('/admin/api/v1', '');
      if (onChangeStatus != null &&
          request.method == 'POST' &&
          path == '/order/change-status') {
        final body = jsonDecode(utf8.decode(request.bodyBytes));
        final ok = onChangeStatus(body['id'], body['statusCode']);
        return http.Response(
          ok ? '{"status":"success"}' : '{"message":"failed"}',
          ok ? 200 : 409,
        );
      }
      if (path.startsWith('/pos/')) {
        final data = pos?.call(
          request.method,
          request.url,
          request.body.isEmpty ? {} : jsonDecode(request.body),
        );
        return http.Response(
          jsonEncode(
            data == null
                ? {'message': 'not found'}
                : {'status': 'success', 'data': data},
          ),
          data == null ? 404 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      expect(request.method, 'GET');
      if (stockUnavailable && path == '/order/get-available-stocks') {
        return http.Response('{"message":"Stock unavailable"}', 503);
      }
      final rows = switch (path) {
        '/company/ref' => [
          {'id': 'customer', 'name': 'Customer'},
        ],
        '/company/list' => [
          {'id': 'customer', 'contact_phone_number': '99000001'},
        ],
        '/branch/ref' => [
          {'id': 'b', 'name': branchName},
        ],
        '/warehouse/ref/list' => [
          {'id': 'w', 'name': 'River Garden', 'branch_id': 'b'},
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
        '/loan-tracker/loans' => {'items': [], 'total': 0},
        '/order/list' => orders,
        '/order/item/list' => [],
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
