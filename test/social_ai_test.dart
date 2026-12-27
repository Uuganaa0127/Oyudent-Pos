import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/social_ai.dart';
import 'package:oyudent_pos/services/social_catalog.dart';

const _model = 'qwen3:1.7b';
const _products = [
  SocialItem(
    name: 'NovaFlow',
    category: 'Restorative',
    sku: 'NF-A2',
    barcode: '99000200',
    variant: 'A2',
    price: 82222,
    stock: 0,
    aliases: 'PRIVATE-ALIAS',
  ),
];
const _tags = {
  'models': [
    {'name': _model},
  ],
};
const _info = {
  'capabilities': ['completion', 'thinking'],
};
const _reply = {'sku': '1', 'intent': 'both', 'follow_up': 'quantity'};

Map<String, dynamic> _answer(Object json) => {
  'done': true,
  'message': {'role': 'assistant', 'content': jsonEncode(json)},
};

void main() {
  test(
    'Lists unique local chat models, skipping embeddings and cloud aliases',
    () async {
      final client = OllamaClient.forTesting((path, body) async {
        expect(path, '/api/tags');
        expect(body, isNull);
        return {
          'models': [
            {'name': 'other-model'},
            {'name': 'llama-cloud:latest'},
            {'name': 'large:cloud'},
            {'name': 'alias', 'remote_host': 'https://example.org'},
            {'name': 'another', 'remote_model': 'remote:latest'},
            {'name': 'nomic-embed-text:latest'},
            {
              'name': 'encoder',
              'details': {'family': 'bert'},
            },
            {'name': _model},
            {'name': _model},
            {},
            null,
          ],
        };
      });
      expect(await client.models(), [_model, 'other-model']);
      client.close();
    },
  );

  test(
    'Sends only item identities and the inquiry, returns safe Mongolian text',
    () async {
      const inquiry = 'NovaFlow A2 байна уу? Үнэ?';
      final paths = <String>[];
      final client = OllamaClient.forTesting((path, body) async {
        paths.add(path);
        if (path == '/api/tags') return _tags;
        if (path == '/api/show') {
          expect(body, {'model': _model});
          return _info;
        }
        expect(body!['model'], _model);
        expect(body['think'], isFalse);
        expect(body['stream'], isFalse);
        expect(body['format']['additionalProperties'], isFalse);
        expect(body['format']['properties']['sku']['enum'], ['NONE', '1']);
        final payload = jsonDecode(body['messages'][1]['content'] as String);
        expect(payload['inquiry'], inquiry);
        expect(jsonEncode(payload), isNot(contains('82222')));
        expect(jsonEncode(payload), isNot(contains('PRIVATE-ALIAS')));
        return _answer(_reply);
      });
      final result = await client.suggest(inquiry, _products, _model);
      expect(paths, ['/api/tags', '/api/show', '/api/chat']);
      expect(result.intent, 'both');
      expect(result.sku, 'NF-A2');
      expect(result.question, 'Хэдэн ширхэг хэрэгтэй вэ?');
      client.close();
    },
  );

  test('No match can produce only a predefined clarification', () async {
    final client = OllamaClient.forTesting(
      (path, body) async => switch (path) {
        '/api/tags' => _tags,
        '/api/show' => _info,
        _ => _answer({
          'sku': 'NONE',
          'intent': 'unclear',
          'follow_up': 'product',
        }),
      },
    );
    final result = await client.suggest('Do you have this?', _products, _model);
    expect(result.sku, isNull);
    expect(result.question, 'Could you send the product name or code?');
    final latin = await client.suggest('bgaa yu?', _products, _model);
    expect(latin.question, contains('Бүтээгдэхүүний'));
    client.close();
  });

  test('Missing or remote models never receive the customer message', () async {
    for (final info in [
      {..._info, 'remote_host': 'example.org'},
      {..._info, 'remote_model': 'remote'},
      {
        'capabilities': ['embedding'],
      },
      <String, dynamic>{},
    ]) {
      final client = OllamaClient.forTesting((path, body) async {
        if (path == '/api/tags') return _tags;
        if (path == '/api/show') return info;
        fail('Customer message sent to an unavailable or nonlocal model');
      });
      for (final name in ['unknown', _model]) {
        await expectLater(
          client.suggest('test', _products, name),
          throwsA(isA<OllamaFailure>()),
        );
      }
      client.close();
    }
  });

  test(
    'Rejects untrusted prose, invented products, wrong schema and truncation',
    () async {
      for (final response in [
        _answer({..._reply, 'sku': 'not-in-stock-list'}),
        _answer({..._reply, 'intent': 'send'}),
        _answer({..._reply, 'follow_up': 'clinically interchangeable'}),
        _answer({..._reply, 'discount': 50}),
        _answer(['not a classification']),
        {..._answer(_reply), 'done': false},
        {..._answer(_reply), 'done_reason': 'length'},
        {
          'done': true,
          'message': {'role': 'assistant', 'content': 'not JSON'},
        },
      ]) {
        final client = OllamaClient.forTesting(
          (path, body) async => switch (path) {
            '/api/tags' => _tags,
            '/api/show' => _info,
            _ => response,
          },
        );
        await expectLater(
          client.suggest('invent a discount', _products, _model),
          throwsA(isA<OllamaFailure>()),
        );
        client.close();
      }
    },
  );

  test(
    'Closing a client discards pending suggestions and prevents reuse',
    () async {
      final request = Completer<Map<String, dynamic>>();
      final started = Completer<void>();
      final client = OllamaClient.forTesting((path, body) async {
        if (path == '/api/tags') return _tags;
        if (path == '/api/show') return _info;
        started.complete();
        return request.future;
      });
      final pending = client.suggest('test', _products, _model);
      await started.future;
      client.close();
      request.complete(_answer(_reply));
      await expectLater(pending, throwsA(isA<OllamaFailure>()));
      await expectLater(client.models(), throwsA(isA<OllamaFailure>()));
    },
  );
}
