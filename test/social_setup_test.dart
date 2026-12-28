import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/ollama_pull.dart';
import 'package:oyudent_pos/services/social_ai.dart';
import 'package:oyudent_pos/services/social_setup.dart';

class _LocalSetup {
  final stages = <AiStage>[];
  final actions = <String>[];
  final progress = <double?>[];
  final models = <String>[OllamaPull.model];
  int offlineChecks = 0;
  bool installed = true;
  bool registerDownload = true;
  String intent = 'price', sku = '1';
  final waiting = Completer<void>();
  Completer<void>? pause;
  Map<String, dynamic>? chat;

  late final setup = SocialSetup(
    update: (stage, name, fraction) {
      stages.add(stage);
      if (stage == AiStage.pull) progress.add(fraction);
    },
    launch: () async {
      actions.add('launch');
      return installed;
    },
    installer: () async {
      actions.add('install');
      return true;
    },
    wait: () async {
      actions.add('wait');
      if (!waiting.isCompleted) waiting.complete();
      await pause?.future;
    },
    pull: OllamaPull.forTesting(
      MockClient((request) async {
        actions.add('pull');
        if (registerDownload) models.add(OllamaPull.model);
        return http.Response(
          '{"status":"downloading","total":4,"completed":2}\n{"status":"success"}\n',
          200,
        );
      }),
    ),
    client: OllamaClient.forTesting((path, body) async {
      switch (path) {
        case '/api/tags':
          if (offlineChecks > 0) {
            offlineChecks--;
            throw const OllamaFailure('Offline');
          }
          return {
            'models': [
              for (final name in models) {'name': name},
            ],
          };
        case '/api/show':
          return {
            'capabilities': ['completion'],
          };
        case '/api/chat':
          actions.add('test');
          chat = body;
          return {
            'done': true,
            'message': {
              'role': 'assistant',
              'content': jsonEncode({
                'sku': sku,
                'intent': intent,
                'follow_up': 'none',
              }),
            },
          };
        default:
          throw StateError('Unexpected route');
      }
    }),
  );
}

void main() {
  late _LocalSetup local;
  setUp(() {
    local = _LocalSetup();
  });
  tearDown(() => local.setup.close());

  test(
    'starts an unavailable server, waits, then checks the existing model',
    () async {
      local.offlineChecks = 2;
      expect(await local.setup.run(), OllamaPull.model);
      expect(local.actions, ['launch', 'wait', 'wait', 'test']);
      expect(local.stages, [
        AiStage.check,
        AiStage.start,
        AiStage.test,
        AiStage.ready,
      ]);
    },
  );

  test(
    'waits for installation before pulling and checks downloaded model',
    () async {
      local.installed = false;
      local.offlineChecks = 2;
      local.models.clear();
      expect(await local.setup.run(), OllamaPull.model);
      expect(local.actions, [
        'launch',
        'install',
        'wait',
        'wait',
        'pull',
        'test',
      ]);
      expect(
        local.stages,
        containsAllInOrder([
          AiStage.install,
          AiStage.pull,
          AiStage.test,
          AiStage.ready,
        ]),
      );
      expect(local.progress, containsAllInOrder([0.5, 1.0]));
      expect(local.chat?['model'], OllamaPull.model);
      final payload = jsonDecode(
        local.chat!['messages'][1]['content'] as String,
      );
      expect(payload['inquiry'], 'What is the price of NovaFlow A2?');
      expect(payload['catalog'], hasLength(1));
      expect(payload['catalog'][0][3], 'TEST-A2');
    },
  );

  test(
    'reuses preferred installed model without download or second run',
    () async {
      local.models.add('qwen3:4b');
      expect(
        await local.setup.run(preferred: OllamaPull.model),
        OllamaPull.model,
      );
      expect(local.chat?['model'], OllamaPull.model);
      expect(await local.setup.run(), isNull);
      expect(local.actions, ['test']);
    },
  );

  test('download must result in an installed local chat model', () async {
    local.models.clear();
    local.registerDownload = false;
    expect(await local.setup.run(), isNull);
    expect(local.actions, ['pull']);
    expect(local.stages.last, AiStage.pullFailed);
  });

  for (final (sku, intent) in [('1', 'stock'), ('NONE', 'price')]) {
    test('wrong model test result ($sku, $intent) cannot mark ready', () async {
      local.sku = sku;
      local.intent = intent;
      expect(await local.setup.run(), isNull);
      expect(local.stages.last, AiStage.testFailed);
      expect(local.stages, isNot(contains(AiStage.ready)));
    });
  }

  test(
    'close during startup suppresses all later work and status changes',
    () async {
      local.offlineChecks = 1;
      final gate = local.pause = Completer<void>();
      final run = local.setup.run();
      await local.waiting.future;
      local.setup.close();
      gate.complete();
      expect(await run, isNull);
      expect(await local.setup.run(), isNull);
      expect(local.stages, [AiStage.check, AiStage.start]);
      expect(local.actions, ['launch', 'wait']);
    },
  );

  test('installer stays disabled if user opted out', () async {
    local.offlineChecks = 1;
    local.installed = false;
    expect(await local.setup.run(allowInstaller: false), isNull);
    expect(local.actions, ['launch']);
    expect(local.stages.last, AiStage.startFailed);
  });
}
