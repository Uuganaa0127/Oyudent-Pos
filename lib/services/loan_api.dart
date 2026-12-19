import 'package:file_picker/file_picker.dart';

import 'loans.dart';
import 'oyudent_api.dart';

typedef LoanRow = Map<String, dynamic>;

List<LoanRow> loanRows(dynamic value) {
  if (value is Map)
    return loanRows(value['items'] ?? value['rows'] ?? value['data']);
  if (value is! List)
    throw const FormatException('Серверийн жагсаалт дутуу байна.');
  return value.cast<LoanRow>();
}

class LoanAccess {
  LoanAccess(LoanRow user)
    : admin = user['roles'] is List
          ? user['roles'].contains('SUPER_ADMIN')
          : user['roleCode'] == 'SUPER_ADMIN',
      permissions = {
        if (user['perms'] is List)
          ...(user['perms'] as List).whereType<String>(),
      };
  final bool admin;
  final Set<String> permissions;
  bool can(String action) => admin || permissions.contains(action);
  bool get loans => can('GET_API_V1_LOAN_TRACKER_LOANS');
  bool get payments => can('GET_API_V1_LOAN_TRACKER_PAYMENTS');
  bool get detail => can('GET_API_V1_LOAN_TRACKER_LOANS_ID');
  bool get summary => can('GET_API_V1_LOAN_TRACKER_SUMMARY');
  bool get mark => can('POST_API_V1_LOAN_TRACKER_PAYMENTS_MARK');
  bool get upload =>
      can('POST_API_V1_LOAN_TRACKER_IMPORT_PREVIEW') &&
      can('POST_API_V1_LOAN_TRACKER_IMPORT_COMMIT');
}

class TrackerPreview {
  TrackerPreview(this.data)
    : loans = loanRows(data['loans']),
      errors = (data['errors'] as List).map((v) => v.toString()).toList(),
      warnings = (data['warnings'] as List).map((v) => v.toString()).toList();
  final LoanRow data;
  final List<LoanRow> loans;
  final List<String> errors, warnings;
  int get fresh => loans.where((r) => r['exists'] == false).length;
  bool get ready =>
      errors.isEmpty &&
      fresh > 0 &&
      data['token'] is String &&
      data['token'].trim().isNotEmpty;
}

class LoanApi {
  LoanApi(this.api);
  final OyudentApi api;
  static const root = '/loan-tracker';

  Future<dynamic> _data(Future<LoanRow> call) async {
    final body = await call;
    if (body['status'] != 'success')
      throw const FormatException('Сервер үйлдлийг баталгаажуулаагүй байна.');
    return body['data'];
  }

  Future<LoanRow> _map(Future<LoanRow> call) async {
    final data = await _data(call);
    if (data is! LoanRow)
      throw const FormatException('Зээлийн мэдээлэл дутуу байна.');
    return data;
  }

  Future<LoanRow> summary() => _map(api.get('$root/summary'));
  Future<LoanRow> page({
    required bool payments,
    required int number,
    int pageSize = 12,
    String q = '',
    String status = 'ALL',
    String from = '',
    String to = '',
  }) {
    final args = Uri(
      queryParameters: {
        'q': q,
        'status': status,
        'from': from,
        'to': to,
        'page': '$number',
        'pageSize': '$pageSize',
      },
    ).query;
    return _map(api.get('$root/${payments ? 'payments' : 'loans'}?$args'));
  }

  // Use payment IDs for consistency checks. Two installments can share a date.
  Future<LoanBook> exportBook() async {
    final groups = <String, List<Installment>>{};
    final names = <String, String>{};
    final seen = <String>{};
    int? count;
    const inconsistent = FormatException(
      'Төлөлтийн жагсаалт дутуу эсвэл өөрчлөгдсөн байна. Дахин татна уу.',
    );
    for (var number = 1; ; number++) {
      final result = await page(payments: true, number: number, pageSize: 48);
      final total = int.tryParse('${result['total']}');
      final items = loanRows(result['items']);
      if (total == null || total < 0 || (count != null && count != total))
        throw inconsistent;
      if (total == 0)
        throw const FormatException('Татах төлөлт байхгүй байна.');
      count = total;
      if (items.isEmpty || seen.length + items.length > count)
        throw inconsistent;
      for (final r in items) {
        final key = r['loanId']?.toString() ?? '';
        final name = r['name']?.toString().trim() ?? '';
        final due = parseLoanDate('${r['dueDate']}'.split('T').first);
        final amount = loanMinorUnits('${r['amount']}');
        final paid = loanMinorUnits('${r['paidAmount']}');
        if (key.isEmpty ||
            name.isEmpty ||
            r['id'] == null ||
            !seen.add('${r['id']}') ||
            names.putIfAbsent(key, () => name) != name ||
            due == null ||
            amount == null ||
            amount == 0 ||
            !r.containsKey('paidAmount') ||
            (r['paidAmount'] != null && (paid == null || paid > amount)))
          throw inconsistent;
        groups
            .putIfAbsent(key, () => [])
            .add(
              Installment(
                due,
                amount,
                received: paid,
                note: r['note']?.toString() ?? '',
              ),
            );
      }
      if (seen.length == count) break;
    }
    final used = <String>{};
    final loans = <Loan>[];
    for (final e in groups.entries) {
      final name = names[e.key]!;
      var unique = name;
      var suffix = 1;
      while (!used.add(unique.toLowerCase())) {
        unique = '$name (${++suffix})';
      }
      e.value.sort((a, b) => a.due.compareTo(b.due));
      loans.add(Loan(unique, e.value));
    }
    return LoanBook(loans);
  }

  Future<LoanRow> detail(String id) =>
      _map(api.get('$root/loans/${Uri.encodeComponent(id)}'));
  Future<TrackerPreview> preview(PlatformFile file) async {
    if (!file.name.toLowerCase().endsWith('.xlsx') ||
        file.bytes == null ||
        file.size > 10 * 1024 * 1024 ||
        file.bytes!.length > 10 * 1024 * 1024) {
      throw const FormatException('10 МБ хүртэлх .xlsx файл сонгоно уу.');
    }
    return TrackerPreview(
      await _map(api.upload('$root/import/preview', files: {'file': file})),
    );
  }

  Future<LoanRow> commit(TrackerPreview preview) {
    if (!preview.ready)
      throw const FormatException('Урьдчилан шалгалт амжилтгүй байна.');
    return _map(
      api.post('$root/import/commit', {'token': preview.data['token']}),
    );
  }

  Future<void> mark(
    List<LoanRow> rows,
    String action,
    String date,
    String note, {
    String? amount,
  }) async {
    if (rows.isEmpty ||
        rows.any((r) => r['id'] == null || r['version'] == null) ||
        rows.map((r) => r['id']).toSet().length != rows.length)
      throw const FormatException(
        'Хувилбар дутуу эсвэл мөр давхардсан. Шинэчилнэ үү.',
      );
    if (!const {'PAID', 'UNPAID', 'UNCONFIRMED', 'AMOUNT'}.contains(action))
      throw const FormatException('Төлөв буруу байна.');
    if (action == 'PAID' || action == 'AMOUNT') _validatePaymentDate(date);
    final cents = loanMinorUnits(amount ?? '');
    if (action == 'AMOUNT' &&
        (rows.length != 1 ||
            cents == null ||
            cents > (loanMinorUnits('${rows.first['amount']}') ?? -1)))
      throw const FormatException('Төлсөн дүнг шалгана уу.');
    await _data(
      api.post('$root/payments/mark', {
        'rows': [
          for (final r in rows) {'id': r['id'], 'version': r['version']},
        ],
        'action': action,
        'paidDate': date,
        'note': note.trim(),
        if (action == 'AMOUNT')
          'amount': amount!.replaceAll(RegExp(r'[\s₮,]'), ''),
      }),
    );
  }

  void _validatePaymentDate(String date) {
    final parsed = parseLoanDate(date);
    if (parsed == null || parsed.isAfter(loanToday()))
      throw const FormatException('Төлсөн огноог шалгана уу.');
  }

  Future<List<LoanRow>> orderList({bool today = false}) async {
    final result = await api.get(
      today ? '/order-loan/due-today' : '/order-loan/list?no_paginate=1',
    );
    return loanRows(result['data'] ?? result);
  }

  Future<LoanRow> order(String id, {bool byOrder = false}) => _map(
    api.get(
      '/order-loan/${byOrder ? 'by-order' : 'detail'}/${Uri.encodeComponent(id)}',
    ),
  );
  Future<void> saveOrderRow(
    LoanRow row, {
    required bool editing,
    required String date,
    required String amount,
    required String note,
  }) async {
    final cents = loanMinorUnits(amount);
    if (row['id'] == null ||
        row['is_paid'] == true ||
        cents == null ||
        cents <= 0 ||
        parseLoanDate(date) == null)
      throw const FormatException('Огноо болон дүнг шалгана уу.');
    if (!editing) {
      _validatePaymentDate(date);
      final due = loanMinorUnits('${row['amount']}');
      if (due == null || cents < due)
        throw const FormatException('Бүтэн төлөлтийн дүн шаардлагатай.');
    }
    await _data(
      api.post(editing ? '/order-loan/schedule/edit' : '/order-loan/pay', {
        'scheduleId': row['id'],
        if (editing) ...{
          'dueDate': date,
          'amount': cents / 100,
        } else ...{
          'paidDate': date,
          'paidAmount': cents / 100,
        },
        'note': note.trim(),
      }),
    );
  }
}
