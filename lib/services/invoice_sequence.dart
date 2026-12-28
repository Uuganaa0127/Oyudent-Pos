import 'dart:io';
import 'dart:isolate';
import 'dart:math';

/// A preview is provisional until the first print or PDF export. The same
/// preview may be sent to the printer more than once without advancing again.
class OutgoingInvoiceNumber {
  OutgoingInvoiceNumber._(this._counters, this._serial, this.year, this._claim);

  static final _pattern = RegExp(r'^(\d{4})-(\d{3})/(\d{3})/(\d{2})$');
  static const _limit = 999 * 999 * 99;
  final int year;
  final List<String> _counters;
  final int _serial;
  bool _reserved = false, _claimed = false;

  /// Reserves the number for every till in the admin system.
  final Future<void> Function(String number)? _claim;

  String get number {
    final n = _serial - 1;
    String field(int v, int digits) => (v + 1).toString().padLeft(digits, '0');
    return '$year-${field(n ~/ 99 ~/ 999, 3)}/${field(n ~/ 99 % 999, 3)}/${field(n % 99, 2)}';
  }

  /// Each business year has its own counter shared by all branches.
  /// Neither the selected invoice date nor an old draft resets a till.
  static Future<OutgoingInvoiceNumber> preview(
    Iterable<Map<String, dynamic>> orders, {
    required Directory local,
    Directory? shared,
    int? businessYear,
    int serverSerial = 0,
    Future<void> Function(String number)? claim,
  }) async {
    final year =
        businessYear ??
        DateTime.now().toUtc().add(const Duration(hours: 8)).year;
    if (year < 1000 || year > 9999) throw RangeError.value(year, 'year');
    var highest = highestIssued(orders, year);
    final filename = 'oyudent-invoice-serial-v2-$year.txt';
    final counters = [
      '${local.path}/$filename',
      if (shared != null && shared.absolute.path != local.absolute.path)
        '${shared.path}/$filename',
    ];
    highest = max(highest, serverSerial - 1);
    highest = max(highest, await _access(counters));
    if (highest >= _limit) {
      throw FormatException('Баримтын дугаар $year-999/999/99 хүрсэн байна.');
    }
    return OutgoingInvoiceNumber._(counters, highest + 1, year, claim);
  }

  static int highestIssued(Iterable<Map<String, dynamic>> orders, int year) {
    var highest = 0;
    for (final row in orders) {
      final value = row['invoice_number'] ?? row['invoiceNumber'];
      if (value is! String) continue;
      final m = _pattern.firstMatch(value.trim());
      if (m == null || m[1] != '$year') continue;
      final a = int.parse(m[2]!), b = int.parse(m[3]!), c = int.parse(m[4]!);
      if (a == 0 || b == 0 || c == 0) continue;
      highest = max(highest, ((a - 1) * 999 + b - 1) * 99 + c);
    }
    return highest;
  }

  Future<void> reserve() async {
    if (_reserved) return;
    if (!_claimed) await _claim?.call(number);
    _claimed = true;
    await _access(_counters, _serial);
    _reserved = true;
  }

  // The optional register folder can be a slow network share.
  static Future<int> _access(List<String> counters, [int? next]) async {
    if (counters.length == 1) return _readOrReserve(counters, next);
    return Isolate.run(() => _readOrReserve(counters, next));
  }

  static int _readOrReserve(List<String> counters, int? next) {
    final locks = <RandomAccessFile>[];
    try {
      if (next != null) {
        for (final path in counters) {
          final lock = File('$path.lock').openSync(mode: FileMode.append);
          locks.add(lock);
          lock.lockSync(FileLock.exclusive);
        }
      }
      var highest = 0;
      for (final path in counters) {
        final file = File(path);
        String raw;
        try {
          raw = file.readAsStringSync();
        } on PathNotFoundException {
          // Never silently fall back to a local number if the share is down.
          if (!file.parent.existsSync()) rethrow;
          continue;
        }
        final serial = int.tryParse(raw);
        if (serial == null ||
            serial < 1 ||
            serial > _limit ||
            '$serial' != raw) {
          throw const FormatException(
            'Баримтын дугаарын бүртгэлийг шалгана уу.',
          );
        }
        highest = max(highest, serial);
      }
      if (next == null) return highest;
      if (highest >= next) {
        throw const FormatException(
          'Энэ дугаарыг өөр касс ашигласан байна. Сагс руу буцаж дахин нээнэ үү.',
        );
      }
      for (final path in counters) {
        final temp = File('$path.$pid.tmp');
        temp.writeAsStringSync('$next', flush: true);
        temp.renameSync(path);
      }
      return next;
    } finally {
      for (final lock in locks.reversed) {
        lock.closeSync();
      }
    }
  }
}
