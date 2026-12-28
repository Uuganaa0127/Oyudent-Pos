import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:win32/win32.dart' as win;

/// Only fixed local launch targets and official installer links are allowed.
/// A successful launch does not imply the model server is ready.
class OllamaLaunch {
  static const _channel = MethodChannel('oyudent/ollama-launch');

  static Future<bool> start() async {
    try {
      if (Platform.isMacOS) {
        return await _channel.invokeMethod<bool>('start') == true;
      }
      if (!Platform.isWindows) return false;
      final local = Platform.environment['LOCALAPPDATA'];
      if (local == null || !RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(local))
        return false;
      final app = File('$local\\Programs\\Ollama\\ollama app.exe');
      if (!await app.exists()) return false;
      await Process.start(
        app.path,
        const [],
        workingDirectory: app.parent.path,
        runInShell: false,
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Ask the default browser to download the installer. Never run it here.
  static Future<bool> installer() async {
    try {
      if (Platform.isMacOS) {
        return await _channel.invokeMethod<bool>('installer') == true;
      }
      if (!Platform.isWindows) return false;
      return await Isolate.run(_openWindowsDownload);
    } catch (_) {
      return false;
    }
  }

  static bool _openWindowsDownload() => using((arena) {
    final url = 'https://ollama.com/download/OllamaSetup.exe'.toNativeUtf16(
      allocator: arena,
    );
    return win.ShellExecute(
          0,
          'open'.toNativeUtf16(allocator: arena),
          url,
          nullptr,
          nullptr,
          win.SW_SHOWNORMAL,
        ) >
        32;
  });
}
