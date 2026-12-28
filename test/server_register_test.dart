import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';
import 'package:oyudent_pos/services/payment_register.dart';
import 'package:oyudent_pos/services/server_register.dart';

import 'cashier_fixture.dart';

/// In-memory stand-in for /pos. The real rules are tested in admin-back.
class FakeServer {
  final entries = <RecordRow>[];
  final requests = <String>[];
  bool loseReply = false;
  int? refuse;

  void add(RecordRow e) => entries.add({
    'amount': 0,
    'actor': 'x',
    'time': '2025-02-01T00:00:00Z',
    ...e,
    'seq': (entries.length + 1) * 3, // sequences may have gaps
  });

  Object? handle(String method, Uri url, RecordRow body) {
    final path = url.path.split('/pos/').last;
    requests.add('$method $path');
    switch (path) {
      case 'register':
        final after = int.parse(url.queryParameters['after']!);
        return {
          'entries': entries.where((e) => (e['seq'] as int) > after).toList(),
        };
      case 'payments':
        add({
          ...body,
          'kind': body['method'] == 'unpaid' ? 'unpaid' : 'payment',
          'branch': 'b',
        });
      case 'payments/reverse':
        final t = entries.firstWhere((e) => e['id'] == body['target']);
        add({...body, 'kind': 'reverse', 'branch': 'b', 'day': t['day']});
      case 'day-close':
        add({...body, 'kind': 'close', 'reason': body['note']});
      case 'register/import':
        final issues = <RecordRow>[];
        var added = 0, existing = 0;
        for (final RecordRow e in body['entries']) {
          if (entries.any((x) => x['id'] == e['id'])) {
            existing++;
          } else if (e['kind'] != 'close' &&
              e['kind'] != 'reverse' &&
              e['orderId'] == null) {
            issues.add({
              'id': e['id'],
              'number': '',
              'day': e['day'],
              'amount': e['amount'],
              'reason': 'Олдсонгүй',
            });
          } else {
            add(e);
            added++;
          }
        }
        return {'added': added, 'existing': existing, 'issues': issues};
      default:
        return null;
    }
    return {'id': body['id']};
  }

  Future<http.Response> call(http.Request r) async {
    if (refuse != null && r.method == 'POST')
      return http.Response(
        jsonEncode({
          'status': 'failed',
          'errors': ['Refused'],
        }),
        refuse!,
      );
    final Object? data = r.url.path.endsWith('/order/list')
        ? [sale('101'), sale('102')]
        : handle(r.method, r.url, r.body.isEmpty ? {} : jsonDecode(r.body));
    if (loseReply && r.method == 'POST') throw http.ClientException('lost');
    return http.Response(
      jsonEncode({'status': 'success', 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

RecordRow sale(String id) => {
  'id': id,
  'invoice_number': 'POS-$id',
  'branch_id': 'b',
  'company_id': 'customer',
  'total': '1000',
  'invoice_date': '2025-01-01',
  'status_code': 'ORDER_STATUS_DELIVERED',
  'is_paid': false,
  'payment_source': '',
};

void main() {
  const day = '2025-02-01';
  test('Server entries drive balances; stale tills, lost replies and refusals are safe', () async {
    final server = FakeServer();
    await http.runWithClient(() async {
      final a = ServerRegister(OyudentApi('a'), 'a');
      final b = ServerRegister(OyudentApi('b'), 'b');
      final row = sale('101');
      final first = await a.record(
        row,
        revision: 0,
        day: day,
        amount: 40000,
        method: 'cash',
      );
      expect(first.due(row), 60000);
      // The admin flags repeat the register and must not hide the balance.
      final flagged = {...row, 'is_paid': false, 'payment_source': 'ledger'};
      expect(first.due(flagged), 60000);
      expect(first.payment(flagged, shared: true)?.state, PaymentState.partial);
      expect(first.due({...row, 'is_paid': true}), isNull);

      // Another invoice may be paid from an older view, but never overpaid.
      await expectLater(
        b.record(row, revision: 0, day: day, amount: 60001, method: 'cash'),
        throwsFormatException,
      );
      server.loseReply = true;
      final paid = await b.record(
        row,
        revision: 0,
        day: day,
        amount: 60000,
        method: 'card',
      );
      server.loseReply = false;
      expect(paid.due(row), 0);
      expect(server.entries, hasLength(2));

      server.refuse = 409;
      await expectLater(
        b.record(sale('102'), revision: 2, day: day, amount: 1, method: 'cash'),
        throwsA(
          isA<FormatException>().having((e) => e.message, 'text', 'Refused'),
        ),
      );
      server.refuse = null;

      final undone = await a.reverse(paid.entries.last, 2, 'Wrong');
      expect(undone.due(row), 60000);
      final counted = {'cash': 40000, 'bank': 0, 'card': 0};
      await expectLater(
        b.closeDay('b', day, 2, counted, ''),
        throwsFormatException,
      );
      final closed = await b.closeDay('b', day, 3, counted, 'ok');
      expect(closed.closed[('b', day)]!['note'], 'ok');
      await expectLater(
        a.record(row, revision: 4, day: day, amount: 1, method: 'cash'),
        throwsFormatException,
      );
    }, () => MockClient(server.call));
  });

  test('A file register refuses invoices the server already tracks', () async {
    final dir = await Directory.systemTemp.createTemp('oyudent-legacy-');
    addTearDown(() => dir.delete(recursive: true));
    final file = PaymentRegister(dir, 'one', shared: false);
    await file.initialize();
    await expectLater(
      file.record(
        {...sale('101'), 'payment_source': 'ledger'},
        revision: 0,
        day: day,
        amount: 100,
        method: 'cash',
      ),
      throwsFormatException,
    );
  });

  test(
    'Upload is repeatable, sends later additions once and keeps the file',
    () async {
      final dir = await Directory.systemTemp.createTemp('oyudent-upload-');
      addTearDown(() => dir.delete(recursive: true));
      final file = PaymentRegister(dir, 'one', shared: true);
      await file.initialize();
      Future<void> pay(String id, int revision) => file.record(
        sale(id),
        revision: revision,
        day: day,
        amount: 100000,
        method: 'cash',
      );
      await pay('101', 0);
      await pay('missing', 1);
      final server = FakeServer();
      await http.runWithClient(() async {
        final api = OyudentApi('a');
        expect(await uploadedEntries(file), isNull);
        server.loseReply = true;
        await expectLater(uploadRegister(file, api), throwsA(anything));
        expect(await uploadedEntries(file), isNull);
        server.loseReply = false;
        final before = await file.file.readAsString();
        final result = await uploadRegister(file, api);
        expect(
          (result.added, result.existing, result.issues.length),
          (0, 1, 1),
        );
        expect(await file.file.readAsString(), before);
        expect(await uploadedEntries(file), 2);
        await pay('102', 2);
        final rest = await uploadRegister(file, api);
        expect((rest.added, rest.existing, rest.issues.length), (1, 0, 0));
        final book = await ServerRegister(api, 'one').read();
        expect(book.due(sale('101')), 0);
        expect(book.due(sale('102')), 0);
      }, () => MockClient(server.call));
    },
  );

  testWidgets('Finance page uploads the old file and then uses the server', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1366, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> waitFor(String text) async {
      for (
        var i = 0;
        i < 80 && find.textContaining(text).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.textContaining(text), findsWidgets);
    }

    final server = FakeServer();
    await withCashier(
      tester,
      () async {
        await tester.tap(find.text('Төлбөр').first);
        await waitFor('Серверт шилжүүлэх');
        expect(find.text('Дундын хавтас'), findsOneWidget);
        await tester.tap(find.text('Серверт шилжүүлэх'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Шилжүүлэх'));
        await waitFor('Бүртгэл шилжлээ');
        expect(server.entries, hasLength(1));
        await tester.tap(find.text('Ойлголоо'));
        await waitFor('Админ систем · 15 сек');
        expect(find.text('Серверт шилжүүлэх'), findsNothing);
        expect(find.text('Дундын хавтас'), findsNothing);
      },
      orders: [sale('101')],
      pos: server.handle,
      prepare: (dir) {
        final name = base64Url.encode(utf8.encode(jsonEncode(['cashier'])));
        final local = Directory(
          '${dir.path}/register-settings/$name.json.local',
        )..createSync(recursive: true);
        File('${local.path}/oyudent-payments-v1.jsonl').writeAsStringSync(
          [
            {'format': 'oyudent-1', 'id': 'f' * 32},
            {
              'kind': 'payment',
              'order': orderKey(sale('101')),
              'stamp': invoiceStamp(sale('101')),
              'number': 'POS-101',
              'amount': 100000,
              'method': 'cash',
              'seq': 1,
              'id': 'a' * 32,
              'branch': 'b',
              'day': day,
              'actor': 'cashier',
              'time': '2025-02-01T00:00:00Z',
            },
          ].map((e) => '${jsonEncode(e)}\n').join(),
        );
      },
    );
  });
}
