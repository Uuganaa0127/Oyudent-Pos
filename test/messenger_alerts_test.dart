import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/messenger_alerts.dart';
import 'package:oyudent_pos/services/messenger_api.dart';
import 'package:oyudent_pos/services/messenger_vault.dart';

final _start = DateTime.utc(2026, 12, 28, 1, 0, 0, 700);
const _interval = Duration(seconds: 20);

typedef _Row = Map<String, dynamic>;

String _stamp(int second) =>
    DateTime.utc(2026, 12, 28, 1, 0, second).toIso8601String();

_Row _message(
  String id, {
  int second = 0,
  String from = '901',
  String to = '101',
}) => {
  'id': id,
  'created_time': _stamp(second),
  'from': {'id': from},
  'to': {
    'data': [
      {'id': to},
    ],
  },
};

_Row _thread(
  List<_Row> messages, {
  String id = 't_1',
  String page = '101',
  int second = 0,
}) => {
  'id': id,
  'updated_time': _stamp(second),
  'participants': {
    'data': [
      {'id': page},
      {'id': '901', 'name': 'Private name'},
    ],
  },
  'messages': {'data': messages},
};

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200);

class _Vault extends MessengerVault {
  final pages = <String, String>{'o': '101', 'c': '102'};

  @override
  Future<MessengerLink?> read(String account, String branch) async {
    final page = pages[branch];
    if (account != 'cashier' || page == null) return null;
    return MessengerLink(pageId: page, pageName: 'Page', token: 'mock-$page');
  }
}

class _Fixture {
  final vault = _Vault();
  final alerts = <MessengerAlert>[];
  final polls = <String>[];
  final requests = <http.Request>[];
  final rows = <String, List<_Row>>{};
  final status = <String, int>{};
  final delayed = <String, Completer<http.Response>>{};
  final identities = <String, String>{};

  _Fixture(WidgetTester t) : _origin = t.binding.clock.now(), _tester = t;

  final DateTime _origin;
  final WidgetTester _tester;

  late final service = MessengerAlerts(
    account: 'cashier',
    branchIds: ['o', 'c'],
    vault: vault,
    onAlert: alerts.add,
    clock: () => _start.add(_tester.binding.clock.now().difference(_origin)),
    create: (token) => MessengerApi.alerts(token, client: MockClient(_handle)),
  );

  Future<http.Response> _handle(http.Request req) async {
    requests.add(req);
    final page = req.headers['authorization']!.split('-').last;
    if (req.url.path == '/v27.0/me') {
      return _ok({
        'id': identities[page] ?? page,
        'name': 'Page',
        'category': 'Example',
      });
    }
    polls.add(page);
    final pending = delayed[page];
    if (pending != null) return pending.future;
    if (status.containsKey(page)) return http.Response('{}', status[page]!);
    return _ok({'data': rows[page] ?? []});
  }
}

void main() {
  test('Monitor reads metadata only, accepts only verified 1:1 inbound IDs, and cannot send', () async {
    final requests = <http.Request>[];
    final api = MessengerApi.alerts(
      'mock-secret',
      client: MockClient((request) async {
        requests.add(request);
        return _ok({
          'data': [
            _thread([
              {..._message('valid'), 'message': 'Private text'},
              _message('outgoing', from: '101', to: '901'),
              _message('wrong-party', from: '500'),
              _message('wrong-page', to: '102'),
              {
                ..._message('group'),
                'to': {
                  'data': [
                    {'id': '101'},
                    {'id': '102'},
                  ],
                },
              },
            ]),
            _thread([
              {..._message('bad-date'), 'created_time': 'broken'},
              _message('bad id'),
              _message('attachment'),
            ], id: 't_2'),
            {
              ..._thread([_message('group-thread')]),
              'participants': {
                'data': [
                  {'id': '101'},
                  {'id': '901'},
                  {'id': '500'},
                ],
              },
            },
            {
              ..._thread([_message('malformed')]),
              'updated_time': 'broken',
            },
          ],
        });
      }),
    );
    addTearDown(api.close);
    final inbox = await api.inbox('101');
    expect(inbox.threads, hasLength(2));
    expect(inbox.threads.expand((t) => t.incoming.map((m) => m.id)), [
      'valid',
      'attachment',
    ]);
    for (final thread in inbox.threads) {
      expect(thread.name, isEmpty);
      expect(thread.snippet, isEmpty);
    }
    await expectLater(api.messages('t_1'), throwsA(isA<MessengerException>()));
    await expectLater(
      api.sendText(pageId: '101', recipientId: '901', text: 'do not send'),
      throwsA(isA<MessengerException>()),
    );
    expect(requests, hasLength(1));
    expect(requests.single.method, 'GET');
    expect(
      requests.single.url.queryParameters['fields'],
      'id,updated_time,participants,messages.limit(5){id,created_time,from,to}',
    );
    expect(requests.single.url.toString(), isNot(contains('mock-secret')));
  });

  testWidgets(
    'Silent baseline, same-second burst, no old-thread replay or self alert',
    (t) async {
      final f = _Fixture(t);
      f.rows['101'] = [
        _thread([_message('old', second: -50)]),
      ];
      f.service.start('o');
      await t.pump();
      expect(f.polls, ['101']);
      expect(f.alerts, isEmpty);
      f.rows['101'] = [
        _thread([
          _message('page-reply', from: '101', to: '901'),
          _message('new-2', second: -50),
          _message('new-1', second: -50),
          _message('new-1', second: -50),
          _message('older', second: -51),
        ]),
        _thread([_message('old-displaced', second: -1000)], id: 't_2'),
        _thread([_message('new-chat')], id: 't_3'),
      ];
      await t.pump(_interval);
      await t.pump(_interval);
      expect(f.alerts.map((a) => a.messageId), ['new-1', 'new-2', 'new-chat']);
      final alert = f.alerts.last;
      expect(
        [alert.branch, alert.pageId, alert.threadId, alert.customerId],
        ['o', '101', 't_3', '901'],
      );
      f.rows['101'] = [
        _thread([_message('old', second: -50)]),
      ];
      await t.pump(_interval);
      expect(f.alerts, hasLength(3));
      expect(f.requests.every((req) => req.method == 'GET'), isTrue);
      f.service.close();
    },
  );

  testWidgets(
    'Simultaneous Pages isolate duplicate IDs, token errors and disconnects',
    (t) async {
      final f = _Fixture(t);
      f.service
        ..start('o')
        ..start('c')
        ..start('unknown');
      await t.pump();
      expect(f.polls, unorderedEquals(['101', '102']));
      for (final id in ['101', '102']) {
        f.rows[id] = [
          _thread([_message('same-id', to: id, second: 1)], page: id),
        ];
      }
      await t.pump(_interval);
      expect(f.alerts.map((a) => a.branch), unorderedEquals(['o', 'c']));
      f.status['101'] = 401;
      await t.pump(_interval);
      f.polls.clear();
      f.rows['102'] = [
        _thread([_message('other-page', to: '102', second: 51)], page: '102'),
      ];
      await t.pump(_interval);
      expect(f.polls, ['102']);
      expect(f.alerts.last.messageId, 'other-page');
      f.vault.pages.remove('c');
      await t.pump(_interval);
      expect(f.polls, ['102']);
      f.service.close();
    },
  );

  testWidgets(
    'Missing credentials and wrong Page stop before reading threads, relink starts immediately',
    (t) async {
      final f = _Fixture(t);
      f.vault.pages.remove('c');
      f.identities['101'] = '999';
      f.service
        ..start('o')
        ..start('c');
      await t.pump();
      await t.pump(const Duration(minutes: 2));
      expect(f.requests, hasLength(1));
      expect(f.polls, isEmpty);
      f.vault.pages['c'] = '102';
      f.service.start('c');
      await t.pump();
      expect(f.polls, ['102']);
      f.service.close();
    },
  );

  testWidgets(
    'A transient failure and a rate limit back off without replaying the baseline',
    (t) async {
      final f = _Fixture(t);
      f.rows['101'] = [
        _thread([_message('old')]),
      ];
      f.service.start('o');
      await t.pump();
      f.status['101'] = 503;
      await t.pump(_interval);
      await t.pump(const Duration(seconds: 39));
      expect(f.polls, hasLength(2));
      f.status['101'] = 429;
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 119));
      expect(f.polls, hasLength(3));
      f.status.clear();
      f.rows['101'] = [
        _thread([_message('new', second: 40), _message('old')]),
      ];
      await t.pump(const Duration(seconds: 1));
      expect(f.alerts.single.messageId, 'new');
      await t.pump(_interval);
      expect(f.polls, hasLength(5));
      expect(f.alerts, hasLength(1));
      f.service.close();
    },
  );

  testWidgets(
    'Stop, relink and close discard in-flight polls and cancel timers',
    (t) async {
      final f = _Fixture(t);
      f.service.start('o');
      await t.pump();
      final late = f.delayed['101'] = Completer<http.Response>();
      await t.pump(_interval);
      expect(f.polls, hasLength(2));
      f.delayed.clear();
      f.service.start('o');
      await t.pump();
      expect(f.polls, hasLength(3));
      late.complete(
        _ok({
          'data': [
            _thread([_message('stale', second: 15)]),
          ],
        }),
      );
      await t.pump();
      expect(f.alerts, isEmpty);
      f.service.stop('o');
      await t.pump(_interval);
      expect(f.polls, hasLength(3));
      f.service.start('o');
      await t.pump();
      f.service.close();
      f.service.start('o');
      await t.pump(const Duration(minutes: 10));
      expect(f.polls, hasLength(4));
      expect(f.alerts, isEmpty);
    },
  );
}
