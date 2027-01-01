import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

typedef _Row = Map<String, dynamic>;

/// An account and branch scoped copy of the last successful outgoing order
/// list. This is read-only reference data, separate from the sales outbox.
class InvoiceCache {
  InvoiceCache(this.file, this.account, this.branch) {
    if (account.trim().isEmpty || branch.trim().isEmpty) {
      throw const FormatException('Бүртгэл эсвэл салбар тодорхойгүй.');
    }
  }

  final File file;
  final String account;
  final String branch;

  bool get exists => file.existsSync();
  DateTime? get updatedAt => exists ? file.lastModifiedSync() : null;

  static String? _branch(_Row row) =>
      (row['branch_id'] ?? row['branchId'])?.toString();

  String _checkRow(_Row row) {
    final id = row['id']?.toString() ?? '';
    if (_branch(row) != branch || id.trim().isEmpty) {
      throw const FormatException('Зарлагын салбар эсвэл дугаар зөрсөн.');
    }
    return id;
  }

  void _checkRows(List<_Row> rows) {
    final ids = <String>{};
    for (final row in rows) {
      if (!ids.add(_checkRow(row).toLowerCase().trim())) {
        throw const FormatException('Зарлагын дугаар давхардсан.');
      }
    }
  }

  void save(List<_Row> rows) {
    _checkRows(rows);
    _write(file, {'orders': rows});
    _saving.remove(file.absolute.path);
  }

  // Large histories take several frames to validate, scrub and encode.
  // Each worker writes a private file. Only the current request may publish
  // it, and readers always see a complete snapshot.
  static int _serial = 0;
  static final _saving = <String, int>{};
  static Future<void> _stage(
    String path,
    String account,
    String branch,
    List<_Row> rows,
  ) => Isolate.run(() => InvoiceCache(File(path), account, branch).save(rows));

  Future<void> saveResponsive(
    List<_Row> rows, {
    required bool Function() active,
  }) async {
    if (!active()) return;
    if (rows.length < 1000) {
      save(rows);
      return;
    }
    final key = file.absolute.path;
    final ticket = _saving[key] = ++_serial;
    final staged = File('$key.$pid.$ticket.pending');
    try {
      await _stage(staged.path, account, branch, rows);
      if (_saving[key] == ticket && active()) staged.renameSync(key);
    } finally {
      if (_saving[key] == ticket) _saving.remove(key);
      if (staged.existsSync()) staged.deleteSync();
    }
  }

  Future<List<_Row>> readResponsive() async {
    if (!exists || file.lengthSync() < 512 * 1024) return read();
    return Isolate.run(read);
  }

  /// Before clearing confirmed queue entries, preserve their line items when
  /// the list endpoint has only a header. Never associate sales by number.
  void saveReceipts(List<_Row> serverOrders, List<_Row> queue) {
    if (queue.isEmpty) return;
    String id(Object? value) => value?.toString().toLowerCase().trim() ?? '';
    final byId = <String, _Row?>{};
    for (final row in serverOrders) {
      final key = id(row['id']);
      byId[key] = byId.containsKey(key) ? null : row;
    }
    for (final entry in queue) {
      if (entry['sent'] != true) continue;
      final body = entry['body'];
      final receipt = entry['receipt'];
      if (body is! _Row || receipt is! _Row || _branch(body) != branch)
        continue;
      final key = id(body['requestId']);
      final row = byId[key];
      if (key.isEmpty ||
          row == null ||
          _branch(row) != branch ||
          _hasLines(row))
        continue;
      final number = (row['invoice_number'] ?? row['invoiceNumber'])
          ?.toString()
          .trim();
      final buyer = row['company_id'] ?? row['companyId'];
      final total = row['total_gross'] ?? row['total_amount'] ?? row['total'];
      if (number == null ||
          number.isEmpty ||
          number != entry['serverNumber'] ||
          buyer != null && id(buyer) != id(body['companyId']) ||
          total != null && num.tryParse('$total') != body['total'])
        continue;
      final items = body['items'];
      final lines = receipt['lines'];
      if (items is! List ||
          lines is! List ||
          items.isEmpty ||
          items.length != lines.length ||
          items.any((line) => line is! _Row) ||
          lines.any((line) => line is! _Row)) {
        throw const FormatException('Хэвлэсэн баримтын мөр дутуу байна.');
      }
      saveDetail(row, {
        'id': row['id'],
        'invoice_number': number,
        'invoice_date': row['invoice_date'] ?? body['invoiceDate'],
        'branch_name': row['branch_name'] ?? receipt['seller'],
        'company_name': row['company_name'] ?? receipt['buyer'],
        'company_register_number':
            row['company_register_number'] ?? receipt['register'],
        'company_contact_phone_number': receipt['phone'],
        'vat_bank_account_number': receipt['account'],
        'is_vat': body['isVat'],
        'total': body['total'],
        'tax': body['tax'],
        'note': body['note'],
        'items': [
          for (final (i, item) in items.indexed)
            {
              'product_name': lines[i]['name'],
              'product_id': item['productId'],
              'variant_id': item['variantId'],
              'warehouse_id': item['warehouseId'],
              'in_invoice_id': item['inInvoiceId'],
              for (final key in const [
                'english_name',
                'product_mn_name',
                'category_code',
                'category_name',
                'warehouse_name',
                'section_name',
                'shelf_label',
                'stockRowId',
              ])
                if (lines[i][key] != null) key: lines[i][key],
              'variant_name': lines[i]['variant'],
              'unit_name': lines[i]['unit'],
              'variant_code': lines[i]['code'],
              'lot_number': lines[i]['lot'],
              'expiration_date': lines[i]['expiry'],
              'quantity': item['quantity'],
              'unit_price': item['grossUnitPrice'],
              'net_unit_price': item['netUnitPrice'],
              'tax': item['tax'],
              'note': item['note'],
            },
        ],
      });
    }
  }

  List<_Row> read() {
    if (!exists) return [];
    final orders = _read(file)['orders'];
    if (orders is! List || orders.any((r) => r is! _Row)) {
      throw const FormatException('Зарлагын жагсаалт буруу байна.');
    }
    final rows = orders.cast<_Row>();
    _checkRows(rows);
    return rows;
  }

  // Keep the filename independent of user input. Reading a single set of
  // line items should never require rewriting the full order list.
  File _detailFile(_Row row) {
    final key = jsonEncode([account, branch, _checkRow(row)]);
    final hash = sha256.convert(utf8.encode(key));
    return File('${file.parent.path}/details/$hash.json');
  }

  String _revision(_Row row) => jsonEncode([
    for (final key in [
      'id',
      'invoice_number',
      'invoiceNumber',
      'company_id',
      'companyId',
      'status_code',
      'updated_at',
      'updatedAt',
      'invoice_date',
      'total_gross',
      'total_amount',
      'total',
      'tax',
      'paid_amount',
      'balance',
      'payment_status',
      'is_paid',
    ])
      row[key]?.toString(),
  ]);

  static bool _hasLines(_Row row) {
    final lines = row['items'];
    return lines is List && lines.isNotEmpty && lines.every((l) => l is _Row);
  }

  bool _matches(_Row summary, _Row detail) =>
      detail['id']?.toString() == summary['id'].toString() &&
      (_branch(detail) == null || _branch(detail) == branch) &&
      _hasLines(detail);

  void saveDetail(_Row summary, _Row detail) {
    final target = _detailFile(summary);
    if (!_matches(summary, detail)) {
      throw const FormatException('Зарлагын дэлгэрэнгүй мэдээлэл зөрсөн.');
    }
    _write(target, {'revision': _revision(summary), 'detail': detail});
  }

  _Row? readDetail(_Row summary) {
    final target = _detailFile(summary);
    if (_hasLines(summary)) return summary;
    if (target.existsSync()) {
      final saved = _read(target);
      final detail = saved['detail'];
      if (saved['revision'] == _revision(summary) &&
          detail is _Row &&
          _matches(summary, detail)) {
        return {...summary, ...detail};
      }
    }
    return null;
  }

  _Row _read(File source) {
    final data = jsonDecode(source.readAsStringSync());
    if (data is! _Row ||
        data['version'] != 1 ||
        data['account'] != account ||
        data['branch'] != branch) {
      throw const FormatException('Хадгалсан зарлагын бүртгэл зөрсөн.');
    }
    return data;
  }

  // Some deployments expand nested seller/account metadata in responses.
  // Keep credentials out of the on-disk cache even in that case.
  static const _secrets = {
    'password',
    'passwordhash',
    'token',
    'accesstoken',
    'refreshtoken',
    'authorization',
    'apikey',
    'secret',
    'sessiontoken',
  };
  static Object? _scrub(Object? value) {
    if (value is List) return value.map(_scrub).toList();
    if (value is _Row) {
      return {
        for (final e in value.entries)
          if (!_secrets.contains(e.key.toLowerCase().replaceAll('_', '')))
            e.key: _scrub(e.value),
      };
    }
    return value;
  }

  void _write(File target, _Row payload) {
    final contents = jsonEncode({
      'version': 1,
      'account': account,
      'branch': branch,
      ...(_scrub(payload) as _Row),
    });
    target.parent.createSync(recursive: true);
    final temp = File('${target.path}.$pid.tmp');
    try {
      temp.writeAsStringSync(contents, flush: true);
      temp.renameSync(target.path);
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
  }
}
