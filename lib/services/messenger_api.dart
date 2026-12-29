import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

typedef _Json = Map<String, dynamic>;

class MessengerPage {
  const MessengerPage({required this.id, required this.name});
  final String id, name;
}

class MessengerInbox {
  const MessengerInbox({required this.threads, this.after});
  final List<MessengerThread> threads;
  final String? after;
}

class MessengerThread {
  const MessengerThread({
    required this.id,
    required this.customerId,
    required this.name,
    required this.updated,
    this.snippet = '',
    this.incoming = const [],
  });
  final String id, customerId, name, snippet;
  final DateTime updated;

  /// Verified inbound message metadata, populated only for alert queries.
  final List<({String id, DateTime created})> incoming;
}

class MessengerMessage {
  const MessengerMessage({
    required this.id,
    required this.senderId,
    required this.recipientId,
    required this.created,
    required this.text,
    this.photos = const [],
  });
  final String id, senderId, recipientId, text;
  final DateTime created;

  /// Short-lived signed CDN URLs. Keep these in the open conversation only.
  final List<Uri> photos;
}

/// Graph errors and paging URLs can contain credentials. Only app-defined
/// error codes are returned to the UI.
class MessengerException implements Exception {
  const MessengerException(
    this.code, {
    this.graphCode,
    this.subcode,
    this.stage,
  });
  final int? graphCode, subcode;
  final String? stage;
  final String code;

  @override
  String toString() => 'MessengerException($code)';
}

const _invalid = MessengerException('invalid');
const _uncertain = MessengerException('uncertain');
const _auth = MessengerException('auth');
const _offline = MessengerException('offline');
final _numericId = RegExp(r'^[1-9][0-9]{0,31}$');
final _threadId = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.:=+-]{0,511}$');
final _cursor = RegExp(r'^[A-Za-z0-9_~.+/=-]{1,2048}$');
final _bearer = RegExp(r'^[A-Za-z0-9._~+/-]+=*$');
final _timestamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d'
  r'(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):?[0-5]\d)$',
);

String _id(Object? value) {
  if (value is! String || !_numericId.hasMatch(value)) throw _invalid;
  return value;
}

bool _messageId(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= 1024 &&
    !RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(value);

DateTime _date(Object? value) {
  if (value is! String) throw _invalid;
  final match = _timestamp.firstMatch(value);
  if (match == null) throw _invalid;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (month < 1 ||
      month > 12 ||
      day < 1 ||
      day > DateTime.utc(year, month + 1, 0).day) {
    throw _invalid;
  }
  return DateTime.tryParse(value)?.toUtc() ?? (throw _invalid);
}

List<dynamic> _rows(_Json json) {
  final rows = json['data'];
  if (rows is! List) throw _invalid;
  return rows;
}

final _photoHost = RegExp(r'^(?:[a-z0-9-]+\.)+(?:fbcdn\.net|fbsbx\.com)$');

bool _isPhotoUrl(Uri uri) {
  if (uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !_photoHost.hasMatch(uri.host) ||
      uri.hasFragment ||
      uri.toString().length > 8192) {
    return false;
  }
  try {
    return !uri.queryParameters.keys.any(
      (key) => key.toLowerCase() == 'access_token',
    );
  } on FormatException {
    return false;
  }
}

List<Uri> _photos(Object? attachments) {
  final rows = attachments is _Json ? attachments['data'] : null;
  if (rows is! List) return const [];
  final photos = <Uri>{};
  for (final row in rows.whereType<_Json>()) {
    final image = row['image_data'];
    if (image is! _Json || image['render_as_sticker'] == true) continue;
    for (final field in ['url', 'preview_url']) {
      final url = image[field];
      if (url is! String || url.length > 8192) continue;
      final uri = Uri.tryParse(url);
      if (uri != null && _isPhotoUrl(uri)) {
        photos.add(uri);
        break;
      }
    }
    if (photos.length == 30) break;
  }
  return List.unmodifiable(photos);
}

/// One Facebook Page session. The caller verifies the thread and obtains
/// approval for the exact outgoing text before invoking sendText.
class MessengerApi {
  MessengerApi(String token, {http.Client? client})
    : _alertsOnly = false,
      _token = token.trim(),
      _client = client ?? http.Client();

  /// Used by a separate, read-only background session. Never request message
  /// text, open a thread, or send a reply from this client.
  MessengerApi.alerts(String token, {http.Client? client})
    : _alertsOnly = true,
      _token = token.trim(),
      _client = client ?? http.Client();

  static const _version = 'v27.0';
  static const _timeout = Duration(seconds: 20);
  static const _maxBytes = 2 * 1024 * 1024;
  final String _token;
  final http.Client _client;
  final bool _alertsOnly;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close();
  }

  Future<MessengerPage> identify() async {
    // A personal token also has /me id and name. Require a Page-only field.
    final data = await _request('me', query: {'fields': 'id,name,category'});
    final name = data['name'];
    final category = data['category'];
    if (category is! String ||
        category.trim().isEmpty ||
        name is! String ||
        name.trim().isEmpty)
      throw _auth;
    return MessengerPage(id: _id(data['id']), name: name.trim());
  }

  Future<MessengerInbox> inbox(String pageId, {String? after}) async {
    if (after != null && !_cursor.hasMatch(after)) throw _invalid;
    _id(pageId);
    final data = await _request(
      '$pageId/conversations',
      query: {
        'platform': 'MESSENGER',
        'fields': _alertsOnly
            ? 'id,updated_time,participants,messages.limit(5){id,created_time,from,to}'
            : 'id,updated_time,participants,messages.limit(1){message}',
        'limit': '25',
        if (after != null) 'after': after,
      },
    );
    final threads = <MessengerThread>[];
    for (final row in _rows(data)) {
      if (row is! _Json) throw _invalid;
      final participants = row['participants'];
      if (participants is! _Json) continue;
      final people = participants['data'];
      if (people is! List ||
          people.length != 2 ||
          people.whereType<_Json>().length != 2 ||
          people.where((p) => p['id'] == pageId).length != 1)
        continue;
      final customer = people.firstWhere((p) => p['id'] != pageId) as _Json;
      final customerId = customer['id'];
      final id = row['id'];
      if (customerId is! String ||
          !_numericId.hasMatch(customerId) ||
          id is! String ||
          !_threadId.hasMatch(id))
        continue;
      final name = customer['name'];
      final preview = row['messages'];
      final recent = preview is _Json ? preview['data'] : null;
      if (_alertsOnly) {
        try {
          threads.add(
            MessengerThread(
              id: id,
              customerId: customerId,
              name: '',
              updated: _date(row['updated_time']),
              incoming: _incoming(recent, customerId, pageId),
            ),
          );
        } on MessengerException {
          // A malformed thread must not suppress other customers' alerts.
        }
        continue;
      }
      final latest = recent is List ? recent.firstOrNull : null;
      final text = latest is _Json ? latest['message'] : null;
      threads.add(
        MessengerThread(
          id: id,
          customerId: customerId,
          name: name is String && name.trim().isNotEmpty
              ? name.trim()
              : customerId,
          updated: _date(row['updated_time']),
          snippet: text is String ? text : '',
        ),
      );
    }
    // Use only a cursor. Never follow the paging URL, which can carry a token.
    final paging = data['paging'];
    final cursors = paging is _Json ? paging['cursors'] : null;
    final next = paging is _Json ? paging['next'] : null;
    final cursor = cursors is _Json ? cursors['after'] : null;
    return MessengerInbox(
      threads: List.unmodifiable(threads),
      after:
          next is String &&
              next.isNotEmpty &&
              cursor is String &&
              _cursor.hasMatch(cursor) &&
              cursor != after
          ? cursor
          : null,
    );
  }

  List<({String id, DateTime created})> _incoming(
    Object? rows,
    String customerId,
    String pageId,
  ) {
    if (rows is! List) return const [];
    final result = <({String id, DateTime created})>[];
    for (final item in rows.take(5)) {
      if (item is! _Json) continue;
      final id = item['id'];
      final from = item['from'];
      final to = item['to'];
      final targets = to is _Json ? to['data'] : null;
      if (id is! String ||
          !_messageId(id) ||
          from is! _Json ||
          from['id'] != customerId ||
          targets is! List ||
          targets.length != 1 ||
          targets.single is! _Json ||
          targets.single['id'] != pageId) {
        continue;
      }
      try {
        result.add((id: id, created: _date(item['created_time'])));
      } on MessengerException {
        // Skip invalid dates instead of treating them as new messages.
      }
    }
    return List.unmodifiable(result);
  }

  Future<List<MessengerMessage>> messages(String threadId) async {
    if (_alertsOnly) throw const MessengerException('permission');
    if (!_threadId.hasMatch(threadId)) throw _invalid;
    const fields = 'id,created_time,from,to,message';
    Future<_Json> read(String requested) => _request(
      '$threadId/messages',
      query: {'fields': requested, 'limit': '30'},
    );
    _Json data;
    try {
      data = await read('$fields,attachments{image_data}');
    } on MessengerException catch (error) {
      // Some Pages can read messages without access to attachment fields.
      if (error.graphCode != 100 && error.code != 'permission') rethrow;
      data = await read(fields);
    }
    final result = <MessengerMessage>[];
    final ids = <String>{};
    // Dropping a malformed message would make an older message look current.
    for (final row in _rows(data)) {
      if (row is! _Json) throw _invalid;
      final id = row['id'];
      final from = row['from'];
      final to = row['to'];
      final text = row['message'];
      if (id is! String ||
          !_messageId(id) ||
          !ids.add(id) ||
          from is! _Json ||
          to is! _Json ||
          (text != null && text is! String))
        throw _invalid;
      final targets = _rows(to);
      if (targets.length != 1 || targets.single is! _Json) throw _invalid;
      final sender = _id(from['id']);
      final recipient = _id(targets.single['id']);
      if (sender == recipient) throw _invalid;
      result.add(
        MessengerMessage(
          id: id,
          senderId: sender,
          recipientId: recipient,
          created: _date(row['created_time']),
          text: text as String? ?? '',
          photos: _photos(row['attachments']),
        ),
      );
    }
    // Graph timestamps can tie at second precision. Preserve the server's
    // original ordering in that case.
    final ordered = result.indexed.toList()
      ..sort((a, b) {
        final byDate = b.$2.created.compareTo(a.$2.created);
        return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
      });
    return List.unmodifiable(ordered.map((entry) => entry.$2));
  }

  /// Fetch a selected photo without ever forwarding the Page bearer header.
  Future<Uint8List> photo(Uri uri) async {
    if (_alertsOnly) throw const MessengerException('permission');
    if (_closed) throw _auth;
    if (!_isPhotoUrl(uri)) throw _invalid;
    final abort = Completer<void>();
    final request =
        http.AbortableRequest('GET', uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..maxRedirects = 0
          ..headers['Accept'] = 'image/jpeg,image/png,image/webp';
    try {
      final image = await _readPhoto(request).timeout(
        _timeout,
        onTimeout: () {
          abort.complete();
          throw _offline;
        },
      );
      if (_closed) throw _auth;
      return image;
    } on MessengerException {
      rethrow;
    } catch (_) {
      // A transport exception may contain the signed URL.
      throw _offline;
    }
  }

  Future<Uint8List> _readPhoto(http.Request request) async {
    const limit = 8 * 1024 * 1024;
    final response = await _client.send(request);
    final mime = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > limit ||
        !const {'image/jpeg', 'image/png', 'image/webp'}.contains(mime)) {
      await response.stream.listen(null).cancel();
      throw _invalid;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > limit) throw _invalid;
      bytes.add(chunk);
    }
    final image = bytes.takeBytes();
    final format = switch (image) {
      [0xff, 0xd8, 0xff, ...] => 'image/jpeg',
      [137, 80, 78, 71, 13, 10, 26, 10, ...] => 'image/png',
      [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => 'image/webp',
      _ => null,
    };
    if (format != mime) throw _invalid;
    return image;
  }

  Future<String> sendText({
    required String pageId,
    required String recipientId,
    required String text,
  }) async {
    if (_alertsOnly) throw const MessengerException('permission');
    _id(pageId);
    if (recipientId == pageId ||
        text.trim().isEmpty ||
        text.runes.length > 2000 ||
        utf8.decode(utf8.encode(text)) != text) {
      throw _invalid;
    }
    final data = await _request(
      '$pageId/messages',
      body: {
        'messaging_type': 'RESPONSE',
        'recipient': {'id': _id(recipientId)},
        'message': {'text': text},
      },
    );
    final id = data['message_id'];
    if (data['recipient_id'] != recipientId ||
        id is! String ||
        !_messageId(id)) {
      throw _uncertain;
    }
    return id;
  }

  Future<_Json> _request(
    String path, {
    Map<String, String>? query,
    _Json? body,
  }) async {
    if (_closed || _token.length > 8192 || !_bearer.hasMatch(_token))
      throw _auth;
    final sending = body != null;
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(
            sending ? 'POST' : 'GET',
            Uri.https('graph.facebook.com', '/$_version/$path', query),
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..maxRedirects = 0
          ..headers['Authorization'] = 'Bearer $_token'
          ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    // A lost acknowledgement is not proof that an outgoing message failed
    // to reach the customer. Never retry a POST.
    try {
      final result = await _exchange(request, sending).timeout(
        _timeout,
        onTimeout: () {
          abort.complete();
          throw sending ? _uncertain : _offline;
        },
      );
      if (_closed) throw sending ? _uncertain : _auth;
      return result;
    } on MessengerException {
      rethrow;
    } on FormatException {
      throw sending ? _uncertain : _invalid;
    } catch (_) {
      throw sending ? _uncertain : _offline;
    }
  }

  Future<_Json> _exchange(http.Request request, bool sending) async {
    final response = await _client.send(request);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _maxBytes)
        throw sending ? _uncertain : _invalid;
      bytes.add(chunk);
    }
    final status = response.statusCode;
    if (status >= 500 || status == 408) throw sending ? _uncertain : _offline;
    if (status >= 300 && status < 400) throw sending ? _uncertain : _invalid;
    if (status == 401) throw _auth;
    if (status == 429) throw const MessengerException('rate');
    final data = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (data is! _Json) throw sending ? _uncertain : _invalid;
    final error = data['error'];
    if (error != null || status != 200) {
      final code = error is _Json ? error['code'] : null;
      if (code == 190 || code == 102) throw _auth;
      if (const {4, 17, 32, 613, 80006}.contains(code))
        throw const MessengerException('rate');
      if (status == 403 || const {10, 200, 230}.contains(code))
        throw const MessengerException('permission');
      if (code is int) {
        final subcode = error['error_subcode'];
        throw MessengerException(
          'rejected',
          graphCode: code,
          subcode: subcode is int ? subcode : null,
          stage: sending
              ? 'send'
              : request.url.path.endsWith('/me')
              ? 'page'
              : request.url.path.endsWith('/conversations')
              ? 'inbox'
              : 'thread',
        );
      }
      throw sending ? _uncertain : _invalid;
    }
    return data;
  }
}
