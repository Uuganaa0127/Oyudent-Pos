import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'oyudent_api.dart';

typedef _Row = Map<String, dynamic>;

const _incomplete = FormatException(
  'Орлогын падааны жагсаалт дутуу эсвэл давхардсан байна.',
);

String _text(Object? value) => value is String ? value.trim() : '';

String _date(Object? value) {
  final text = _text(value);
  if (text.startsWith('0000-') ||
      text.startsWith('0001-') ||
      text.startsWith('1970-01-01'))
    return '';
  return text;
}

/// A read-only header. The incoming document number identifies the type of
/// record. Actual stock can be negative, zero or positive for either type.
class IncomingInvoice {
  IncomingInvoice._(_Row row, this.branch)
    : id = _text(row['id']).toLowerCase(),
      number = _text(row['invoice_number']),
      warehouses = _text(row['warehouses']),
      summary = _text(row['products_summary_text']),
      lineCount = int.tryParse('${row['product_line_count']}'),
      quantity = num.tryParse('${row['total_quantity']}') {
    final invoiceDate = _date(row['invoice_date']);
    date = invoiceDate.isEmpty ? _date(row['created_at']) : invoiceDate;
    if (id.isEmpty ||
        id == '00000000-0000-0000-0000-000000000000' ||
        row['invoice_number'] is! String ||
        quantity?.isFinite == false ||
        (lineCount ?? 0) < 0)
      throw _incomplete;
  }

  final String id, branch, number, warehouses, summary;
  late final String date;
  final int? lineCount;

  /// Header quantity, never a substitute for current warehouse stock.
  final num? quantity;
  static bool isNegativeNumber(Object? number) =>
      _text(number).toUpperCase().startsWith('NEG-STOCK-');
  late final bool isNegative = isNegativeNumber(number);

  // Only cache fields used by the POS. The Go view also includes costs,
  // totals, user IDs and a serialized product breakdown.
  _Row _header() => {
    'id': id,
    'branch_id': branch,
    'invoice_number': number,
    'invoice_date': date,
    'warehouses': warehouses,
    'products_summary_text': summary,
    'product_line_count': lineCount,
    'total_quantity': quantity,
  };
}

class IncomingSnapshot {
  IncomingSnapshot._(
    this.downloaded,
    List rows,
    String branch, {
    required bool offline,
  }) {
    final seen = <String>{};
    final selected = <IncomingInvoice>[];
    for (final row in rows) {
      if (row is! _Row) throw _incomplete;
      final owner = _text(row['branch_id']);
      if (owner.isEmpty) throw _incomplete;
      if (owner != branch) {
        if (offline) throw _incomplete;
        continue;
      }
      final invoice = IncomingInvoice._(row, branch);
      if (!seen.add(invoice.id)) throw _incomplete;
      selected.add(invoice);
    }
    // A branch-scoped request returning only foreign rows cannot prove
    // this branch is empty. Keep its last complete download instead.
    if (rows.isNotEmpty && selected.isEmpty) throw _incomplete;
    invoices = List.unmodifiable(selected);
  }

  final DateTime downloaded;
  late final List<IncomingInvoice> invoices;
  late final List<IncomingInvoice> suppliers = List.unmodifiable(
    invoices.where((i) => !i.isNegative),
  );
  late final List<IncomingInvoice> negative = List.unmodifiable(
    invoices.where((i) => i.isNegative),
  );
}

/// One file per signed-in account and branch. Reading a saved snapshot
/// never contacts the backend, and refresh performs a single GET.
class IncomingInvoices {
  IncomingInvoices(this.file, this.account, this.branch) {
    if (account.trim().isEmpty || branch.trim().isEmpty) {
      throw const FormatException('Бүртгэл эсвэл салбар тодорхойгүй.');
    }
  }
  final File file;
  final String account, branch;

  // A server denial must outlive a restart with an older offline grant.
  // Keep the last complete file intact until a new authorized read succeeds.
  File get _denied => File('${file.path}.denied');

  Future<IncomingSnapshot?> read() async {
    if (!file.existsSync()) return null;
    final saved = file.lengthSync() < 512 * 1024
        ? _read()
        : await Isolate.run(_read);
    if (_denied.existsSync()) {
      throw const OyudentApiException(403, 'Орлогын падааны эрхээ шалгана уу.');
    }
    return saved;
  }

  IncomingSnapshot _read() {
    final data = jsonDecode(file.readAsStringSync());
    if (data is! _Row ||
        data['version'] != 1 ||
        data['account'] != account ||
        data['branch'] != branch ||
        data['downloaded'] is! String ||
        data['items'] is! List ||
        data['total'] != (data['items'] as List).length) {
      throw const FormatException('Хадгалсан орлогын падааны бүртгэл зөрсөн.');
    }
    return IncomingSnapshot._(
      DateTime.parse(data['downloaded']),
      data['items'],
      branch,
      offline: true,
    );
  }

  // The Go paginator reports total_pages using size=20 even with no_paginate.
  // Check the raw row count against total before filtering other branches.
  static List _rows(_Row response) {
    final payload = response.containsKey('items') ? response : response['data'];
    final rows = payload is Map ? payload['items'] : payload;
    if (rows is! List) throw _incomplete;
    for (final envelope in [
      response,
      if (payload is Map && !identical(payload, response)) payload,
    ]) {
      if (envelope.containsKey('total') &&
          int.tryParse('${envelope['total']}') != rows.length)
        throw _incomplete;
      if (envelope.containsKey('page') &&
          int.tryParse('${envelope['page']}') != 0) {
        throw _incomplete;
      }
      if (!envelope.containsKey('total') &&
          (int.tryParse('${envelope['total_pages']}') ?? 0) > 1)
        throw _incomplete;
    }
    return rows;
  }

  static int _serial = 0;
  static final _current = <String, int>{};

  Future<IncomingSnapshot?> refresh(
    OyudentApi api, {
    required bool Function() active,
  }) async {
    if (!active()) return null;
    if (api.token.trim().isEmpty) {
      throw const OyudentApiException(401, 'Дахин нэвтэрнэ үү.');
    }
    final key = file.absolute.path;
    final ticket = _current[key] = ++_serial;
    bool current() => _current[key] == ticket && active();
    final stage = File('$key.$pid.$ticket.pending');
    try {
      final response = await api.get(
        '/in-invoice/list?branch_id=${Uri.encodeQueryComponent(branch)}&no_paginate=1&sort=-created_at,-id',
      );
      if (!current()) return null;
      final rows = _rows(response);
      final snapshot = rows.length < 1000
          ? _write(stage, rows, account, branch)
          : await _writeLarge(stage, rows, account, branch);
      if (!current()) return null;
      stage.renameSync(key);
      if (_denied.existsSync()) _denied.deleteSync();
      return snapshot;
    } catch (error) {
      if (!current()) return null;
      if (error is OyudentApiException &&
          (error.status == 401 || error.status == 403) &&
          file.existsSync()) {
        try {
          _denied.writeAsStringSync('1', flush: true);
        } on FileSystemException {
          // Preserve the access error so the UI immediately clears the list.
        }
      }
      rethrow;
    } finally {
      if (_current[key] == ticket) _current.remove(key);
      if (stage.existsSync()) stage.deleteSync();
    }
  }

  static Future<IncomingSnapshot> _writeLarge(
    File stage,
    List rows,
    String account,
    String branch,
  ) => Isolate.run(() => _write(stage, rows, account, branch));

  static IncomingSnapshot _write(
    File stage,
    List rows,
    String account,
    String branch,
  ) {
    final snapshot = IncomingSnapshot._(
      DateTime.now().toUtc(),
      rows,
      branch,
      offline: false,
    );
    stage.parent.createSync(recursive: true);
    stage.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'account': account,
        'branch': branch,
        'downloaded': snapshot.downloaded.toIso8601String(),
        'total': snapshot.invoices.length,
        'items': [for (final invoice in snapshot.invoices) invoice._header()],
      }),
      flush: true,
    );
    return snapshot;
  }
}
