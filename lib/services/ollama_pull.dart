import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'social_ai.dart';

/// Explicit model installation only. The daemon receives a fixed manifest
/// request and downloads the weights itself. No catalog or chat data is sent.
class OllamaPull {
  OllamaPull()
    : _client = IOClient(
        HttpClient()
          ..connectionTimeout = const Duration(seconds: 4)
          ..findProxy = (_) => 'DIRECT',
      );

  OllamaPull.forTesting(this._client);

  static const String visionModel = 'qwen3-vl:2b';
  static const String model = 'qwen3:1.7b';
  static const _cancelled = OllamaFailure('Ollama download cancelled.');
  static const _invalid = OllamaFailure(
    'Ollama returned invalid download progress.',
  );
  final http.Client _client;
  final _stop = Completer<void>();
  StreamIterator<String>? _lines;
  bool _running = false;

  void close() {
    if (_stop.isCompleted) return;
    _stop.complete();
    _client.close();
    unawaited(_lines?.cancel());
  }

  Future<void> download(
    void Function(double? progress) onProgress, {
    bool vision = false,
  }) async {
    if (_stop.isCompleted) throw _cancelled;
    if (_running) throw const OllamaFailure('Download already in progress.');
    _running = true;
    try {
      final request =
          http.AbortableRequest(
              'POST',
              Uri.http('127.0.0.1:11434', '/api/pull'),
              abortTrigger: _stop.future,
            )
            ..followRedirects = false
            ..maxRedirects = 0
            ..headers['Content-Type'] = 'application/json'
            ..body = jsonEncode({
              'model': vision ? visionModel : model,
              'stream': true,
            });
      final response = await Future.any<http.StreamedResponse>([
        _client.send(request),
        _stop.future.then<http.StreamedResponse>((_) => throw _cancelled),
      ]).timeout(const Duration(seconds: 90));
      if (_stop.isCompleted) throw _cancelled;
      if (response.statusCode != 200) {
        await response.stream.listen(null, onError: (_) {}).cancel();
        throw OllamaFailure(
          'Ollama download failed (HTTP ${response.statusCode}).',
        );
      }

      // Only NDJSON progress is returned here, never the model weights.
      int bytes = 0, lineBytes = 0;
      final lines = _lines = StreamIterator<String>(
        response.stream
            .map<List<int>>((chunk) {
              bytes += chunk.length;
              if (bytes > 32 * 1024 * 1024) throw _invalid;
              for (final byte in chunk) {
                lineBytes = byte == 10 ? 0 : lineBytes + 1;
                if (lineBytes > 16384) throw _invalid;
              }
              return chunk;
            })
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      final elapsed = Stopwatch()..start();
      bool success = false;
      double? last;
      bool reported = false;
      while (await lines.moveNext().timeout(const Duration(minutes: 2))) {
        if (_stop.isCompleted) throw _cancelled;
        if (elapsed.elapsed > const Duration(hours: 4))
          throw TimeoutException('pull');
        final line = lines.current.trim();
        if (line.isEmpty) continue;
        if (success) throw _invalid;
        final row = jsonDecode(line);
        if (row is! Map<String, dynamic>) throw _invalid;
        if (row.containsKey('error')) {
          throw const OllamaFailure(
            'Ollama could not download the model. Check internet access and free disk space.',
          );
        }
        final status = row['status'];
        if (status is! String || status.trim().isEmpty) throw _invalid;
        if (status == 'success') {
          success = true;
          continue;
        }
        final total = row['total'], done = row['completed'];
        // Ollama reports bytes per layer. A completed layer is not a
        // successful install. Reserve 100% for the final success record.
        final fraction = total is int && total > 0 && done is int && done >= 0
            ? (done / total).clamp(0.0, 0.99).toDouble()
            : null;
        if (!reported || fraction != last) onProgress(fraction);
        if (_stop.isCompleted) throw _cancelled;
        last = fraction;
        reported = true;
      }
      if (_stop.isCompleted) throw _cancelled;
      if (!success)
        throw const OllamaFailure('Ollama download ended before completion.');
      onProgress(1.0);
    } on OllamaFailure {
      rethrow;
    } on TimeoutException {
      close();
      throw const OllamaFailure('Ollama download timed out. Try again.');
    } on FormatException {
      throw _invalid;
    } catch (_) {
      if (_stop.isCompleted) throw _cancelled;
      throw const OllamaFailure(
        'Cannot reach Ollama on this computer. Start Ollama and retry.',
      );
    } finally {
      final lines = _lines;
      _lines = null;
      _running = false;
      await lines?.cancel();
    }
  }
}
