import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'timed_http.dart';

import 'package:http/http.dart' as http;

class OyudentApiException implements Exception {
  const OyudentApiException(this.status, this.message, [this.data]);

  final int status;
  final String message;
  final Object? data;

  /// The server verified that nothing was written: the lot, balance or
  /// receiving warehouse no longer matches the request.
  bool get refused => status == 409;

  @override
  String toString() => 'Exception: $message';
}

/// Small authenticated client for the Oyudent admin API.
/// Screens keep form state; all network details and response checks live here.
class OyudentApi {
  OyudentApi(this.token, {http.Client? reads}) : _reads = reads;

  static const baseUrl = 'https://api.oyudent.com/admin/api/v1';
  final String token;
  // Owned by the signed-in shell. GETs can reuse existing connections
  // without changing the dispatch or retry behavior of financial writes.
  final http.Client? _reads;

  Map<String, String> get _headers => {
    if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    'Accept': 'application/json',
    'Content-Type': 'application/json',
  };

  Future<Map<String, dynamic>> get(
    String path, {
    String stage = 'Оюудентийн мэдээллийг ачаалж байна',
    Duration limit = const Duration(seconds: 30),
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      Uri.parse('$baseUrl$path'),
      abortTrigger: abort.future,
    )..headers.addAll(_headers);
    final response = await timedHttp(
      stage,
      limit,
      (client) async => http.Response.fromStream(await client.send(request)),
      session: _reads,
      cancel: abort.complete,
    );
    return _checked(response);
  }

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> payload,
  ) async {
    final response = await http
        .post(
          Uri.parse('$baseUrl$path'),
          headers: _headers,
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 45));
    return _checked(response);
  }

  Future<Map<String, dynamic>> uploadWorkbook(
    String path,
    List<int> bytes, {
    required String filename,
  }) async {
    if (token.isEmpty) throw const FormatException('Дахин нэвтэрнэ үү.');
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
      throw const FormatException('10 МБ хүртэлх Excel файл илгээнэ үү.');
    }
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: filename,
          contentType: http.MediaType(
            'application',
            'vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ),
      );
    final response = await timedHttp(
      'Excel файлыг серверт шалгаж байна',
      const Duration(minutes: 3),
      (client) async => http.Response.fromStream(await client.send(request)),
    );
    return _checked(response);
  }

  Future<String> companyNameByRegister(String registerNumber) async {
    final response = await timedHttp(
      'Байгууллага хайж байна',
      const Duration(seconds: 20),
      (client) => client.post(
        Uri.https('admin.oyudent.com', '/api/company/check-info'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({'regNo': registerNumber.trim()}),
      ),
    );
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    final result = body is Map ? body['result'] : null;
    final data = result is Map ? result['data'] : null;
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data is! Map) {
      throw Exception(
        (body is Map ? body['message'] : null) ??
            (result is Map ? result['msg'] : null) ??
            'Байгууллагын мэдээллийг авч чадсангүй.',
      );
    }
    final name = data['name']?.toString().trim() ?? '';
    if (data['found'] == false || name.isEmpty) {
      throw const FormatException('Байгууллага олдсонгүй.');
    }
    return name;
  }

  Future<Map<String, dynamic>> orderDetails(String id) async {
    final response = await get('/order/detail/${Uri.encodeComponent(id)}');
    final data = response['data'];
    if (data is! Map<String, dynamic> || data['items'] is! List) {
      throw const FormatException('Захиалгын мэдээлэл авах боломжгүй байна.');
    }
    return data;
  }

  // Pass only the bytes to the worker, never the authenticated request
  // or the client. Small responses avoid isolate startup overhead.
  static Future<dynamic> _decodeLarge(Uint8List bytes) =>
      Isolate.run(() => jsonDecode(utf8.decode(bytes)));

  Future<Map<String, dynamic>> _checked(http.Response response) async {
    Map<String, dynamic> body;
    try {
      final bytes = response.bodyBytes;
      final decoded = bytes.length < 512 * 1024
          ? jsonDecode(utf8.decode(bytes))
          : await _decodeLarge(bytes);
      body = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : {'data': decoded};
    } catch (_) {
      body = {'message': response.body};
    }
    final status = response.statusCode;
    if (status < 200 ||
        status >= 300 ||
        (body['status'] != null && body['status'] != 'success')) {
      final errors = body['errors'];
      final message = errors is List && errors.isNotEmpty
          ? errors.first.toString()
          : (body['message'] ??
                    body['error'] ??
                    'Системийн хүсэлт амжилтгүй ($status)')
                .toString();
      throw OyudentApiException(status, message, body['data']);
    }
    return body;
  }
}
