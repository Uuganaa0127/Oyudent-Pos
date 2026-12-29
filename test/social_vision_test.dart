import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oyudent_pos/services/social_ai.dart';

const _model = 'local-vision:latest';
const _tags = {
  'models': [
    {'name': _model},
  ],
};
const _info = {
  'capabilities': ['completion', 'vision', 'thinking'],
};
const _label = {
  'brand': 'VITA',
  'name': ' VM LC ',
  'ref': 'NF-100',
  'barcode': '0 123456 789012',
  'shade': 'A2',
  'size': '2 г',
  'description': 'Blue and white box',
};
final _jpeg = image.encodeJpg(image.Image(width: 8, height: 8));

Map<String, dynamic> _reply(Object data) => {
  'done': true,
  'message': {'role': 'assistant', 'content': jsonEncode(data)},
};

void main() {
  test('Only installed, local, vision-capable models appear', () async {
    final client = OllamaClient.forTesting((path, body) async {
      if (path == '/api/tags') {
        return {
          'models': [
            {'name': 'text'},
            {'name': 'alias'},
            {'name': 'unavailable'},
            {'name': 'vision:cloud'},
            {'name': 'external', 'remote_model': 'other'},
            {'name': _model},
            {'name': _model},
          ],
        };
      }
      expect(path, '/api/show');
      expect(body!.keys, ['model']);
      return switch (body['model']) {
        _model => _info,
        'text' => {
          'capabilities': ['completion'],
        },
        'alias' => {..._info, 'remote_host': 'host'},
        'unavailable' => throw const OllamaFailure('unavailable'),
        _ => fail('Unexpected metadata request'),
      };
    });
    addTearDown(client.close);
    expect(await client.visionModels(), [_model]);
  });

  test(
    'One JPEG goes to a rechecked model for structured label hints',
    () async {
      final paths = <String>[];
      final client = OllamaClient.forTesting((path, body) async {
        paths.add(path);
        if (path == '/api/tags') return _tags;
        if (path == '/api/show') {
          expect(body, {'model': _model});
          return _info;
        }
        expect(path, '/api/chat');
        expect(body!['model'], _model);
        expect(body['stream'], isFalse);
        expect(body['think'], isFalse);
        expect(body['format']['additionalProperties'], isFalse);
        expect(body['format']['required'], _label.keys);
        final messages = body['messages'] as List;
        expect(messages, hasLength(2));
        expect(messages.first['role'], 'system');
        expect(messages.last['role'], 'user');
        expect(messages.last['images'], [base64Encode(_jpeg)]);
        return _reply(_label);
      });
      addTearDown(client.close);
      final label = await client.readProductLabel(_jpeg, _model);
      expect(paths, ['/api/tags', '/api/show', '/api/chat']);
      expect(label.name, 'VM LC');
      expect(label.brand, 'VITA');
      expect(label.ref, 'NF-100');
      expect(label.barcode, '0123456789012');
      expect(label.shade, 'A2');
      expect(label.size, '2 г');
      expect(label.description, 'Blue and white box');
    },
  );

  test(
    'Replaced, remote, text-only and missing models never get a photo',
    () async {
      for (final info in [
        {..._info, 'remote_model': 'remote'},
        {..._info, 'cloud': true},
        {
          ..._info,
          'details': {'remote_host': 'host'},
        },
        {
          'capabilities': ['completion'],
        },
        {
          'capabilities': ['vision'],
        },
        <String, dynamic>{},
      ]) {
        var changed = false;
        final client = OllamaClient.forTesting((path, body) async {
          if (path == '/api/tags') return _tags;
          if (path == '/api/show') return changed ? info : _info;
          fail('Photo sent to an unverified model');
        });
        addTearDown(client.close);
        expect(await client.visionModels(), [_model]);
        changed = true;
        for (final name in [_model, 'missing']) {
          await expectLater(
            client.readProductLabel(_jpeg, name),
            throwsA(isA<OllamaFailure>()),
          );
        }
      }
    },
  );

  test(
    'Rejects a missing, truncated, or oversized JPEG before requests',
    () async {
      final client = OllamaClient.forTesting(
        (_, _) async => fail('Unexpected request'),
      );
      addTearDown(client.close);
      for (final bytes in [
        Uint8List(0),
        Uint8List(128),
        _jpeg.sublist(0, _jpeg.length - 2),
        Uint8List(4 * 1024 * 1024 + 1)
          ..setRange(0, 3, _jpeg)
          ..setRange(4 * 1024 * 1024 - 1, 4 * 1024 * 1024 + 1, [255, 217]),
      ]) {
        await expectLater(
          client.readProductLabel(bytes, _model),
          throwsA(isA<OllamaFailure>()),
        );
      }
    },
  );

  test('Invalid or truncated label data is never returned to the UI', () async {
    for (final result in [
      _reply({..._label, 'extra': 'price'}),
      _reply({..._label, 'size': 3}),
      _reply({..._label, 'brand': 'b' * 65}),
      _reply({..._label, 'name': 'injected\ntext'}),
      _reply({..._label, 'ref': 'A\u202eB'}),
      _reply({..._label, 'description': 'https://example.org'}),
      _reply({..._label, 'barcode': '123A567'}),
      _reply({'name': 'incomplete'}),
      {..._reply(_label), 'done_reason': 'length'},
      {..._reply(_label), 'done': false},
      {
        'done': true,
        'message': {'role': 'assistant', 'content': 'plain text'},
      },
    ]) {
      final client = OllamaClient.forTesting(
        (path, body) async => switch (path) {
          '/api/tags' => _tags,
          '/api/show' => _info,
          _ => result,
        },
      );
      addTearDown(client.close);
      await expectLater(
        client.readProductLabel(_jpeg, _model),
        throwsA(isA<OllamaFailure>()),
      );
    }
  });

  test('Closing the client discards a pending photo result', () async {
    final started = Completer<void>();
    final response = Completer<Map<String, dynamic>>();
    final client = OllamaClient.forTesting((path, body) async {
      if (path == '/api/tags') return _tags;
      if (path == '/api/show') return _info;
      started.complete();
      return response.future;
    });
    final pending = client.readProductLabel(_jpeg, _model);
    await started.future;
    client.close();
    response.complete(_reply(_label));
    await expectLater(pending, throwsA(isA<OllamaFailure>()));
    await expectLater(client.visionModels(), throwsA(isA<OllamaFailure>()));
  });
}
