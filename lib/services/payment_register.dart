import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'invoice_payment.dart';
import 'loans.dart';

typedef RecordRow = Map<String, dynamic>;
String fingerprint(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();
String businessDay() => loanDate(loanToday());
String orderKey(RecordRow row) =>
    fingerprint([row['branch_id']?.toString(), row['id']?.toString()]);
String? _invoiceBuyer(RecordRow row) {
  final id = row['company_id']?.toString();
  return id == null || id.trim().isEmpty ? null : id;
}

// /order/list uses null for a walk-in, while /order/:id returns an empty ID.
String invoiceStamp(RecordRow row) => _invoiceStamp(row, _invoiceBuyer(row));
String _invoiceStamp(RecordRow row, String? buyer) => fingerprint([
  orderKey(row),
  buyer,
  row['invoice_number'],
  invoiceTotal(row),
]);
bool eligibleInvoice(RecordRow r) =>
    r['status_code'] == 'ORDER_STATUS_DELIVERED' && eligibleBankInvoice(r);

// A bank statement can document a prepayment before goods are delivered.
// A manual cash, bank or card entry still requires a delivered invoice.
bool eligibleBankInvoice(RecordRow r) =>
    const {
      'ORDER_STATUS_PENDING',
      'ORDER_STATUS_PROCESSING',
      'ORDER_STATUS_SHIPPING',
      'ORDER_STATUS_FAILED_DELIVERY',
      'ORDER_STATUS_DELIVERED',
    }.contains(r['status_code']) &&
    [
      r['branch_id'],
      r['id'],
      r['invoice_number'],
    ].every((x) => x != null && x.toString().trim().isNotEmpty) &&
    !['is_loan', 'isLoan', 'is_internal_transfer', 'isInternalTransfer'].any(
      (field) =>
          const {'true', '1'}.contains(r[field]?.toString().toLowerCase()),
    ) &&
    (invoiceTotal(r) ?? 0) > 0 &&
    // These flags repeat the admin register, whose entries are read directly.
    (r['payment_source'] == 'ledger' ||
        !InvoicePayment.hasEvidence(r) ||
        InvoicePayment.read(r).state == PaymentState.unpaid);

const tenders = {'cash': 'Бэлэн', 'bank': 'Шилжүүлэг', 'card': 'Карт'};

String cleanBankNumber(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[ -]'), '');
bool validBankNumber(String raw) =>
    RegExp(r'^(?:MN\d{18}|\d{6,24})$').hasMatch(cleanBankNumber(raw));

class RegisterSnapshot {
  RegisterSnapshot(this.entries, {this.server = false}) {
    for (final e in entries) {
      if (e['kind'] == 'close') {
        closed[(e['branch'] as String, e['day'] as String)] = e;
      } else if (e['kind'] == 'reverse') {
        reversed.add(e['target'] as String);
      } else if (e['kind'] != 'payment' && e['kind'] != 'unpaid') {
        throw const FormatException('Бүртгэлийн төрөл танигдсангүй.');
      }
    }
    for (final e in entries) {
      if (!['payment', 'unpaid'].contains(e['kind']) ||
          reversed.contains(e['id']))
        continue;
      final key = e['order'] as String;
      byOrder.putIfAbsent(key, () => []).add(e);
      if (e['bankKey'] != null) {
        final dayKey = e['bankKey'] as String;
        bankKeys.add(dayKey);
        if (e['bankEventKey'] == null) {
          _withoutTime.add(dayKey);
        } else {
          bankKeys.add(e['bankEventKey'] as String);
        }
      }
    }
  }
  final List<RecordRow> entries;
  final bool server;
  final byOrder = <String, List<RecordRow>>{};
  final reversed = <String>{}, bankKeys = <String>{};
  final _withoutTime = <String>{};
  bool hasBankPayment(String dayKey, String? eventKey) =>
      _withoutTime.contains(dayKey) || bankKeys.contains(eventKey ?? dayKey);

  final closed = <(String, String), RecordRow>{};
  List<RecordRow> records(RecordRow row) => byOrder[orderKey(row)] ?? const [];
  int received(RecordRow row) =>
      records(row).fold(0, (s, e) => s + (e['amount'] as int));
  int? due(RecordRow row) => eligibleInvoice(row) ? bankDue(row) : null;
  int? bankDue(RecordRow row) {
    // A file register cannot see payments the admin system already holds.
    if (!eligibleBankInvoice(row) ||
        (!server && row['payment_source'] == 'ledger'))
      return null;
    final entries = records(row);
    if (entries.isNotEmpty) {
      final stamp = invoiceStamp(row);
      // Preserve existing empty-ID receipts without relaxing named buyers.
      String? legacy;
      for (final entry in entries) {
        if (entry['stamp'] == stamp) continue;
        if (_invoiceBuyer(row) != null ||
            entry['stamp'] != (legacy ??= _invoiceStamp(row, '')))
          return null;
      }
    }
    final balance = invoiceTotal(row)! - received(row);
    return balance < 0 ? null : balance;
  }

  InvoicePayment? payment(RecordRow row, {required bool shared}) {
    if (records(row).isEmpty || !eligibleBankInvoice(row)) return null;
    final balance = bankDue(row);
    if (balance == null) return InvoicePayment.unknown;
    return InvoicePayment(
      balance == 0
          ? PaymentState.paid
          : received(row) > 0
          ? PaymentState.partial
          : PaymentState.unpaid,
      remaining: balance,
      local: !shared,
      shared: shared,
    );
  }

  Map<String, String> accounts(String branch) {
    final result = <String, String>{};
    for (final e in entries) {
      if (e['branch'] != branch ||
          e['bankNumber'] == null ||
          reversed.contains(e['id']))
        continue;
      result[e['bankNumber'] as String] = e['bankName'] as String? ?? '';
    }
    return result;
  }

  List<RecordRow> activeDay(String branch, String date) => entries
      .where(
        (e) =>
            e['kind'] == 'payment' &&
            e['branch'] == branch &&
            e['day'] == date &&
            !reversed.contains(e['id']),
      )
      .toList();
  Map<String, int> totals(String branch, String date) {
    final result = {for (final t in tenders.keys) t: 0};
    for (final e in activeDay(branch, date)) {
      result[e['method'] as String] =
          result[e['method']]! + (e['amount'] as int);
    }
    return result;
  }
}

// Each write rechecks the revision under an OS file lock. The register must be
// a single filesystem shared by all tills, not a cloud-synced directory.
class PaymentRegister {
  PaymentRegister(this.directory, this.actor, {required this.shared});
  final Directory directory;
  final String actor;
  final bool shared;

  /// The admin system is ready to take over this file.
  bool uploadable = false;
  String get label => shared ? 'Дундын бүртгэл' : 'Зөвхөн энэ төхөөрөмж';
  File get file => File('${directory.path}/oyudent-payments-v1.jsonl');
  static String newId() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static final _inUse = <String>{};
  Future<T> _locked<T>(Future<T> Function() work) async {
    final path = file.absolute.path;
    if (!_inUse.add(path))
      throw const FormatException(
        'Бүртгэл шинэчлэгдэж байна. Дахин оролдоно уу.',
      );
    try {
      return await _withFileLock(work);
    } finally {
      _inUse.remove(path);
    }
  }

  Future<T> _withFileLock<T>(Future<T> Function() work) async {
    if (actor.trim().isEmpty) throw const FormatException('Дахин нэвтэрнэ үү.');
    if (!shared) await directory.create(recursive: true);
    if (!await directory.exists())
      throw const FileSystemException('Төлбөрийн хавтас холбогдоогүй.');
    final handle = await File('${file.path}.lock').open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive);
      return await work();
    } finally {
      await handle.close();
    }
  }

  Future<void> initialize() => _locked(() async {
    if (!await file.exists()) {
      await file.create(exclusive: true);
      await file.writeAsString(
        '${jsonEncode({'format': 'oyudent-1', 'id': newId()})}\n',
        flush: true,
      );
    }
    await _read();
  });
  String? identity;
  Future<RegisterSnapshot> _read() async {
    final raw = await file.readAsString();
    if (!raw.endsWith('\n'))
      throw const FormatException(
        'Бүртгэл дутуу байна. Нөөц хуулбарыг шалгана уу.',
      );
    final lines = const LineSplitter().convert(raw);
    final header = jsonDecode(lines.first);
    if (header['format'] != 'oyudent-1' ||
        header['id'] is! String ||
        (identity != null && identity != header['id']))
      throw const FormatException('Төлбөрийн бүртгэл солигдсон байна.');
    identity = header['id'];
    final rows = <RecordRow>[];
    for (final line in lines.skip(1)) {
      final e = jsonDecode(line) as RecordRow;
      if (e['seq'] != rows.length + 1 ||
          e['id'] is! String ||
          e['branch'] is! String ||
          e['day'] is! String)
        throw const FormatException('Бүртгэлийн дараалал алдагдсан.');
      rows.add(e);
    }
    return RegisterSnapshot(rows);
  }

  Future<RegisterSnapshot> read() => _locked(_read);
  RegisterSnapshot checkDay(RegisterSnapshot book, String branch, String day) {
    if (branch.isEmpty ||
        parseLoanDate(day) == null ||
        day.compareTo(businessDay()) > 0)
      throw const FormatException('Салбар эсвэл огноог шалгана уу.');
    if (book.closed.containsKey((branch, day)))
      throw const FormatException('Энэ өдөр хаагдсан.');
    return book;
  }

  Future<RegisterSnapshot> append(
    String branch,
    String day,
    int revision,
    RecordRow Function(RegisterSnapshot) make, {
    RecordRow? order,
  }) => _locked(() async {
    final book = await _read();
    if (book.entries.length != revision)
      throw const FormatException(
        'Өөр касс бүртгэлийг шинэчилсэн байна. Дахин ачаална уу.',
      );
    checkDay(book, branch, day);
    final row = <String, dynamic>{
      ...make(book),
      'seq': revision + 1,
      'id': newId(),
      'branch': branch,
      'day': day,
      'actor': actor,
      'time': DateTime.now().toUtc().toIso8601String(),
    };
    await file.writeAsString(
      '${jsonEncode(row)}\n',
      mode: FileMode.append,
      flush: true,
    );
    return RegisterSnapshot([...book.entries, row]);
  });
  Future<RegisterSnapshot> record(
    RecordRow order, {
    required int revision,
    required String day,
    required int amount,
    required String method,
    String? bankKey,
    String? bankEventKey,
    String bankNumber = '',
    String bankName = '',
  }) => append(
    order['branch_id']?.toString() ?? '',
    day,
    revision,
    order: {'id': order['id'], 'total_minor': invoiceTotal(order)},
    (book) {
      final date = DateTime.tryParse(order['invoice_date']?.toString() ?? '');
      if (date != null && day.compareTo(loanDate(date)) < 0)
        throw const FormatException(
          'Төлөлтийн өдөр баримтын өдрөөс өмнө байна.',
        );
      final due = method == 'bank' && bankKey != null
          ? book.bankDue(order)
          : book.due(order);
      if (due == null ||
          due <= 0 ||
          amount < 0 ||
          amount > due ||
          (method == 'unpaid'
              ? amount != 0 || book.records(order).isNotEmpty
              : !tenders.containsKey(method) || amount == 0)) {
        throw const FormatException(
          'Баримтын төлөв эсвэл үлдэгдлийг шалгана уу.',
        );
      }
      final number = cleanBankNumber(bankNumber);
      if ((method == 'bank' && bankKey == null && number.isEmpty) ||
          (number.isNotEmpty &&
              (method != 'bank' || !validBankNumber(number))) ||
          (bankName.isNotEmpty && number.isEmpty) ||
          bankName.trim().length > 64) {
        throw const FormatException('Хүлээн авсан дансны дугаарыг шалгана уу.');
      }
      if (bankKey != null &&
          (method != 'bank' ||
              bankKey.isEmpty ||
              book.hasBankPayment(bankKey, bankEventKey)))
        throw const FormatException('Банкны гүйлгээ өмнө бүртгэгдсэн.');
      return {
        'kind': method == 'unpaid' ? 'unpaid' : 'payment',
        'order': orderKey(order),
        'stamp': invoiceStamp(order),
        'number': order['invoice_number'],
        'amount': amount,
        'method': method,
        if (number.isNotEmpty) 'bankNumber': number,
        if (number.isNotEmpty && bankName.trim().isNotEmpty)
          'bankName': bankName.trim(),
        if (bankKey != null) 'bankKey': bankKey,
        if (bankKey != null && bankEventKey != null && bankEventKey != bankKey)
          'bankEventKey': bankEventKey,
      };
    },
  );
  Future<RegisterSnapshot> reverse(
    RecordRow entry,
    int revision,
    String reason,
  ) => append(entry['branch'], entry['day'], revision, (book) {
    if (reason.trim().isEmpty ||
        !book.entries.any(
          (e) =>
              e['id'] == entry['id'] &&
              e['branch'] == entry['branch'] &&
              e['day'] == entry['day'] &&
              ['payment', 'unpaid'].contains(e['kind']),
        ) ||
        book.reversed.contains(entry['id']))
      throw const FormatException(
        'Залруулгын шалтгаан эсвэл мөрийг шалгана уу.',
      );
    return {'kind': 'reverse', 'target': entry['id'], 'reason': reason.trim()};
  });
  Future<RegisterSnapshot> closeDay(
    String branch,
    String day,
    int revision,
    Map<String, int> actual,
    String note,
  ) => append(branch, day, revision, (book) {
    final expected = book.totals(branch, day);
    if (tenders.keys.any((t) => (actual[t] ?? -1) < 0) ||
        (tenders.keys.any((t) => expected[t] != actual[t]) &&
            note.trim().isEmpty))
      throw const FormatException('Дүн болон зөрүүний тайлбарыг бөглөнө үү.');
    return {
      'kind': 'close',
      'expected': expected,
      'actual': actual,
      'note': note.trim(),
    };
  });
}
