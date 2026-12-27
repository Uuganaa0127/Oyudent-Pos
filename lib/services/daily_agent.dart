import 'dart:convert';
import 'dart:io';

import 'invoice_payment.dart';
import 'loans.dart';
import 'payment_register.dart';

/// Business dates use the same UTC+8 clock as the payment register, independent
/// of the time zone on a travelling cashier's laptop.
DateTime ulaanbaatarClock(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 8));

String? reportInvoiceDay(RecordRow row) {
  final date = row['invoice_date']?.toString().trim() ?? '';
  final parsed = parseLoanDate(date.split(RegExp(r'[T ]')).first);
  if (parsed != null) return loanDate(parsed);
  final created = DateTime.tryParse(row['created_at']?.toString() ?? '');
  if (created == null) return null;
  return loanDate(created.isUtc ? ulaanbaatarClock(created) : created);
}

String? _text(Object? value) =>
    (value is String || value is num) ? value.toString().trim() : null;

/// Only explicitly selected sales fields reach the export. In particular a
/// full order response can contain bank numbers, staff notes and contacts.
RecordRow dailyInvoice(
  RecordRow row,
  InvoicePayment payment,
  List<RecordRow> lines,
) {
  final total = invoiceTotal(row);
  final due =
      payment.remaining ??
      switch (payment.state) {
        PaymentState.paid => 0,
        PaymentState.unpaid => total,
        _ => null,
      };
  return {
    'id': _text(row['id']),
    'number': _text(row['invoice_number']),
    'customer':
        _text(row['company_name']) ??
        _text(row['customer_name']) ??
        _text(row['buyer_name']),
    'delivery': _text(row['status_code']),
    'loan': row['is_loan'] == true,
    'payment': payment.state.name,
    'gross': total,
    'outstanding': due,
    'items': [
      for (final line in lines)
        {
          'product': _text(line['product_name'] ?? line['name']),
          'variant': _text(line['variant_name'] ?? line['variant_code']),
          'quantity': _text(line['quantity']),
          'unitPrice': loanMinorUnits("${line['unit_price']}"),
        },
    ],
  };
}

RecordRow dailyBranch({
  required String id,
  required String name,
  required String day,
  required List<RecordRow> invoices,
  required RegisterSnapshot register,
  required int transfers,
  required int cancelled,
}) {
  final delivered = invoices.where(
    (r) => r['delivery'] == 'ORDER_STATUS_DELIVERED',
  );
  int sum(String key) =>
      delivered.fold(0, (s, r) => s + ((r[key] as int?) ?? 0));
  return {
    'branchId': id,
    'name': name,
    'delivered': delivered.length,
    'unfinished': invoices.length - delivered.length,
    'transfers': transfers,
    'cancelledOrReturned': cancelled,
    'deliveredGross': sum('gross'),
    'grossUnknown': delivered.where((r) => r['gross'] == null).length,
    'knownOutstanding': sum('outstanding'),
    'balanceUnknown': delivered.where((r) => r['outstanding'] == null).length,
    'paymentCounts': {
      for (final state in PaymentState.values)
        state.name: delivered.where((r) => r['payment'] == state.name).length,
    },
    'collected': register.totals(id, day),
    'closed': register.closed.containsKey((id, day)),
    'receipts': [
      for (final e in register.activeDay(id, day))
        {
          'id': _text(e['id']),
          'invoice': _text(e['number']),
          'amount': e['amount'],
          'method': _text(e['method']),
        },
    ],
    'invoices': invoices,
  };
}

/// Installments store cumulative receipts with the last payment date only.
/// Never present that cumulative amount as cash collected on a single day.
RecordRow dailyLoans(LoanBook book, String day, DateTime asOf) {
  int due = 0, confirmedOverdue = 0, unverified = 0, balance = 0, paid = 0;
  for (final loan in book.loans) {
    confirmedOverdue += loan.overdue(asOf);
    unverified += loan.unverified(asOf);
    balance += loan.recordedBalance;
    paid += loan.paid;
    for (final r in loan.rows) {
      if (loanDate(r.due) == day) due += r.amount;
    }
  }
  return {
    'scheduledForDay': due,
    'asOf': loanDate(asOf),
    'loans': book.loans.length,
    'recordedPaid': paid,
    'recordedBalance': balance,
    'confirmedOverdue': confirmedOverdue,
    'unverifiedInstallments': unverified,
  };
}

typedef BuildDailyReport = Future<RecordRow> Function(String day);

/// One local file per business date and source. A remote folder receives an
/// atomic copy of the same file. A missed generation and a missed transfer
/// have separate durable retry lists, so a failed share cannot lose sales.
class DailyAgent {
  DailyAgent({
    required this.settings,
    required this.local,
    required String account,
    required String machine,
    this.clock = DateTime.now,
  }) : source = fingerprint([machine, account]).substring(0, 16);

  final File settings;
  final Directory local;
  final String source;
  final DateTime Function() clock;

  bool enabled = true, busy = false, stopped = false;
  String? target, lastSaved, lastCopied, issue, _shareFrom;
  late String _next;
  final _missed = <String>{}, _copies = <String>{};
  int get pending => _missed.length + _copies.length;
  DateTime get _now => ulaanbaatarClock(clock());
  String get today => loanDate(_now);
  String get destination => target ?? local.path;
  String get nextDay => _next;
  String _name(String day) => 'Oyudent-$day-$source.json';
  File report(String day) => File('${local.path}/${_name(day)}');

  void initialize() {
    local.createSync(recursive: true);
    if (!settings.existsSync()) {
      _next = today;
      _persist();
      return;
    }
    final data = jsonDecode(settings.readAsStringSync()) as RecordRow;
    String date(Object? s) {
      if (s is! String ||
          parseLoanDate(s) == null ||
          loanDate(parseLoanDate(s)!) != s) {
        throw const FormatException('Тайлангийн огноо буруу байна.');
      }
      return s;
    }

    enabled = data['enabled'] as bool;
    _next = date(data['next']);
    target = data['target'] as String?;
    _shareFrom = target == null ? null : date(data['shareFrom']);
    lastSaved = data['saved'] == null ? null : date(data['saved']);
    lastCopied = data['copied'] == null ? null : date(data['copied']);
    _missed.addAll((data['missed'] as List).map(date));
    _copies.addAll((data['copies'] as List).map(date));
  }

  void _persist() {
    settings.parent.createSync(recursive: true);
    final tmp = File('${settings.path}.$pid.tmp');
    tmp.writeAsStringSync(
      jsonEncode({
        'enabled': enabled,
        'next': _next,
        'target': target,
        'shareFrom': _shareFrom,
        'saved': lastSaved,
        'copied': lastCopied,
        'missed': _missed.toList(),
        'copies': _copies.toList(),
      }),
      flush: true,
    );
    tmp.renameSync(settings.path);
  }

  void configure({required bool active, required String? folder}) {
    if (busy || stopped) throw StateError('Тайлан ажиллаж байна.');
    if (folder != null && folder.trim().isEmpty) throw const FormatException();
    final old = (enabled, target, _next, lastCopied, _shareFrom);
    final copies = {..._copies};
    if (!enabled && active && _next.compareTo(today) < 0) _next = today;
    enabled = active;
    if (folder != target) {
      target = folder;
      _shareFrom = folder == null ? null : today;
      // Changing the recipient must not forward any old private report.
      _copies.clear();
      lastCopied = null;
    }
    try {
      _persist();
      issue = null;
    } catch (_) {
      enabled = old.$1;
      target = old.$2;
      _next = old.$3;
      lastCopied = old.$4;
      _shareFrom = old.$5;
      _copies.addAll(copies);
      rethrow;
    }
  }

  static Future<void> _publish(File file, List<int> bytes) async {
    final temp = File(
      '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
    } finally {
      try {
        if (await temp.exists()) await temp.delete();
      } on FileSystemException {
        /* the share disconnected */
      }
    }
  }

  Future<void> run(BuildDailyReport build, {bool manual = false}) async {
    if (stopped || busy || (!manual && !enabled)) return;
    busy = true;
    try {
      final now = _now;
      final day = loanDate(now);
      final until = loanDate(
        now.hour >= 18 ? now : now.subtract(const Duration(days: 1)),
      );
      final batch = <String>{};
      if (enabled) {
        // Keep the UI responsive during a long catch-up. Resume next tick.
        for (var i = 0; i < 7 && _next.compareTo(until) <= 0; i++) {
          batch.add(_next);
          _missed.add(_next);
          _next = loanDate(parseLoanDate(_next)!.add(const Duration(days: 1)));
        }
        batch.addAll(_missed.take(7));
      }
      if (manual) batch.add(day);
      if (batch.isEmpty && _copies.isEmpty) return;
      issue = null;
      if (batch.isNotEmpty) _persist();
      for (final date in batch) {
        if (stopped) return;
        try {
          final data = await build(date);
          if (stopped) return;
          final bytes = utf8.encode(
            const JsonEncoder.withIndent('  ').convert({
              ...data,
              'schema': 'oyudent-daily-1',
              'date': date,
              'source': source,
              'generatedUtc': clock().toUtc().toIso8601String(),
              'timeZone': 'Asia/Ulaanbaatar',
              'currency': 'MNT',
              'minorUnitsPerMnt': 100,
            }),
          );
          await local.create(recursive: true);
          await _publish(report(date), bytes);
          _missed.remove(date);
          if (lastSaved == null || date.compareTo(lastSaved!) >= 0)
            lastSaved = date;
          if (target != null && date.compareTo(_shareFrom!) >= 0)
            _copies.add(date);
        } catch (_) {
          // Rotate failures so later dates still get retried after a long outage.
          if (_missed.remove(date)) _missed.add(date);
          issue = 'Тайлан бүрдээгүй. Холболт, бүртгэлээ шалгана уу.';
        }
        _persist();
      }
      if (target == null || _copies.isEmpty || stopped) return;
      for (final date in _copies.toList()) {
        if (stopped) return;
        try {
          final bytes = await report(date).readAsBytes();
          if (stopped) return;
          await _publish(File('$target/${_name(date)}'), bytes);
          _copies.remove(date);
          if (lastCopied == null || date.compareTo(lastCopied!) >= 0)
            lastCopied = date;
          _persist();
        } on FileSystemException {
          issue = 'Үндсэн компьютерт холбогдсонгүй. Хуулбар энэ компьютерт хадгалагдсан.';
          break;
        }
      }
    } finally {
      busy = false;
    }
  }
}
