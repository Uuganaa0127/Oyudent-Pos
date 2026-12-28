import 'dart:async';

import 'ollama_launch.dart';
import 'ollama_pull.dart';
import 'social_ai.dart';
import 'social_catalog.dart';

enum AiStage {
  check,
  start,
  install,
  pull,
  test,
  ready,
  startFailed,
  installFailed,
  pullFailed,
  testFailed,
}

/// Only runs after an operator action. No chat, branch, credential or real
/// inventory data can enter this setup flow.
class SocialSetup {
  SocialSetup({
    required this.update,
    OllamaClient? client,
    OllamaPull? pull,
    Future<bool> Function()? launch,
    Future<bool> Function()? installer,
    Future<void> Function()? wait,
  }) : _client = client ?? OllamaClient(),
       _pull = pull ?? OllamaPull(),
       _launch = launch ?? OllamaLaunch.start,
       _installer = installer ?? OllamaLaunch.installer,
       _wait = wait;

  final void Function(AiStage stage, String? model, double? progress) update;
  final OllamaClient _client;
  final OllamaPull _pull;
  final Future<bool> Function() _launch, _installer;
  final Future<void> Function()? _wait;
  Timer? _timer;
  Completer<void>? _pending;
  bool _closed = false, _started = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _pending?.complete();
    _pending = null;
    _pull.close();
    _client.close();
  }

  Future<void> _pause() async {
    if (_wait != null) return _wait();
    final pending = _pending = Completer<void>();
    _timer = Timer(const Duration(seconds: 2), () {
      _pending = null;
      pending.complete();
    });
    await pending.future;
  }

  Future<List<String>?> _tags() async {
    try {
      return await _client.models();
    } on OllamaFailure {
      return null;
    }
  }

  Future<List<String>?> _untilRunning(int checks) async {
    for (var i = 0; i < checks && !_closed; ++i) {
      await _pause();
      if (_closed) return null;
      final names = await _tags();
      if (names != null) return names;
    }
    return null;
  }

  /// Prefer a selected local chat model, or reuse an existing installation.
  /// Never open another installer just because startup was slow.
  Future<String?> run({
    String? preferred,
    bool useDefault = false,
    bool allowInstaller = true,
  }) async {
    if (_closed || _started) return null;
    _started = true;
    AiStage failed = AiStage.startFailed;
    String? chosen;
    void report(AiStage stage, [double? progress]) {
      if (!_closed) update(stage, chosen, progress);
    }

    try {
      report(AiStage.check);
      var names = await _tags();
      if (_closed) return null;
      if (names == null) {
        report(AiStage.start);
        final launched = await _launch();
        if (_closed) return null;
        if (launched) {
          names = await _untilRunning(25);
        } else if (allowInstaller) {
          failed = AiStage.installFailed;
          if (!await _installer()) {
            report(failed);
            return null;
          }
          if (_closed) return null;
          report(AiStage.install);
          names = await _untilRunning(300);
        }
        if (_closed) return null;
        if (names == null) {
          report(AiStage.startFailed);
          return null;
        }
      }
      chosen = useDefault || names.isEmpty
          ? OllamaPull.model
          : preferred != null && names.contains(preferred)
          ? preferred
          : names.first;
      if (!names.contains(chosen)) {
        failed = AiStage.pullFailed;
        report(AiStage.pull);
        await _pull.download((progress) => report(AiStage.pull, progress));
        if (_closed) return null;
        if (!(await _client.models()).contains(chosen)) {
          report(failed);
          return null;
        }
      }
      if (_closed) return null;
      failed = AiStage.testFailed;
      report(AiStage.test);
      final answer = await _client.suggest(
        'What is the price of NovaFlow A2?',
        const [
          SocialItem(
            name: 'NovaFlow',
            variant: 'A2',
            sku: 'TEST-A2',
            stock: 1,
            price: 0,
          ),
        ],
        chosen,
      );
      if (_closed) return null;
      if (answer.intent != 'price' || answer.sku != 'TEST-A2') {
        report(failed);
        return null;
      }
      report(AiStage.ready);
      return chosen;
    } catch (_) {
      report(failed);
      return null;
    }
  }
}
