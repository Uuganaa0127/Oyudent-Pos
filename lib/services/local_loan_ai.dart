import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Run Unsloth's local CLI for anonymous counts or filtered column labels.
/// This CLI ships as a DLL, so isolate it in a short-lived Python process.
/// No server, chat history, customer data, model downloads or writable script.
class LocalLoanAi {
  static bool get installed {
    try {
      _runtime();
      return true;
    } on Exception {
      return false;
    }
  }

  static const _cli = r'''
import ctypes as c, os, sys
root = os.path.abspath(sys.argv[1])
with os.add_dll_directory(root):
    backend = c.CDLL(os.path.join(root, 'ggml.dll'))
    backend.ggml_backend_load_all_from_path.argtypes = [c.c_char_p]
    backend.ggml_backend_load_all_from_path(root.encode('utf-8'))
    lib = c.CDLL(os.path.join(root, 'llama-cli-impl.dll'))
    run = getattr(lib, '?llama_cli@@YAHHPEAPEAD@Z')
    run.argtypes = [c.c_int, c.POINTER(c.c_char_p)]
    args = ['llama-cli', *sys.argv[2:]]
    argv = (c.c_char_p * (len(args)+1))(*(s.encode('utf-8') for s in args), None)
    sys.exit(run(len(args), argv))
''';
  Process? _worker;
  bool _running = false;
  bool _cancelled = false;
  static const _failure =
      'Дотоод AI ажилласангүй. Загвар болон сул санах ойг шалгана уу.';

  void cancel() {
    if (!_running || _cancelled) return;
    _cancelled = true;
    _worker?.kill();
  }

  void _check() {
    if (_cancelled) throw const FormatException('AI шалгалтыг цуцаллаа.');
  }

  Future<String> review({
    required int contracts,
    required int rows,
    required int scheduleErrors,
    required int dateErrors,
    required int missingPayments,
    required int otherIssues,
  }) async {
    final counts = {
      'SCHEDULE': scheduleErrors,
      'DATE': dateErrors,
      'MISSING': missingPayments,
      'OTHER': otherIssues,
    };
    if (contracts <= 0 || rows < 0 || counts.values.any((n) => n < 0)) {
      throw const FormatException('Шалгах гэрээний тоог нягтална уу.');
    }
    final priorities = {
      if (scheduleErrors > 0)
        'SCHEDULE': 'Эхлээд төлбөрийн хуваарийн зөрүүг эх гэрээтэй тулгана уу.',
      if (dateErrors > 0)
        'DATE': 'Эхлээд гэрээ болон төлөлтийн огноог нягтална уу.',
      if (missingPayments > 0)
        'MISSING': 'Эхлээд төлөлтийн дутуу мэдээллийг эх баримттай тулгана уу.',
      if (otherIssues > 0)
        'OTHER': 'Эхлээд бусад анхааруулгатай бүртгэлийг нягтална уу.',
      if (counts.values.every((n) => n == 0))
        'CLEAR': 'Хураангуйд зөрчил тэмдэглэгдээгүй. Эх баримттай тулгана уу.',
    };

    final prompt =
        'Pick one document check for staff to review first. '
        'Choose a nonzero issue considering prevalence and risk of misunderstanding. '
        'If all counts are zero return CLEAR. Reply with the category code only. '
        'Contracts=$contracts, rows=$rows, issues=${jsonEncode(counts)}.';
    return priorities[await _choose(prompt, priorities.keys)]!;
  }

  /// Only anonymous, pre-screened header pairs are supplied by the Word
  /// parser. The model can select one option or decline, never provide values.
  Future<int?> pickSchedule(List<({String due, String amount})> pairs) async {
    if (pairs.isEmpty || pairs.length > 12) return null;
    final choices = {
      for (final (i, pair) in pairs.indexed)
        'S${i + 1}': [pair.due, pair.amount],
    };
    final choice = await _choose(
      'Pick the pair of loan schedule headers for [due date, installment amount due]. '
      'Exclude already paid amounts, payment receipts, balances, fees and signing dates. '
      'Choose NONE if unclear. Answer only with a code such as S1 or NONE. '
      'Options: ${jsonEncode(choices)}',
      [...choices.keys, 'NONE'],
    );
    return choice == 'NONE' ? null : int.parse(choice.substring(1)) - 1;
  }

  static ({String bin, File model, File python}) _runtime() {
    final home = Platform.environment['USERPROFILE'];
    if (!Platform.isWindows || home == null) {
      throw const FormatException(
        'Дотоод AI суулгасан Windows компьютер шаардлагатай.',
      );
    }
    final bin = '$home/.unsloth/llama.cpp/build/bin/Release';
    final python = [
      File(
        '$home/AppData/Roaming/uv/python/cpython-3.13-windows-x86_64-none/python.exe',
      ),
      File('$home/.unsloth/studio/unsloth_studio/Scripts/python.exe'),
    ].where((f) => f.existsSync()).firstOrNull;
    final snapshots = Directory(
      '$home/.cache/huggingface/hub/models--unsloth--gemma-4-E2B-it-GGUF/snapshots',
    );
    if (!File('$bin/llama-cli-impl.dll').existsSync() ||
        !snapshots.existsSync() ||
        python == null) {
      throw const FormatException(
        'Unsloth болон Gemma 4 E2B загварын суулгацыг шалгана уу.',
      );
    }
    final model = snapshots
        .listSync()
        .whereType<Directory>()
        .map((d) => File('${d.path}/gemma-4-E2B-it-UD-Q4_K_XL.gguf'))
        .where((f) => f.existsSync())
        .firstOrNull;
    if (model == null)
      throw const FormatException('Gemma 4 E2B загвар энэ компьютерт алга.');
    return (bin: bin, model: model, python: python);
  }

  Future<String> _choose(String prompt, Iterable<String> codes) async {
    if (_running) throw const FormatException('AI шалгалт үргэлжилж байна.');
    _running = true;
    _cancelled = false;
    try {
      final (:bin, :model, :python) = _runtime();
      final allowed = codes.map((key) => '"$key"').join(' | ');
      final process = await Process.start(
        python.path,
        [
          '-I',
          '-B',
          '-S',
          '-c',
          _cli,
          bin,
          '--offline',
          '-m',
          model.path,
          '--single-turn',
          '--simple-io',
          '--no-display-prompt',
          '--color',
          'off',
          '--no-warmup',
          '--reasoning',
          'off',
          '-c',
          '1024',
          '-ngl',
          '99',
          '-t',
          '3',
          '-n',
          '12',
          '--temp',
          '0',
          '-p',
          prompt,
          '--grammar',
          'root ::= $allowed',
        ],
        workingDirectory: bin,
        includeParentEnvironment: false,
        environment: {
          for (final e in Platform.environment.entries)
            if (!e.key.toUpperCase().startsWith('LLAMA_')) e.key: e.value,
          'HF_HUB_OFFLINE': '1',
        },
      );
      _worker = process;
      final output = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      unawaited(process.stderr.drain<void>());
      if (_cancelled) process.kill();
      final code = await process.exitCode.timeout(const Duration(seconds: 90));
      _worker = null;
      _check();
      if (code != 0) throw const FormatException(_failure);
      // Accept exactly one constrained category. Never surface free-form model
      // output or infer that a missing payment record means money is owed.
      final matches = const LineSplitter()
          .convert(await output)
          .map((s) => s.trim())
          .where(codes.contains)
          .toList();
      _check();
      if (matches.length != 1)
        throw const FormatException('AI хариуг баталгаажуулж чадсангүй.');
      return matches.single;
    } on TimeoutException {
      throw const FormatException(
        'AI шалгалтын хугацаа хэтэрлээ. Дахин оролдоно уу.',
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      _check();
      throw const FormatException(_failure);
    } finally {
      final process = _worker;
      if (process != null) {
        process.kill();
        await process.exitCode;
        _worker = null;
      }
      _running = false;
    }
  }
}
