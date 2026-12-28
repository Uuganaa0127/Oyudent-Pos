import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

class _ReadClient extends http.BaseClient {
  final aborted = Completer<void>();
  bool closed = false;
  @override
  void close() => closed = true;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/slow')) {
      await (request as http.AbortableRequest).abortTrigger!;
      aborted.complete();
      throw http.ClientException('cancelled');
    }
    return http.StreamedResponse(Stream.value(utf8.encode('{"data":1}')), 200);
  }
}

void main() {
  test(
    'A slow read times out without closing the session for the next read',
    () async {
      final client = _ReadClient();
      addTearDown(client.close);
      final api = OyudentApi('sample', reads: client);
      await expectLater(
        api.get('/slow', limit: const Duration(milliseconds: 20)),
        throwsA(isA<TimeoutException>()),
      );
      await client.aborted.future.timeout(const Duration(seconds: 2));
      expect(client.closed, isFalse);
      expect((await api.get('/fast'))['data'], 1);
    },
  );

  test(
    'Large backend responses keep Unicode, decimals and error checks',
    () async {
      final rows = List.generate(
        12000,
        (i) => {
          'product_name': 'Загвар №$i',
          'unit_price': '5432.10',
          'quantity': -1,
        },
      );
      final bytes = utf8.encode(jsonEncode({'data': rows}));
      expect(bytes.length, greaterThan(512 * 1024));
      await http.runWithClient(
        () async {
          final api = OyudentApi('sample');
          final result = await api.get('/product/list');
          expect(result['data'].last, rows.last);
          await expectLater(
            api.get('/denied'),
            throwsA(
              isA<OyudentApiException>().having((e) => e.status, 'status', 403),
            ),
          );
        },
        () => MockClient(
          (r) async => http.Response.bytes(
            bytes,
            r.url.path.endsWith('denied') ? 403 : 200,
          ),
        ),
      );
    },
  );

  for (final mode in ['serial', 'legacy', 'refresh']) {
    testWidgets('Sales can start while history is pending ($mode)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 800);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-load-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
      final catalog = Completer<void>(), history = Completer<void>();
      var stock = 0, loads = 0;
      final unexpected = <String>[];
      http.Response data(Object value) =>
          http.Response.bytes(utf8.encode(jsonEncode({'data': value})), 200);
      int serial() => jsonDecode(
        (Directory('${dir.path}/sale-sequence').listSync().single as File)
            .readAsStringSync(),
      )['next'];
      Future<http.Response> respond(http.Request request) async {
        if (request.url.host == 'api.github.com') return http.Response('', 404);
        if (request.method != 'GET') unexpected.add(request.method);
        final path = request.url.path.replaceFirst('/admin/api/v1', '');
        switch (path) {
          case '/branch/ref':
            return data([
              {'id': 'b', 'name': 'Sales'},
            ]);
          case '/company/ref':
            return data([
              {
                'id': 'c',
                'name': 'Buyer',
                'contactPhoneNumber': mode == 'legacy' ? '' : '88000000',
              },
            ]);
          case '/ref-data/PRODUCT_CATEGORY':
            return data([]);
          case '/product/list':
            await catalog.future;
            return data([]);
          case '/order/get-available-stocks':
            stock++;
            return data([
              {
                'branch_id': 'b',
                'product_id': 'p',
                'variant_id': 'v',
                'warehouse_id': 'w',
                'product_name': 'Filling',
                'quantity': 12,
                'unit_price': '130',
                'batch_number': 'L091',
              },
            ]);
          case '/pos/invoice-number':
            return mode == 'serial'
                ? data({'year': year, 'serial': 50})
                : http.Response('{}', 404);
          case '/order/list':
            final current = ++loads;
            if (current == 1) await history.future;
            return data([
              {
                'branch_id': 'b',
                'id': 'sale-$current',
                'invoice_number': '$year-001/001/${current == 1 ? 21 : 31}',
              },
            ]);
          default:
            unexpected.add(path);
            return http.Response('{}', 404);
        }
      }

      await http.runWithClient(() async {
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              initialToken: 'sample',
              accountId: 'cashier',
              draftDirectory: dir,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
            ),
          ),
        );
        await t.pump();
        expect(stock, 1, reason: 'Stock only waits for its branch');
        expect(
          loads,
          1,
          reason: 'History starts before the product download finishes',
        );
        catalog.complete();
        await t.pumpAndSettle();
        await t.tap(find.text('Filling'));
        await t.pumpAndSettle();
        expect(find.text('1 ш'), findsWidgets);
        if (mode == 'refresh') {
          await t.tap(find.byKey(const ValueKey('sales-download')));
          await t.pumpAndSettle();
          expect(loads, 2);
          history.complete();
          await t.pumpAndSettle();
          final file = Directory('${dir.path}/invoice-cache')
              .listSync()
              .whereType<File>()
              .single;
          expect(file.readAsStringSync(), contains('sale-2'));
          expect(file.readAsStringSync(), isNot(contains('sale-1')));
          expect(serial(), 32);
        } else {
          await t.tap(find.text('Баримт шалгах'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          final preview = find.text('Сагс руу буцах');
          expect(preview, mode == 'serial' ? findsOneWidget : findsNothing);
          history.complete();
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          expect(preview, findsOneWidget);
          expect(serial(), mode == 'serial' ? 50 : 22);
          await t.tap(preview);
          await t.pumpAndSettle();
        }
        expect(unexpected, isEmpty);
        await t.pumpWidget(const SizedBox.shrink());
      }, () => MockClient(respond));
    });
  }
}
