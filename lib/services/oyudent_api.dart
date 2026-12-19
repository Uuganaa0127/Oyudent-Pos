import 'dart:typed_data';
import 'dart:convert';

import 'timed_http.dart';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

class OyudentApiException implements Exception {
  const OyudentApiException(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => 'Exception: $message';
}

/// Small authenticated client for the Oyudent admin API.
/// Screens keep form state; all network details and response checks live here.
class OyudentApi {
  OyudentApi(this.token);

  static const baseUrl = 'https://api.oyudent.com/admin/api/v1';
  final String token;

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
    final response = await timedHttp(
      stage,
      limit,
      (client) => client.get(Uri.parse('$baseUrl$path'), headers: _headers),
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

  Future<void> delete(String path) async {
    _checked(
      await http
          .delete(Uri.parse('$baseUrl$path'), headers: _headers)
          .timeout(const Duration(seconds: 30)),
    );
  }

  Future<Map<String, dynamic>> uploadImage(
    String path, {
    required Map<String, String> fields,
    required PlatformFile image,
    String fieldName = 'image',
  }) async {
    if (token.isEmpty) throw Exception('Зураг оруулахын өмнө нэвтэрнэ үү.');
    if (image.bytes == null)
      throw Exception('${image.name} файлыг уншиж чадсангүй.');
    return upload(path, fields: fields, files: {fieldName: image});
  }

  Future<Map<String, dynamic>> upload(
    String path, {
    required Map<String, PlatformFile> files,
    Map<String, String> fields = const {},
  }) async {
    if (token.isEmpty) throw const FormatException('Дахин нэвтэрнэ үү.');
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json'
      ..fields.addAll(fields);
    for (final entry in files.entries) {
      final file = entry.value;
      if (file.bytes == null || file.bytes!.isEmpty)
        throw const FormatException('Файлыг уншиж чадсангүй.');
      request.files.add(
        http.MultipartFile.fromBytes(
          entry.key,
          file.bytes!,
          filename: file.name,
          contentType: switch (file.name.split('.').last.toLowerCase()) {
            'xlsx' => http.MediaType(
              'application',
              'vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
            'zip' => http.MediaType('application', 'zip'),
            'png' => http.MediaType('image', 'png'),
            'jpeg' || 'jpg' => http.MediaType('image', 'jpeg'),
            'webp' => http.MediaType('image', 'webp'),
            _ => null,
          },
        ),
      );
    }
    final response = await timedHttp(
      'Файл илгээх',
      const Duration(minutes: 3),
      (client) async => http.Response.fromStream(await client.send(request)),
    );
    return _checked(response);
  }

  Future<Uint8List> productTemplate({bool images = false}) async {
    final response = await timedHttp(
      'Загвар татах',
      const Duration(seconds: 60),
      (client) => client.get(
        Uri.https(
          'admin.oyudent.com',
          images ? '/images/product.zip' : '/images/product_bulk_template.xlsx',
        ),
      ),
    );
    final b = response.bodyBytes;
    if (response.statusCode != 200 || b.length < 4 || b[0] != 80 || b[1] != 75)
      throw const FormatException('Загвар татаж чадсангүй.');
    return b;
  }

  Map<String, dynamic> _checked(http.Response response) {
    Map<String, dynamic> body;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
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
      throw OyudentApiException(status, message);
    }
    return body;
  }
}
