import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

typedef _Row = Map<String, dynamic>;

_Row _order(String branch, String number) => {
  'id': number,
  'branch_id': branch,
  'invoice_number': number,
  'company_name': 'Clinic',
  'status_code': 'ORDER_STATUS_PROCESSING',
  'total': 100,
};

class _Session extends OyudentApi {
  _Session() : super('fixture');
  final orders = <Uri>[];
  final cursors = <String?>[];
  final posts = <(String, _Row)>[];
  bool canOverride = false;

  @override
  Future<_Row> post(String path, _Row payload) async {
    posts.add((path, payload));
    if (path.endsWith('/ship'))
      throw OyudentApiException(409, 'Resin: үлдэгдэл 2, шаардлагатай 3', {
        'can_override': canOverride,
      });
    return {'data': 'INV-A'};
  }

  @override
  Future<_Row> get(
    String path, {
    String stage = '',
    Duration limit = const Duration(seconds: 10),
  }) async {
    final uri = Uri.parse(path);
    if (uri.path == '/order/list') {
      orders.add(uri);
      return {
        'items': [_order('a', 'INV-A'), _order('b', 'INV-B')],
      };
    }
    if (uri.path == '/pos/register') {
      final cursor = uri.queryParameters['after'];
      cursors.add(cursor);
      return {
        'data': {
          'entries': [
            if (cursor == '0')
              {'seq': 19, 'kind': 'reverse', 'target': 'other'},
          ],
        },
      };
    }
    throw StateError(path);
  }
}

void main() {
  late Directory dir;
  late _Session session;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('invoice-history-');
    session = _Session();
  });
  tearDown(() => dir.deleteSync(recursive: true));
  Widget page(String branch, {Future<List<_Row>?>? history}) => MaterialApp(
    home: Scaffold(
      body: ZarlagaInvoicePage(
        apiToken: session.token,
        sessionApi: session,
        initialHistory: history,
        accountId: 'cashier',
        branchId: branch,
        directory: dir,
      ),
    ),
  );

  testWidgets(
    'Reuses opening history once, refreshes only this branch and the ledger delta',
    (tester) async {
      final history = Completer<List<_Row>?>();
      await tester.pumpWidget(page('a', history: history.future));
      await tester.pump();
      expect(session.orders, isEmpty);
      history.complete([_order('a', 'OPENING'), _order('b', 'OTHER')]);
      await tester.pumpAndSettle();
      expect(find.text('OPENING'), findsOneWidget);
      expect(find.text('OTHER'), findsNothing);
      expect(session.orders, isEmpty);
      expect(session.cursors, ['0']);
      await tester.tap(find.byTooltip('Баримтуудыг шинэчлэх'));
      await tester.pumpAndSettle();
      expect(session.orders.single.queryParameters, {
        'branch_id': 'a',
        'sort': '-created_at,-id',
        'no_paginate': '1',
      });
      expect(session.cursors, ['0', '19']);
      expect(find.text('INV-A'), findsOneWidget);
      expect(find.text('INV-B'), findsNothing);
      expect(find.text('OPENING'), findsNothing);
    },
  );

  testWidgets(
    'Branch switch ignores late sign-in history and cannot start a second fetch',
    (tester) async {
      final history = Completer<List<_Row>?>();
      await tester.pumpWidget(page('a', history: history.future));
      await tester.pumpWidget(page('b'));
      await tester.pumpAndSettle();
      history.complete(null);
      await tester.pumpAndSettle();
      expect(session.orders.single.queryParameters['branch_id'], 'b');
      expect(session.cursors, ['0']);
      expect(find.text('INV-B'), findsOneWidget);
      expect(find.text('INV-A'), findsNothing);
    },
  );

  for (final allowed in [false, true]) {
    testWidgets('A short sale ${allowed ? 'needs a reason' : 'is refused'}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1300, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      session.canOverride = allowed;
      final name = base64Url.encode(utf8.encode(jsonEncode(['INV-A'])));
      final marker = File('${dir.path}/shipment-check/$name.json');
      await tester.pumpWidget(page('a', history: Future.value(null)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Зарлагын баримт үүсгэх'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Хүргэлт бүртгэх'));
      await tester.pumpAndSettle();
      expect(find.textContaining('үлдэгдэл 2, шаардлагатай 3'), findsOneWidget);
      if (allowed) {
        final confirm = find.byKey(const ValueKey('shortage-confirm'));
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.enterText(
          find.byKey(const ValueKey('shortage-reason')),
          'Бараа өгсөн',
        );
        await tester.pump();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(session.posts.last.$1, '/order/INV-A/ship/negative');
        expect(session.posts.last.$2['reason'], 'Бараа өгсөн');
      }
      expect(session.posts, hasLength(allowed ? 2 : 1));
      expect(marker.existsSync(), isFalse);
    });
  }

  testWidgets(
    'Missing initial history uses branch fallback and blocks uncertain shipments',
    (tester) async {
      final name = base64Url.encode(utf8.encode(jsonEncode(['INV-A'])));
      final marker = File('${dir.path}/shipment-check/$name.json');
      marker.parent.createSync();
      marker.writeAsStringSync('{"pending":true}');
      await tester.pumpWidget(page('a', history: Future.value(null)));
      await tester.pumpAndSettle();
      expect(session.orders.single.queryParameters['branch_id'], 'a');
      expect(find.text('Төлөв шалгах'), findsOneWidget);
      await tester.tap(
        find.text('Зарлагын баримт үүсгэх'),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(marker.existsSync(), isTrue);
    },
  );
}
