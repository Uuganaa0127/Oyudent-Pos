import 'dart:convert';
import 'dart:io';

import 'oyudent_api.dart';
import 'pos_backup.dart';

typedef _Row = Map<String, dynamic>;

/// A printed sale keeps its original /order/ body, including the UUID used
/// by the backend as the order ID. The local receipt never goes on the wire.
class SaleQueue {
  SaleQueue(this.file, this.account, this.branch) {
    if (account.trim().isEmpty || branch.trim().isEmpty) {
      throw const FormatException('Хэрэглэгч, салбараа шалгана уу.');
    }
  }

  final File file;
  final String account, branch;

  static const _invalid = FormatException(
    'Хадгалсан борлуулалтын бүртгэл зөрүүтэй байна. Эх файлыг шалгана уу.',
  );
  static const _unconfirmed =
      'Серверийн хариу баталгаажаагүй. Дараагийн синкээр захиалгыг тулгана.';
  static const _conflict =
      'Баримтын дугаар давхцсан. Зарлагын жагсаалттай тулгана уу.';
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static String _number(Map row) {
    final value = row['invoice_number'] ?? row['invoiceNumber'];
    return value is String ? value.trim() : '';
  }

  static String _id(Object? value) =>
      value?.toString().trim().toLowerCase() ?? '';

  // Older receipts have a space between the date and time. Go expects
  // "T" and otherwise silently uses the upload date. Don't edit the journal.
  static _Row uploadBody(_Row body) {
    final date = body['invoiceDate'];
    return date is String && date.length == 16 && date[10] == ' '
        ? {...body, 'invoiceDate': date.replaceFirst(' ', 'T')}
        : body;
  }

  /// The current Go detail endpoint returns gross unit_price and the full
  /// printed note, but omits in_invoice_id. Only the original request UUID
  /// can establish identity when that lot field is unavailable.
  static bool samePrintedOrder(_Row body, _Row server) {
    final request = _id(body['requestId']);
    final sameId = _uuid.hasMatch(request) && request == _id(server['id']);
    final expected = body['items'], actual = server['items'];
    final total = double.tryParse(
      '${server['total'] ?? server['total_gross'] ?? server['total_amount']}',
    );
    final printed = double.tryParse('${body['total']}');
    if (request.isNotEmpty && !sameId ||
        _id(server['branch_id']) != _id(body['branchId']) ||
        _id(server['company_id']) != _id(body['companyId']) ||
        total == null ||
        !total.isFinite ||
        printed == null ||
        !printed.isFinite ||
        (total - printed).abs() >= 0.01 ||
        expected is! List ||
        actual is! List ||
        expected.isEmpty ||
        expected.length != actual.length ||
        expected.any((r) => r is! _Row) ||
        actual.any((r) => r is! _Row)) {
      return false;
    }
    final omitLot =
        sameId &&
        actual.every(
          (r) =>
              !r.containsKey('in_invoice_id') && !r.containsKey('inInvoiceId'),
        );
    String lot(_Row line) {
      final id = _id(line['in_invoice_id'] ?? line['inInvoiceId']);
      return id == '00000000-0000-0000-0000-000000000000' ? '' : id;
    }

    String? signature(_Row line, bool saved) {
      final price = double.tryParse(
        '${saved ? (line['gross_unit_price'] ?? line['unit_price']) : line['grossUnitPrice']}',
      );
      final quantity = num.tryParse('${line['quantity']}');
      if (price == null ||
          !price.isFinite ||
          quantity == null ||
          !quantity.isFinite ||
          quantity <= 0)
        return null;
      return jsonEncode([
        for (final key
            in saved
                ? ['product_id', 'variant_id', 'warehouse_id']
                : ['productId', 'variantId', 'warehouseId'])
          _id(line[key]),
        if (!omitLot) lot(line),
        line['note'] ?? '',
        quantity.toDouble(),
        price.toStringAsFixed(2),
      ]);
    }

    final counts = <String, int>{};
    final lots = <String, String>{};
    for (final line in expected) {
      final key = signature(line, false);
      if (key == null) return false;
      if (omitLot && lots.putIfAbsent(key, () => lot(line)) != lot(line)) {
        return false; // Distinct inbound lots with indistinguishable details.
      }
      counts[key] = (counts[key] ?? 0) + 1;
    }
    for (final line in actual) {
      final key = signature(line, true);
      if (key == null || (counts[key] ?? 0) == 0) return false;
      counts[key] = counts[key]! - 1;
    }
    return true;
  }

  bool _sameBranch(Map order) {
    final owner = order['branch_id'] ?? order['branchId'];
    return owner == null || owner.toString() == branch;
  }

  // The server list is global and can be large. Keep only candidate rows
  // for the UUIDs on this device, including duplicate IDs for review.
  static Map<String, List<_Row>> _index(List<_Row> rows, List<_Row> orders) {
    final index = {
      for (final row in rows) _id(row['body']['requestId']): <_Row>[],
    };
    for (final order in orders) {
      index[_id(order['id'])]?.add(order);
    }
    return index;
  }

  void _validate(_Row body) {
    final id = body['requestId'];
    final items = body['items'];
    final total = body['total'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        id == '00000000-0000-0000-0000-000000000000' ||
        (body['id'] ?? '') != '' ||
        body['branchId']?.toString() != branch ||
        _id(body['companyId']).isEmpty ||
        body['invoiceNumber'] is! String ||
        _number(body).isEmpty ||
        _number(body) != body['invoiceNumber'] ||
        total is! num ||
        !total.isFinite ||
        total < 0 ||
        items is! List ||
        items.isEmpty) {
      throw _invalid;
    }
    for (final line in items) {
      if (line is! Map ||
          [
            'productId',
            'variantId',
            'warehouseId',
          ].any((k) => _id(line[k]).isEmpty) ||
          line['quantity'] is! int ||
          (line['quantity'] as int) <= 0) {
        throw _invalid;
      }
    }
  }

  List<_Row> read() {
    final String raw;
    try {
      raw = file.readAsStringSync();
    } on PathNotFoundException {
      return [];
    }
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['version'] != 1 ||
        data['account'] != account ||
        data['branch'] != branch ||
        data['orders'] is! List) {
      throw _invalid;
    }
    final ids = <String>{}, numbers = <String>{};
    final rows = <_Row>[];
    for (final row in data['orders']) {
      if (row is! _Row ||
          row['body'] is! _Row ||
          row['receipt'] is! _Row ||
          row['sent'] is! bool ||
          row['attempted'] is! bool ||
          (row['observed'] != null && row['observed'] is! bool) ||
          (row['issue'] != null && row['issue'] is! String) ||
          (row['sent'] == true &&
              (row['serverNumber'] is! String ||
                  _id(row['serverNumber']).isEmpty))) {
        throw _invalid;
      }
      final body = row['body'] as _Row;
      _validate(body);
      if (!ids.add(_id(body['requestId'])) || !numbers.add(_number(body))) {
        throw _invalid;
      }
      rows.add(row);
    }
    return rows;
  }

  // The sidecar lock survives atomic replacement of the queue. The in-process
  // guard also handles platforms whose file locks are per process.
  static final _busy = <String>{};
  RandomAccessFile _lock() {
    if (!_busy.add(file.absolute.path)) {
      throw const FormatException(
        'Борлуулалтыг синк хийж байна. Түр хүлээнэ үү.',
      );
    }
    RandomAccessFile? handle;
    try {
      file.parent.createSync(recursive: true);
      handle = File('${file.path}.lock').openSync(mode: FileMode.append);
      handle.lockSync(FileLock.exclusive);
      return handle;
    } catch (_) {
      _busy.remove(file.absolute.path);
      handle?.closeSync();
      rethrow;
    }
  }

  void _release(RandomAccessFile handle) {
    _busy.remove(file.absolute.path);
    handle.closeSync();
  }

  void _write(List<_Row> rows) {
    final staging = File('${file.path}.$pid.tmp');
    staging.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'account': account,
        'branch': branch,
        'orders': rows,
      }),
      flush: true,
    );
    staging.renameSync(file.path);
    PosBackup.save(file);
  }

  List<_Row> enqueue(_Row body, _Row receipt, {bool attempted = false}) {
    _validate(body);
    final lock = _lock();
    try {
      final rows = read();
      for (final row in rows) {
        final existing = row['body'] as _Row;
        if (_id(existing['requestId']) == _id(body['requestId'])) {
          if (jsonEncode(existing) != jsonEncode(body)) throw _invalid;
          return rows;
        }
        if (_number(existing) == _number(body) ||
            row['serverNumber'] == _number(body)) {
          throw const FormatException(_conflict);
        }
      }
      rows.add({
        'body': body,
        'receipt': receipt,
        'sent': false,
        'attempted': attempted,
        if (attempted) 'issue': _unconfirmed,
      });
      _write(rows);
      return rows;
    } finally {
      _release(lock);
    }
  }

  /// Called only after persisting a fresh server snapshot. A number alone
  /// never proves that a local order has reached this branch.
  void reconcile(List<_Row> orders) {
    final lock = _lock();
    try {
      final rows = read();
      final before = rows.length;
      if (before == 0) return;
      final index = _index(rows, orders);
      var observed = false;
      rows.removeWhere((row) {
        final id = _id(row['body']['requestId']);
        final hits = index[id]!;
        if (row['sent'] != true) {
          if (hits.isNotEmpty && row['observed'] != true) {
            row['observed'] = true;
            observed = true;
          }
          return false;
        }
        if (hits.length != 1) return false;
        final saved = hits.single;
        return _sameBranch(saved) && _number(saved) == row['serverNumber'];
      });
      if (before != rows.length || observed) _write(rows);
    } finally {
      _release(lock);
    }
  }

  static void _confirm(_Row row, String number) {
    row['sent'] = true;
    row['serverNumber'] = number;
    if (_number(row['body']) == number) {
      row.remove('issue');
    } else {
      row['issue'] =
          'Серверт № $number дугаараар хадгаллаа. Хэвлэсэн баримтаа шалгана уу.';
    }
  }

  /// [orders] is the fresh list across branches. Each POST has a durable
  /// intent marker before dispatch, so a crash can never turn a possibly
  /// committed request into an ordinary unsent order on the next run.
  Future<void> sync(
    OyudentApi api, {
    required List<_Row> orders,
    required bool Function(_Row body, _Row serverRow) sameOrder,
    required String? Function(_Row body) checkStock,
    bool Function()? active,
  }) async {
    if (api.token.trim().isEmpty) {
      throw const FormatException('Синк хийхийн тулд дахин нэвтэрнэ үү.');
    }
    final lock = _lock();
    try {
      final rows = read();
      if (rows.isEmpty) return;
      final index = _index(rows, orders);
      final usedNumbers = {
        for (final order in orders) _number(order),
        for (final row in rows)
          if (row['sent'] == true) row['serverNumber'] as String,
      };
      for (final row in rows) {
        if (active?.call() == false) break;
        if (row['sent'] == true) continue;
        final body = row['body'] as _Row;
        final id = _id(body['requestId']);
        final matches = index[id]!;
        // Once a UUID has appeared on the server we must not recreate it,
        // even if a later snapshot is stale or the order has been removed.
        if (matches.isNotEmpty && row['observed'] != true) {
          row['observed'] = true;
          _write(rows);
        }
        if (matches.length > 1) {
          row['issue'] = 'Захиалгын ID серверт давхцсан байна.';
          _write(rows);
          continue;
        }
        if (row['observed'] == true || row['attempted'] == true) {
          _Row? details;
          try {
            details = await api.orderDetails(id);
          } on OyudentApiException catch (error) {
            if (error.status != 404 || row['observed'] == true) {
              row['issue'] =
                  'Серверийн захиалгыг шалгаж чадсангүй. Дахин синк хийнэ үү.';
              _write(rows);
              break;
            }
          } catch (_) {
            row['issue'] = _unconfirmed;
            _write(rows);
            break;
          }
          if (details != null) {
            final saved = {...?matches.firstOrNull, ...details};
            final number = _number(saved);
            row['observed'] = true;
            if (_id(details['id']) != id ||
                !_sameBranch(saved) ||
                number.isEmpty ||
                !sameOrder(body, saved)) {
              row['issue'] = 'Серверийн захиалга хэвлэсэн баримттай зөрж байна. Зарлагыг шалгана уу.';
            } else {
              _confirm(row, number);
              usedNumbers.add(number);
            }
            _write(rows);
            continue;
          }
        }
        if (active?.call() == false) break;
        final problem = usedNumbers.contains(_number(body))
            ? _conflict
            : checkStock(body);
        if (problem != null) {
          row['issue'] = problem;
          _write(rows);
          continue;
        }
        row['attempted'] = true;
        row['issue'] = _unconfirmed;
        _write(rows);
        final Object? response;
        try {
          response = (await api.post('/order/', uploadBody(body)))['data'];
        } on OyudentApiException catch (error) {
          if (error.refused || [400, 401, 403, 422].contains(error.status)) {
            row['attempted'] = false;
            row['issue'] = error.status == 401 || error.status == 403
                ? 'Нэвтрэх эрхээ шалгана уу.'
                : error.refused
                ? 'Шалгах шаардлагатай: ${error.message}'
                : 'Сервер захиалгыг хүлээж авсангүй (${error.status}). Баримтаа шалгана уу.';
            _write(rows);
            // One sale that needs review must not hold back the rest.
            if (error.status != 401 && error.status != 403) continue;
          }
          break;
        } catch (_) {
          // Interrupted request. The next sync must first read by UUID,
          // including when the order list has not caught up yet.
          break;
        }
        if (response is! Map ||
            _id(response['id']) != id ||
            !_sameBranch(response) ||
            _number(response).isEmpty) {
          if (response is Map &&
              (_id(response['id']) == id ||
                  _number(response) == _number(body))) {
            // The backend returned a partial receipt. Even a later 404
            // cannot safely disprove that it accepted this sale.
            row['observed'] = true;
            _write(rows);
          }
          break;
        }
        _confirm(row, _number(response));
        usedNumbers.add(_number(response));
        _write(rows);
      }
    } finally {
      _release(lock);
    }
  }
}
