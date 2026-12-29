import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as im;
import 'package:oyudent_pos/services/ollama_pull.dart';
import 'package:oyudent_pos/services/photo_catalog.dart';
import 'package:oyudent_pos/services/photo_memory.dart';
import 'package:oyudent_pos/services/product_image.dart';
import 'package:oyudent_pos/services/social_ai.dart';
import 'package:oyudent_pos/services/social_catalog.dart';

const _url = 'https://admin.oyudent.com/catalog/1.png?v=1';
const _changed = 'https://admin.oyudent.com/catalog/1.png?v=2';
const _shared = 'https://oyudent.com/catalog/2.png';

SocialItem _item(String? url, [String sku = 'SKU-1']) =>
    SocialItem(name: 'Example', sku: sku, stock: 1, price: 500, imageUrl: url);

final _blue = im.encodePng(
  im.Image(width: 32, height: 24)..clear(im.ColorRgb8(10, 15, 200)),
);
final _red = im.encodePng(
  im.Image(width: 32, height: 24)..clear(im.ColorRgb8(200, 15, 10)),
);

File _tempCache() {
  final temp = Directory.systemTemp.createTempSync('pos_photo_catalog_');
  addTearDown(() => temp.deleteSync(recursive: true));
  return File('${temp.path}/cache/catalog.json');
}

PhotoCatalog _catalog(File cache, MockClientHandler handler) {
  final catalog = PhotoCatalog(cache, client: MockClient(handler));
  addTearDown(catalog.close);
  return catalog;
}

void main() {
  test(
    'URL descriptors are built once, persisted and invalidated by a URL change',
    () async {
      final file = _tempCache();
      final requests = <http.Request>[];
      Future<http.Response> fetch(http.Request request) async {
        requests.add(request);
        return http.Response.bytes(
          request.url.toString() == _changed ? _red : _blue,
          200,
          headers: {'content-type': 'image/png'},
        );
      }

      final catalog = _catalog(file, fetch);
      final items = [_item(_url), _item(_shared), _item(_shared, 'SKU-2')];
      final progress = <(int, int)>[];
      void record(int done, int total) => progress.add((done, total));

      expect(catalog.load(items), isEmpty);
      expect(requests, isEmpty);
      expect(await catalog.update(items, record), 2);
      expect(progress, [(0, 2), (1, 2), (2, 2)]);
      expect(requests.map((r) => r.url.toString()), [_url, _shared]);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], isNull);
        expect(request.bodyBytes, isEmpty);
      }

      final blue = (await ProductImage.prepare(_blue)).fingerprint;
      final red = (await ProductImage.prepare(_red)).fingerprint;
      expect(red, isNot(blue));
      expect(jsonDecode(file.readAsStringSync()), {
        photoDigest(_url): blue,
        photoDigest(_shared): blue,
      });

      final reopened = _catalog(file, fetch);
      progress.clear();
      expect(reopened.load(items), {_url: blue, _shared: blue});
      expect(await reopened.update(items, record), 2);
      expect(progress, [(2, 2)]);
      expect(requests, hasLength(2));

      final updated = [_item(_changed), _item(_shared)];
      expect(reopened.load(updated), {_shared: blue});
      progress.clear();
      expect(await reopened.update(updated, record), 2);
      expect(progress, [(1, 2), (2, 2)]);
      expect(requests.map((r) => r.url.toString()), [_url, _shared, _changed]);
      expect(reopened.load(updated), {_changed: red, _shared: blue});
      expect(reopened.load(items), {_shared: blue});
    },
  );

  test('Only HTTPS Oyudent catalog origins can be indexed', () async {
    final unsupported = [
      null,
      '',
      '/relative.png',
      'http://admin.oyudent.com/a',
      'https://admin.oyudent.com:8443/a',
      'https://user:pass@oyudent.com/a',
      'https://oyudent.com@unrelated.example/a',
      'https://oyudent.com.example/a',
      'https://fakeoyudent.com/a',
      'https://127.0.0.1/photo',
      'file:///tmp/photo',
      'https://oyudent.com/${"x" * 2050}',
    ];
    int requests = 0;
    final catalog = _catalog(_tempCache(), (request) async {
      requests++;
      return http.Response.bytes(_blue, 200);
    });
    final items = unsupported.map(_item).toList();
    expect(await catalog.update(items, (_, _) {}), 0);
    expect(requests, 0);
    expect(catalog.load(items), isEmpty);
  });

  test('Invalid caches are recoverable. Failed downloads retry without repeating successes', () async {
    final file = _tempCache()..createSync(recursive: true);
    final requests = <http.Request>[];
    var retry = false;
    final catalog = _catalog(file, (request) async {
      requests.add(request);
      if (!retry) {
        switch (request.url.path) {
          case '/redirect':
            return http.Response.bytes(
              _red,
              302,
              headers: {'location': _shared},
            );
          case '/missing':
            return http.Response.bytes(_red, 404);
          case '/invalid':
            return http.Response('not a photo', 200);
          case '/offline':
            throw http.ClientException('offline');
        }
      }
      return http.Response.bytes(
        _blue,
        200,
        headers: {'content-type': 'image/png'},
      );
    });
    final items = [
      for (final path in ['redirect', 'missing', 'invalid', 'offline'])
        _item('https://oyudent.com/$path'),
      _item(_shared),
    ];
    file.writeAsStringSync('{broken');
    expect(catalog.load(items), isEmpty);
    file.writeAsStringSync(
      jsonEncode({photoDigest(_shared): 'bad fingerprint'}),
    );
    expect(catalog.load(items), isEmpty);
    expect(await catalog.update(items, (_, _) {}), 1);
    expect(catalog.load(items).keys, [_shared]);
    expect(requests, hasLength(5));
    retry = true;
    expect(await catalog.update(items, (_, _) {}), 5);
    expect(requests, hasLength(9));
    expect(requests.where((r) => r.url.toString() == _shared), hasLength(1));
  });

  test('Vision download requests only the fixed local manifest and waits for success', () async {
    final requests = <http.Request>[];
    final pull = OllamaPull.forTesting(
      MockClient((request) async {
        requests.add(request);
        return http.Response(
          '{"status":"pulling","total":100,"completed":60}\n'
          '{"status":"pulling","total":100,"completed":100}\n'
          '{"status":"success"}\n',
          200,
        );
      }),
    );
    addTearDown(pull.close);
    final progress = <double?>[];
    await pull.download(progress.add, vision: true);
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.toString(), 'http://127.0.0.1:11434/api/pull');
    expect(request.followRedirects, isFalse);
    expect(request.maxRedirects, 0);
    expect(jsonDecode(request.body), {'model': 'qwen3-vl:2b', 'stream': true});
    expect(progress, [0.6, 0.99, 1.0]);
  });

  test(
    'Vision download refuses redirects and truncated or rejected transfers',
    () async {
      for (final response in [
        http.Response('{"status":"success"}', 302),
        http.Response('{"status":"pulling","total":2,"completed":2}', 200),
        http.Response('{"error":"sensitive"}', 200),
      ]) {
        final pull = OllamaPull.forTesting(MockClient((_) async => response));
        addTearDown(pull.close);
        final progress = <double?>[];
        await expectLater(
          pull.download(progress.add, vision: true),
          throwsA(
            isA<OllamaFailure>().having(
              (e) => e.message,
              'failure',
              isNot(contains('sensitive')),
            ),
          ),
        );
        expect(progress, isNot(contains(1.0)));
      }
    },
  );
}
