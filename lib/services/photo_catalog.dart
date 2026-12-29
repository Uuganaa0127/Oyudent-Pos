import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'photo_memory.dart';
import 'product_image.dart';
import 'social_catalog.dart';

/// Separate, rebuildable reference cache. Only the product URL digest and
/// descriptor are stored. A changed catalog URL automatically invalidates it.
class PhotoCatalog {
  PhotoCatalog(this.file, {http.Client? client})
    : _client = client ?? http.Client();
  final File file;
  final http.Client _client;
  bool _closed = false;
  Completer<void>? _abort;
  void close() {
    _closed = true;
    _abort?.complete();
    _client.close();
  }

  static bool allowed(String? value) {
    if (value == null || value.length > 2048) return false;
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.userInfo.isEmpty &&
        uri.port == 443 &&
        (uri.host == 'oyudent.com' || uri.host.endsWith('.oyudent.com'));
  }

  Map<String, String> load(List<SocialItem> items) {
    final result = <String, String>{};
    try {
      if (!file.existsSync() || file.lengthSync() > 8 * 1024 * 1024)
        return result;
      final map = jsonDecode(file.readAsStringSync()) as Map;
      for (final url in _urls(items)) {
        final value = map[photoDigest(url)];
        if (value is String && ProductImage.validFingerprint(value))
          result[url] = value;
      }
    } catch (_) {
      // A damaged cache never prevents stock or learned example lookups.
    }
    return result;
  }

  Set<String> _urls(List<SocialItem> items) =>
      items.map((p) => p.imageUrl).whereType<String>().where(allowed).toSet();

  Future<String> _fetch(String url) async {
    final request = http.AbortableRequest(
      'GET',
      Uri.parse(url),
      abortTrigger: _abort!.future,
    )..followRedirects = false;
    final response = await _client.send(request);
    const max = 8 * 1024 * 1024;
    if (response.statusCode != 200 || (response.contentLength ?? 0) > max) {
      await response.stream.listen(null).cancel();
      throw const FormatException();
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (_closed || data.length + chunk.length > max)
        throw const FormatException();
      data.add(chunk);
    }
    return ProductImage.reference(data.takeBytes());
  }

  /// Explicit, incremental catalog preparation, never triggered by a chat.
  Future<int> update(
    List<SocialItem> items,
    void Function(int, int) progress,
  ) async {
    final urls = _urls(items);
    final cache = load(items);
    int done = cache.length;
    progress(done, urls.length);
    void save() {
      file.parent.createSync(recursive: true);
      final temp = File('${file.path}.$pid.tmp');
      temp.writeAsStringSync(
        jsonEncode({
          for (final e in cache.entries) photoDigest(e.key): e.value,
        }),
      );
      temp.renameSync(file.path);
    }

    for (final url in urls) {
      if (_closed) break;
      if (cache.containsKey(url)) continue;
      final abort = _abort = Completer<void>();
      try {
        cache[url] = await _fetch(url).timeout(const Duration(seconds: 12));
      } on TimeoutException {
        if (!abort.isCompleted) abort.complete();
      } catch (_) {
        // Unsupported and missing product photos can be retried on next update.
      } finally {
        _abort = null;
      }
      progress(++done, urls.length);
      if (done % 50 == 0) save();
    }
    save();
    return cache.length;
  }
}
