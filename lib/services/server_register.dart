import 'dart:convert';
import 'dart:io';

import 'loan_api.dart' show loanRows;
import 'oyudent_api.dart';
import 'payment_register.dart';

class _Cache {
  final entries = <RecordRow>[];
  int last = 0;
}

/// The admin system's register. It applies the same checks as the file
/// register before sending; the server repeats them under one lock.
class ServerRegister extends PaymentRegister {
  ServerRegister(this.api, String actor, {this.legacy, this.pending = 0})
    : super(legacy?.directory ?? Directory(''), actor, shared: true);
  static final _caches = Expando<_Cache>();
  final OyudentApi api;

  /// Entries another till, running an older POS, added after the upload.
  final PaymentRegister? legacy;
  final int pending;

  @override
  String get label => 'Админ систем';
  @override
  Future<void> initialize() async => read();

  @override
  Future<RegisterSnapshot> read() async {
    final cache = _caches[api] ??= _Cache();
    final data = (await api.get('/pos/register?after=${cache.last}'))['data'];
    if (data is! Map || data['entries'] is! List)
      throw const FormatException('Серверийн төлбөрийн бүртгэл дутуу байна.');
    for (final raw in loanRows(data['entries'])) {
      final seq = raw['seq'] as int;
      if (seq <= cache.last) continue; // an overlapping refresh got it first
      cache.last = seq;
      cache.entries.add({
        ...raw,
        if (raw['orderId'] != null)
          'order': orderKey({'branch_id': raw['branch'], 'id': raw['orderId']}),
        if (raw['kind'] == 'close') 'note': raw['reason'] ?? '',
      });
    }
    return RegisterSnapshot(List.of(cache.entries), server: true);
  }

  static String _plain(Object? id) => '$id'.replaceAll('-', '').toLowerCase();

  @override
  Future<RegisterSnapshot> append(
    String branch,
    String day,
    int revision,
    RecordRow Function(RegisterSnapshot) make, {
    RecordRow? order,
  }) => _friendly(() async {
    final book = await read();
    final row = make(checkDay(book, branch, day));
    // Payments on other invoices do not matter. A close must match what the
    // cashier counted against.
    if (row['kind'] == 'close' && book.entries.length != revision)
      throw const FormatException(
        'Өөр касс бүртгэлийг шинэчилсэн байна. Дахин ачаална уу.',
      );
    final id = PaymentRegister.newId();
    final (path, body) = switch (row['kind']) {
      'reverse' => ('/pos/payments/reverse', row),
      'close' => ('/pos/day-close', {...row, 'branch': branch, 'day': day}),
      _ => (
        '/pos/payments',
        {
          ...row,
          'orderId': order!['id'].toString(),
          'total': order['total_minor'],
          'day': day,
        },
      ),
    };
    try {
      await api.post(path, {...body, 'id': id});
    } catch (error) {
      if (error is OyudentApiException && error.status < 500) rethrow;
      // The reply was lost. Ask whether the entry was saved.
      final after = await read();
      if (!after.entries.any((e) => _plain(e['id']) == id)) rethrow;
      return after;
    }
    return read();
  });
}

Future<T> _friendly<T>(Future<T> Function() work) async {
  try {
    return await work();
  } on OyudentApiException catch (e) {
    throw FormatException(e.message);
  }
}

class RegisterUpload {
  RegisterUpload(this.added, this.existing, this.issues);
  final int added, existing;
  final List<RecordRow> issues;
}

File _receipt(PaymentRegister legacy) => File('${legacy.file.path}.uploaded');

/// Lines of the file register already sent, or null before the first upload.
/// The mark sits beside the file because tills may share it.
Future<int?> uploadedEntries(PaymentRegister legacy) async {
  final file = _receipt(legacy);
  if (!await file.exists()) return null;
  final lines = jsonDecode(await file.readAsString())['lines'];
  if (lines is! int)
    throw const FormatException('Шилжүүлгийн тэмдэглэл гэмтсэн байна.');
  return lines;
}

/// Sends the file register to the admin system. The server keeps each entry's
/// ID, so an interrupted upload can simply be repeated. The file is never
/// changed; entries the server refused are listed in the mark beside it.
Future<RegisterUpload> uploadRegister(
  PaymentRegister legacy,
  OyudentApi api,
) => _friendly(() async {
  final book = await legacy.read();
  final done = await uploadedEntries(legacy) ?? 0;
  final response = await api.get('/order/list?no_paginate=1');
  final orders = {
    for (final row in loanRows(response)) orderKey(row): row['id'].toString(),
  };
  final result = RegisterUpload(0, 0, []);
  var added = 0, existing = 0;
  final entries = book.entries.skip(done).toList();
  for (var i = 0; i < entries.length; i += 200) {
    final data =
        (await api.post('/pos/register/import', {
              'entries': [
                for (final e in entries.skip(i).take(200))
                  {
                    ...e,
                    if (orders[e['order']] != null)
                      'orderId': orders[e['order']],
                  }..removeWhere((key, _) => key == 'seq' || key == 'order'),
              ],
            }))['data']
            as RecordRow;
    added += data['added'] as int;
    existing += data['existing'] as int;
    result.issues.addAll(loanRows(data['issues']));
  }
  final mark = _receipt(legacy);
  final earlier = await mark.exists()
      ? loanRows(jsonDecode(await mark.readAsString())['issues'])
      : const <RecordRow>[];
  final temp = File('${mark.path}.$pid.tmp');
  await temp.writeAsString(
    jsonEncode({
      'lines': book.entries.length,
      'time': DateTime.now().toUtc().toIso8601String(),
      'issues': [...earlier, ...result.issues],
    }),
    flush: true,
  );
  await temp.rename(mark.path);
  return RegisterUpload(added, existing, result.issues);
});
