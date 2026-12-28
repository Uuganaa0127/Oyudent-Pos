import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/ollama_pull.dart';
import 'package:oyudent_pos/services/social_ai.dart';

OllamaPull pullStream(Stream<List<int>> stream, {int status = 200}) =>
    OllamaPull.forTesting(
      MockClient.streaming(
        (request, body) async => http.StreamedResponse(stream, status),
      ),
    );

void main() {
  test(
    'only the fixed loopback manifest is sent, parses split NDJSON',
    () async {
      final client = OllamaPull.forTesting(
        MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.toString(), 'http://127.0.0.1:11434/api/pull');
          expect(request.followRedirects, isFalse);
          expect(request.maxRedirects, 0);
          expect(jsonDecode(request.body), {
            'model': 'qwen3:1.7b',
            'stream': true,
          });
          return http.Response('{"status":"success"}', 200);
        }),
      );
      final progress = <double?>[];
      await client.download(progress.add);
      expect(progress, [1.0]);
      client.close();
      final data = utf8.encode(
        '{"status":"manifest"}\r\n{"status":"татах","total":40,"completed":10}\n{"status":"layer","total":40,"completed":40}\n{"status":"success"}\n',
      );
      final stream = pullStream(
        Stream.fromIterable(data.map((byte) => [byte])),
      );
      progress.clear();
      await stream.download(progress.add);
      expect(progress, [null, 0.25, 0.99, 1.0]);
      stream.close();
    },
  );

  test('rejects redirects, errors, malformed or oversized samples and premature EOF', () async {
    for (final (status, body) in [
      (302, '{"status":"success"}'),
      (200, '{"error":"PRIVATE"}'),
      (200, '{"status":"success"}\n{"error":"PRIVATE"}'),
      (200, '{"status":"downloading"}'),
      (200, '[]'),
      (200, 'broken'),
      (200, 'x' * 16385),
      (200, ''),
    ]) {
      final pull = pullStream(Stream.value(utf8.encode(body)), status: status);
      final progress = <double?>[];
      await expectLater(
        pull.download(progress.add),
        throwsA(
          isA<OllamaFailure>().having(
            (e) => e.message,
            'message',
            isNot(contains('PRIVATE')),
          ),
        ),
      );
      expect(progress, isNot(contains(1.0)));
      pull.close();
    }
  });

  test('close interrupts a stalled stream and prevents reuse', () async {
    final events = StreamController<List<int>>();
    final started = Completer<void>();
    final pull = pullStream(events.stream);
    final result = pull.download((_) {
      if (!started.isCompleted) started.complete();
    });
    events.add(utf8.encode('{"status":"starting"}\n'));
    await started.future;
    await expectLater(pull.download((_) {}), throwsA(isA<OllamaFailure>()));
    final check = expectLater(result, throwsA(isA<OllamaFailure>()));
    pull.close();
    await check;
    expect(events.hasListener, isFalse);
    await events.close();
    await expectLater(pull.download((_) {}), throwsA(isA<OllamaFailure>()));
  });
}
