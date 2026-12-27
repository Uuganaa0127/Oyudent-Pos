import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Optional Windows fallback for a local GGUF without an Ollama server.
/// Only the runtime in the installed Unsloth directory is executed. Model
/// folders can contain unrelated binaries and never become the working dir.
class SocialGguf {
  // Read both messages from a pipe. Only static flags and the runtime path
  // appear in the Windows command line. No prompt file or interactive session.
  static const _cli = r'''
import ctypes as c, json, os, sys
root = os.path.abspath(sys.argv[1])
data = json.load(sys.stdin.buffer)
with os.add_dll_directory(root):
    backend = c.CDLL(os.path.join(root, 'ggml.dll'))
    backend.ggml_backend_load_all_from_path.argtypes = [c.c_char_p]
    backend.ggml_backend_load_all_from_path(root.encode('utf-8'))
    lib = c.CDLL(os.path.join(root, 'llama-cli-impl.dll'))
    run = getattr(lib, '?llama_cli@@YAHHPEAPEAD@Z')
    run.argtypes = [c.c_int, c.POINTER(c.c_char_p)]
    args = ['llama-cli', '--offline', '--log-disable', '--no-escape',
            '--no-mmproj', '--single-turn', '--simple-io', '--no-display-prompt',
            '--color', 'off', '--no-warmup', '--reasoning', 'off',
            '-c', '4096', '-ngl', '99', '-t', '3', '-n', '80', '--temp', '0',
            '-m', data['path'], '--grammar', data['grammar'],
            '-sys', data['instructions'], '-p', data['payload']]
    argv = (c.c_char_p * (len(args)+1))(*(s.encode('utf-8') for s in args), None)
    sys.exit(run(len(args), argv))
''';

  static ({String bin, String python})? get _runtime {
    final home = Platform.environment['USERPROFILE'];
    if (!Platform.isWindows || home == null) return null;
    final bin = '$home/.unsloth/llama.cpp/build/bin/Release';
    if (!File('$bin/llama-cli-impl.dll').existsSync() ||
        !File('$bin/ggml.dll').existsSync()) {
      return null;
    }
    for (final path in [
      '$home/AppData/Roaming/uv/python/cpython-3.13-windows-x86_64-none/python.exe',
      '$home/.unsloth/studio/unsloth_studio/Scripts/python.exe',
    ]) {
      if (File(path).existsSync()) return (bin: bin, python: path);
    }
    return null;
  }

  static bool get supported => _runtime != null;
  static const _failure = FormatException('Local GGUF classification failed.');
  static const _intents = [
    'price',
    'stock',
    'both',
    'alternative',
    'details',
    'unclear',
  ];
  static const _questions = [
    'none',
    'quantity',
    'size',
    'shade',
    'product',
    'compare',
  ];

  Process? _worker;
  bool _closed = false;
  bool _running = false;

  void close() {
    _closed = true;
    _worker?.kill();
  }

  Future<String> classify({
    required String path,
    required String instructions,
    required String payload,
    required int itemCount,
  }) async {
    final runtime = _runtime;
    if (_closed ||
        _running ||
        runtime == null ||
        itemCount < 0 ||
        itemCount > 64 ||
        !RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) ||
        !path.toLowerCase().endsWith('.gguf') ||
        path.substring(2).contains(':') ||
        !File(path).existsSync() ||
        payload.trim().isEmpty ||
        payload.length > 32000) {
      throw _failure;
    }

    final skus = ['NONE', for (int i = 1; i <= itemCount; i++) '$i'];
    // Each grammar alternative is a quoted JSON string, including the two
    // quote characters that must appear in the generated response.
    String choices(List<String> options) =>
        options.map((s) => jsonEncode(jsonEncode(s))).join(' | ');
    final grammar = [
      r'root ::= "{\"sku\":" sku ",\"intent\":" intent ",\"follow_up\":" follow "}"',
      'sku ::= ${choices(skus)}',
      'intent ::= ${choices(_intents)}',
      'follow ::= ${choices(_questions)}',
    ].join('\n');
    _running = true;
    try {
      final process = await Process.start(
        runtime.python,
        ['-I', '-B', '-S', '-c', _cli, runtime.bin],
        workingDirectory: runtime.bin,
        includeParentEnvironment: false,
        environment: {
          for (final key in [
            'SystemRoot',
            'WINDIR',
            'TEMP',
            'TMP',
            'USERPROFILE',
            'LOCALAPPDATA',
            'APPDATA',
          ])
            if (Platform.environment[key] case final value?) key: value,
          'HF_HUB_OFFLINE': '1',
        },
      );
      _worker = process;
      final output = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      unawaited(process.stderr.drain<void>());
      if (_closed) throw _failure;
      process.stdin.add(
        utf8.encode(
          jsonEncode({
            'path': path,
            'payload': payload,
            'instructions': instructions,
            'grammar': grammar,
          }),
        ),
      );
      final code = await process.stdin
          .close()
          .then((_) => process.exitCode)
          .timeout(const Duration(seconds: 90));
      _worker = null;
      if (_closed || code != 0) throw _failure;
      final line = const LineSplitter()
          .convert(await output)
          .map((s) => s.trim())
          .where((s) => s.startsWith('{') && s.endsWith('}'))
          .single;
      final data = jsonDecode(line);
      if (_closed ||
          data is! Map ||
          data.length != 3 ||
          !skus.contains(data['sku']) ||
          !_intents.contains(data['intent']) ||
          !_questions.contains(data['follow_up'])) {
        throw _failure;
      }
      return jsonEncode(data);
    } catch (_) {
      // Never echo process output, model text or customer data to the UI.
      throw _failure;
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
