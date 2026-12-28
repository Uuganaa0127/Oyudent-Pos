import 'dart:async';

import 'package:http/http.dart' as http;

/// Time the entire response, including its body. A borrowed client can have
/// other requests in flight, so only cancel the individual read on timeout.
Future<http.Response> timedHttp(
  String stage,
  Duration limit,
  Future<http.Response> Function(http.Client) send, {
  http.Client? session,
  void Function()? cancel,
}) async {
  final client = session ?? http.Client();
  try {
    return await send(client).timeout(limit);
  } on TimeoutException {
    cancel?.call();
    throw TimeoutException(
      '$stage · ${limit.inSeconds} секундэд хариу ирсэнгүй. Холболтоо шалгаад дахин оролдоно уу.',
    );
  } finally {
    if (session == null) client.close();
  }
}
