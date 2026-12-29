import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/messenger_api.dart';

const _token = 'test-only-page-token';
const _page = {
  'id': '101',
  'name': 'Жишээ хуудас',
  'category': 'Product/service',
};
const _customer = {'id': '202', 'name': 'Хэрэглэгч'};
const _time = '2026-12-27T08:30:00+0800';
const _text = 'Сайн байна уу? A2 үнэ?';
const _thread = {
  'id': 't_12',
  'updated_time': _time,
  'participants': {
    'data': [_customer, _page],
  },
  'messages': {
    'data': [
      {'message': _text},
    ],
  },
};
const _message = {
  'id': 'm_1',
  'created_time': _time,
  'from': _customer,
  'to': {
    'data': [_page],
  },
  'message': _text,
};

http.Response _json(Object value, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), status);

MessengerApi _fixture(MockClientHandler handle, {String token = _token}) {
  final api = MessengerApi(token, client: MockClient(handle));
  addTearDown(api.close);
  return api;
}

Future<String> _send(MessengerApi api) =>
    api.sendText(pageId: '101', recipientId: '202', text: 'Сайн байна уу! 😊');
Matcher _fails(String code) => throwsA(
  isA<MessengerException>()
      .having((e) => e.code, 'error code', code)
      .having((e) => e.toString(), 'sanitized error', isNot(contains(_token))),
);

void main() {
  test('Uses the private bearer header, reads only Messenger, never follows paging links', () async {
    final requests = <http.Request>[];
    final api = _fixture((r) async {
      requests.add(r);
      return switch (requests.length) {
        1 => _json(_page),
        2 => _json({
          'data': [
            _thread,
            {
              ..._thread,
              'participants': {
                'data': [
                  _page,
                  _customer,
                  {'id': '303'},
                ],
              },
            },
            {
              ..._thread,
              'participants': {
                'data': [
                  _customer,
                  {'id': '303'},
                ],
              },
            },
            {
              ..._thread,
              'participants': {
                'data': [_page, _page],
              },
            },
            {..._thread, 'id': '../page'},
          ],
          'paging': {
            'next': 'https://untrusted.invalid/?access_token=private',
            'cursors': {'after': 'ab+c/d=='},
          },
        }),
        _ => _json({
          'data': [],
          'paging': {
            'cursors': {'after': 'unused'},
          },
        }),
      };
    });
    final page = await api.identify();
    expect(page.id, '101');
    expect(page.name, 'Жишээ хуудас');
    final inbox = await api.inbox(page.id);
    final thread = inbox.threads.single;
    expect(thread.id, 't_12');
    expect(thread.customerId, '202');
    expect(thread.name, 'Хэрэглэгч');
    expect(thread.snippet, _text);
    expect(thread.updated, DateTime.utc(2026, 12, 27, 0, 30));
    expect(inbox.after, 'ab+c/d==');
    final remaining = await api.inbox(page.id, after: inbox.after);
    expect(remaining.threads, isEmpty);
    expect(remaining.after, isNull);
    expect(requests, hasLength(3));
    expect(requests[0].url.path, '/v27.0/me');
    expect(requests[0].url.queryParameters['fields'], contains('category'));
    expect(requests[1].url.path, '/v27.0/101/conversations');
    expect(requests[1].url.queryParameters['platform'], 'MESSENGER');
    expect(requests[2].url.queryParameters['after'], 'ab+c/d==');
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.url.origin, 'https://graph.facebook.com');
      expect(request.headers['authorization'], 'Bearer $_token');
      expect(request.url.toString(), isNot(contains(_token)));
      expect(request.url.queryParameters, isNot(contains('access_token')));
    }
  });

  test('A user profile cannot be used as a Page identity', () async {
    final api = _fixture((_) async => _json(_customer));
    await expectLater(api.identify(), _fails('auth'));
  });

  test('Rejects invalid path IDs, cursors, bearer syntax and invalid replies before transport', () async {
    int calls = 0;
    Future<http.Response> handler(http.Request request) async {
      calls++;
      return _json(_page);
    }

    final api = _fixture(handler);
    for (final id in [
      '',
      '..',
      '1/../../me',
      'a%2fb',
      'me?access_token=x',
      'x#f',
      '1\n2',
    ]) {
      await expectLater(api.messages(id), _fails('invalid'));
      await expectLater(api.inbox(id), _fails('invalid'));
    }
    await expectLater(
      api.inbox('101', after: 'abc&access_token=q'),
      _fails('invalid'),
    );
    for (final token in ['', 'token\r\nheader: override']) {
      await expectLater(
        _fixture(handler, token: token).identify(),
        _fails('auth'),
      );
    }
    for (final text in ['  ', 'x' * 2001]) {
      await expectLater(
        api.sendText(pageId: '101', recipientId: '202', text: text),
        _fails('invalid'),
      );
    }
    await expectLater(
      api.sendText(pageId: '101', recipientId: '101', text: 'test'),
      _fails('invalid'),
    );
    api.close();
    await expectLater(_send(api), _fails('auth'));
    expect(calls, 0);
  });

  test('Messages are newest first with server order for ties, media-only rows retained', () async {
    late http.Request request;
    final api = _fixture((r) async {
      request = r;
      return _json({
        'data': [
          _message,
          {
            ..._message,
            'id': 'm_2',
            'message': null,
            'created_time': '2026-12-27T00:32:00+0000',
          },
          {
            ..._message,
            'id': 'm_3',
            'from': _page,
            'to': {
              'data': [_customer],
            },
            'message': 'sent',
            'created_time': '2026-12-27T00:32:00Z',
          },
        ],
      });
    });
    final history = await api.messages('t_12');
    expect(request.url.path, '/v27.0/t_12/messages');
    expect(
      request.url.queryParameters['fields'],
      'id,created_time,from,to,message,attachments{image_data}',
    );
    expect(history.map((m) => m.id), ['m_2', 'm_3', 'm_1']);
    expect(history.first.text, isEmpty);
    expect(history[1].senderId, '101');
    expect(history[1].recipientId, '202');
    expect(history.last.text, _text);
    expect(history.last.created, DateTime.utc(2026, 12, 27, 0, 30));
  });

  test(
    'A broken newest message never makes a stale customer message actionable',
    () async {
      for (final change in [
        {'id': 'm_1'},
        {
          'to': {
            'data': [_page, _customer],
          },
        },
        {'from': null},
        {'created_time': '2026-02-30T09:00:00Z'},
        {'created_time': '2026-12-27T08:30:00'},
        {'message': 4},
      ]) {
        final api = _fixture(
          (_) async => _json({
            'data': [
              {..._message, 'id': 'm_2', ...change},
              _message,
            ],
          }),
        );
        await expectLater(api.messages('t_12'), _fails('invalid'));
      }
    },
  );

  test('One RESPONSE POST sends exactly the approved Unicode text to the selected PSID', () async {
    final requests = <http.Request>[];
    final api = _fixture((r) async {
      requests.add(r);
      return _json({'message_id': 'm_result', 'recipient_id': '202'});
    });
    expect(await _send(api), 'm_result');
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.followRedirects, isFalse);
    expect(
      request.url.toString(),
      'https://graph.facebook.com/v27.0/101/messages',
    );
    expect(request.headers['authorization'], 'Bearer $_token');
    expect(jsonDecode(utf8.decode(request.bodyBytes)), {
      'messaging_type': 'RESPONSE',
      'recipient': {'id': '202'},
      'message': {'text': 'Сайн байна уу! 😊'},
    });
  });

  test('No automatic retries on uncertain delivery, redirects or wrong acknowledgements', () async {
    for (final reply in <http.Response?>[
      null,
      http.Response(
        '',
        307,
        headers: {'location': 'https://untrusted.invalid'},
      ),
      http.Response('bad JSON', 200),
      _json({
        'error': {'code': 1},
      }, 503),
      _json({'recipient_id': '202'}),
      _json({'recipient_id': '303', 'message_id': 'm_result'}),
      _json({'recipient_id': '202', 'message_id': ''}),
    ]) {
      int calls = 0;
      final api = _fixture((_) async {
        calls++;
        if (reply == null) throw http.ClientException('$_token dropped');
        return reply;
      });
      await expectLater(_send(api), _fails('uncertain'));
      expect(calls, 1);
    }
  });

  test('Graph failures preserve only local error codes', () async {
    for (final (status, code, expected) in [
      (400, 190, 'auth'),
      (400, 200, 'permission'),
      (403, 10, 'permission'),
      (400, 613, 'rate'),
      (429, 80006, 'rate'),
      (400, 100, 'rejected'),
    ]) {
      final api = _fixture(
        (_) async => _json({
          'error': {'code': code, 'message': '$_token must not leak'},
        }, status),
      );
      await expectLater(api.inbox('101'), _fails(expected));
      await expectLater(_send(api), _fails(expected));
    }
    final offline = _fixture(
      (_) async => throw http.ClientException('$_token disconnected'),
    );
    await expectLater(offline.messages('t_12'), _fails('offline'));
  });

  testWidgets(
    'An unacknowledged send times out once, with no later success or repeat',
    (tester) async {
      final response = Completer<http.Response>();
      int calls = 0;
      final api = _fixture((_) async {
        calls++;
        return response.future;
      });
      final waiting = expectLater(_send(api), _fails('uncertain'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 21));
      await waiting;
      response.complete(
        _json({'message_id': 'm_result', 'recipient_id': '202'}),
      );
      await tester.pump();
      expect(calls, 1);
    },
  );
}
