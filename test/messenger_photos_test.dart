import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/messenger_api.dart';

const _token = 'private-page-token';
const _photo =
    'https://scontent.xx.fbcdn.net/path/img.jpg?oh=private-signature';
const _preview = 'https://cdn.fbsbx.com/photos/preview.jpg';
const _message = {
  'id': 'm_1',
  'created_time': '2026-12-27T00:30:00Z',
  'from': {'id': '202'},
  'to': {
    'data': [
      {'id': '101'},
    ],
  },
};
const _unsafe = [
  'http://scontent.xx.fbcdn.net/photo.jpg',
  'https://cdn.fbsbx.com:8080/photo.jpg',
  'https://scontent.xx.fbcdn.net.evil.example/photo.jpg',
  'https://fakefbcdn.net/photo.jpg',
  'https://localhost/photo.jpg',
  'https://127.0.0.1/photo.jpg',
  'file:///photo.jpg',
  'https://user:pass@cdn.fbsbx.com/photo.jpg',
  'https://cdn.fbsbx.com@evil.example/photo.jpg',
  'https://cdn.fbsbx.com/photo.jpg?access%5ftoken=secret',
  'https://cdn.fbsbx.com/photo.jpg?x=%FF',
];

MessengerApi _fixture(http.Client client) {
  final api = MessengerApi(_token, client: client);
  addTearDown(api.close);
  return api;
}

Matcher _fails(String code) => throwsA(
  isA<MessengerException>()
      .having((e) => e.code, 'error code', code)
      .having(
        (e) => e.toString(),
        'sanitized error',
        isNot(contains('private')),
      ),
);

void main() {
  test(
    'Media-only messages expose validated image URLs without fetching them',
    () async {
      final requests = <http.Request>[];
      final api = _fixture(
        MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'data': [
                {
                  ..._message,
                  'attachments': {
                    'data': [
                      for (final url in _unsafe)
                        {
                          'image_data': {'url': url},
                        },
                      {
                        'image_data': {'url': _photo, 'preview_url': _preview},
                      },
                      {
                        'image_data': {'url': _photo},
                      },
                      {
                        'image_data': {
                          'url': 'invalid',
                          'preview_url': _preview,
                        },
                      },
                      {
                        'image_data': {
                          'url': 'https://cdn.fbsbx.com/sticker.png',
                          'render_as_sticker': true,
                        },
                      },
                      {'file_url': 'https://cdn.fbsbx.com/unrelated'},
                      {'image_data': 7},
                      null,
                    ],
                  },
                },
                {
                  ..._message,
                  'id': 'm_2',
                  'message': 'Which product?',
                  'attachments': 'bad',
                },
              ],
            }),
            200,
          );
        }),
      );
      final messages = await api.messages('t_123');
      expect(
        requests.single.url.queryParameters['fields'],
        contains('attachments{image_data}'),
      );
      expect(requests.single.headers['Authorization'], 'Bearer $_token');
      expect(messages.first.text, isEmpty);
      expect(messages.first.photos.map((u) => u.toString()), [
        _photo,
        _preview,
      ]);
      expect(messages.last.text, 'Which product?');
      expect(messages.last.photos, isEmpty);
    },
  );

  test(
    'Unsupported attachment fields retry the text-only GET, never a rate limit',
    () async {
      final fields = <String>[];
      final api = _fixture(
        MockClient((request) async {
          fields.add(request.url.queryParameters['fields']!);
          return switch (fields.length) {
            1 => http.Response('{"error":{"code":100}}', 400),
            2 => http.Response(
              jsonEncode({
                'data': [_message],
              }),
              200,
            ),
            _ => http.Response('', 429),
          };
        }),
      );
      expect((await api.messages('t_123')).single.photos, isEmpty);
      expect(fields.last, 'id,created_time,from,to,message');
      await expectLater(api.messages('t_123'), _fails('rate'));
      expect(fields, hasLength(3));
    },
  );

  test(
    'Fetching a photo does not send Page credentials or enable redirects',
    () async {
      final requests = <http.Request>[];
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDw'
        'AEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final api = _fixture(
        MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(
            png,
            200,
            headers: {'content-type': 'image/png; charset=binary'},
          );
        }),
      );
      expect(await api.photo(Uri.parse(_photo)), orderedEquals(png));
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.toString(), _photo);
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(request.headers['Authorization'], isNull);
      expect(request.headers.toString(), isNot(contains(_token)));
    },
  );

  test(
    'Disallowed URLs, alert-only and closed clients never fetch photos',
    () async {
      int calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('', 400);
      });
      final api = _fixture(client);
      for (final url in _unsafe) {
        await expectLater(api.photo(Uri.parse(url)), _fails('invalid'));
      }
      final alerts = MessengerApi.alerts(_token, client: client);
      await expectLater(alerts.photo(Uri.parse(_photo)), _fails('permission'));
      alerts.close();
      api.close();
      await expectLater(api.photo(Uri.parse(_photo)), _fails('auth'));
      expect(calls, 0);
    },
  );

  test('Redirects, signature mismatch, non-image bytes and oversized streams fail safely', () async {
    final responses = [
      http.Response('', 302, headers: {'location': _preview}),
      http.Response.bytes(
        [255, 216, 255, 0],
        200,
        headers: {'content-type': 'image/png'},
      ),
      http.Response('<html/>', 200, headers: {'content-type': 'image/jpeg'}),
      http.Response('<svg/>', 200, headers: {'content-type': 'image/svg+xml'}),
    ];
    for (final response in responses) {
      final api = _fixture(MockClient((_) async => response));
      await expectLater(api.photo(Uri.parse(_photo)), _fails('invalid'));
    }
    final large = _fixture(
      MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          Stream<List<int>>.fromIterable([
            [255, 216, 255],
            Uint8List(8 * 1024 * 1024),
          ]),
          200,
          headers: {'content-type': 'image/jpeg'},
        ),
      ),
    );
    await expectLater(large.photo(Uri.parse(_photo)), _fails('invalid'));
    final offline = _fixture(
      MockClient((r) async => throw http.ClientException(r.url.toString())),
    );
    await expectLater(offline.photo(Uri.parse(_photo)), _fails('offline'));
  });
}
