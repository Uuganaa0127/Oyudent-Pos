import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const company = '0f0e0d0c-1111-4222-8333-444455556666';

/// Tracked loans on the server, as /loan-tracker returns them.
class Tracker {
  final loans = <String, Map<String, dynamic>>{};
  final links = <String, String?>{};
  bool supported = true;

  http.Response reply(Object? data, [int code = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode({'status': 'success', 'data': data})),
    code,
  );

  void add(Map<String, dynamic> contract) {
    final id = 'loan-${loans.length + 1}';
    loans[id] = contract;
    links[id] = contract['companyId'];
  }

  Future<http.Response> call(http.Request r) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    if (path == '/loan-tracker/contracts') {
      if (!supported) return reply(null, 404);
      final created = <String>[], existing = <String>[];
      for (final Map<String, dynamic> c in jsonDecode(r.body)['contracts']) {
        final known = loans.values.any((l) => l['name'] == c['name']);
        (known ? existing : created).add(c['name']);
        if (!known) add(c);
      }
      return reply({'created': created, 'existing': existing});
    }
    if (path.endsWith('/company') && r.method == 'POST') {
      links[path.split('/')[3]] = jsonDecode(r.body)['companyId'];
      return reply(true);
    }
    if (path == '/loan-tracker/loans') {
      return reply({
        'total': loans.length,
        'items': [
          for (final e in loans.entries)
            {'id': e.key, 'name': e.value['name'], 'companyId': links[e.key]},
        ],
      });
    }
    if (path == '/loan-tracker/payments') {
      final items = [
        for (final e in loans.entries)
          for (final (i, s) in (e.value['schedules'] as List).indexed)
            {
              ...s as Map<String, dynamic>,
              'id': '${e.key}-$i',
              'loanId': e.key,
              'name': e.value['name'],
              'paidDate': s['paidDate'] == '' ? null : s['paidDate'],
            },
      ];
      return reply({'total': items.length, 'items': items});
    }
    return reply(switch (path) {
      '/company/ref' => [
        {'id': company, 'name': 'Customer'},
      ],
      '/branch/ref' => [
        {'id': 'b', 'name': 'Branch'},
      ],
      _ => [],
    });
  }
}

Loan local(String name, {int? received = 50000}) => Loan('$name.docx', [
  Installment(
    DateTime.utc(2026, 1, 31),
    100050,
    received: received,
    paidDate: (received ?? 0) > 0 ? DateTime.utc(2026, 1, 30) : null,
  ),
  Installment(DateTime.utc(2026, 2, 28), 100000),
])..companyId = company;

void main() {
  Future<void> online(Tracker server, Future<void> Function(LoanApi) run) =>
      http.runWithClient(
        () => run(LoanApi(OyudentApi('fixture'))),
        () => MockClient(server.call),
      );

  test('Sent contracts keep their receipts, links and exact amounts', () async {
    final server = Tracker();
    await online(server, (api) async {
      final book = LoanBook([local('A №1')]);
      await api.saveContracts(book.loans);
      await api.saveContracts(book.loans); // a retry after a lost reply
      expect(server.loans, hasLength(1));
      expect(server.loans.values.single['schedules'].first, {
        'dueDate': '2026-01-31',
        'amount': '1000.50',
        'paidAmount': '500.00',
        'paidDate': '2026-01-30',
        'note': '',
      });
      final next = await api.syncBook(book);
      expect(next.loans.single.serverId, 'loan-1');
      expect(next.loans.single.companyId, company);
      final restored = LoanBook.restore(jsonEncode(next));
      expect(restored.loans.single.serverId, 'loan-1');

      server.loans['loan-1']!['schedules'][1]['paidAmount'] = '1000.00';
      server.links['loan-1'] = null;
      final fresh = await api.syncBook(restored);
      expect(fresh.loans.single.paid, 150000);
      expect(fresh.loans.single.companyId, isNull);
    });
  });

  test(
    'A different contract on the server never replaces local receipts',
    () async {
      final server = Tracker();
      await online(server, (api) async {
        await api.saveContracts([local('A №1', received: null)]);
        final next = await api.syncBook(LoanBook([local('A №1')]));
        expect(next.loans.single.serverId, isNull);
        expect(next.loans.single.paid, 50000);
      });
    },
  );

  test('An equal contract without a company receives the local link', () async {
    final server = Tracker();
    await online(server, (api) async {
      await api.saveContracts([local('A №1')..companyId = null]);
      final next = await api.syncBook(
        LoanBook([local('A №1')]),
        sendLinks: true,
      );
      expect(server.links['loan-1'], company);
      expect(next.loans.single.companyId, company);
    });
  });

  testWidgets(
    'The cashier sends local contracts, an old server changes nothing',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1440, 980);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-loan-server-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final key = base64Url.encode(utf8.encode(jsonEncode(['one'])));
      final file = File('${dir.path}/loan-tracker/$key.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(LoanBook([local('A №1')])));
      Loan saved() => LoanBook.restore(file.readAsStringSync()).loans.single;
      final server = Tracker()..supported = false;
      await http.runWithClient(() async {
        await t.pumpWidget(
          MaterialApp(
            home: PosShell(
              accountId: 'one',
              initialToken: 'fixture',
              loanAccess: LoanAccess({'roleCode': 'SUPER_ADMIN'}),
              draftDirectory: dir,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Зээл').first);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('loan-sync')), findsOneWidget);
        expect(saved().serverId, isNull);
        await t.tap(find.text('Энэ компьютер'));
        await t.pumpAndSettle();
        Future<void> send() async {
          await t.tap(find.byKey(const ValueKey('loan-sync')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const ValueKey('loan-upload-confirm')));
          await t.pumpAndSettle();
        }

        await send();
        expect(find.textContaining('дэмжихгүй'), findsOneWidget);
        expect(saved().serverId, isNull);
        server.supported = true;
        await send();
        expect(saved().serverId, 'loan-1');
        expect(saved().paid, 50000);
        expect(find.text('A №1'), findsNothing);
        await t.tap(find.text('Бүх гэрээ'));
        await t.pumpAndSettle();
        expect(find.text('Серверт хадгалсан'), findsOneWidget);
      }, () => MockClient(server.call));
    },
  );
}
