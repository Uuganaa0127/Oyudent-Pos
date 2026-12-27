import 'dart:async';

import 'package:http/http.dart' as http;

/// Own the connection until the entire response arrives, including its body.
Future<http.Response> timedHttp(
  String stage,
  Duration limit,
  Future<http.Response> Function(http.Client) send,
) async {
  final client = http.Client();
  try {
    return await send(client).timeout(limit);
  } on TimeoutException {
    throw TimeoutException(
      '$stage · ${limit.inSeconds} секундэд хариу ирсэнгүй. Холболтоо шалгаад дахин оролдоно уу.',
    );
  } finally {
    client.close();
  }
}
