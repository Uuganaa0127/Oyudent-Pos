import 'package:flutter/foundation.dart' show listEquals;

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
  bool get contracts => can('POST_API_V1_LOAN_TRACKER_CONTRACTS');
  bool get linkCompany => can('POST_API_V1_LOAN_TRACKER_LOANS_ID_COMPANY');
  bool get upload =>
      can('POST_API_V1_LOAN_TRACKER_IMPORT_PREVIEW') &&
      can('POST_API_V1_LOAN_TRACKER_IMPORT_COMMIT');
}

/// The tracker distinguishes a blank payment (unconfirmed) from confirmed
/// zero. Order schedules expose a separate settlement flag instead.
Installment? serverInstallment(LoanRow row, {bool order = false}) {
  DateTime? day(dynamic value) =>
      parseLoanDate('$value'.split(RegExp('[T ]')).first);
  final due = day(row[order ? 'due_date' : 'dueDate']);
  final amount = loanMinorUnits('${row['amount']}');
  if (due == null || amount == null || amount <= 0) return null;
  final raw = row[order ? 'paid_amount' : 'paidAmount'];
  var received = loanMinorUnits('$raw');
  if (raw != null && received == null) return null;
  if (order) {
    if (row['is_paid'] == true) {
      // Older order schedules may only expose a full settlement flag.
      received ??= amount;
      if (received != amount) return null;
    } else if (row['is_paid'] == false) {
      received ??= 0;
      if (received >= amount) return null;
    }
  } else if (!row.containsKey('paidAmount')) {
    return null;
  }
  if ((received ?? 0) > amount) return null;
  final date = day(
    row['paidDate'] ?? row['paid_date'] ?? row['paidAt'] ?? row['paid_at'],
  );
  return Installment(
    due,
    amount,
    received: received,
    paidDate: (received ?? 0) > 0 && date != null && !date.isAfter(loanToday())
        ? date
        : null,
    note: row['note']?.toString() ?? '',
  );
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
  Future<LoanBook> fetchBook() async {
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
        final installment = serverInstallment(r);
        if (key.isEmpty ||
            name.isEmpty ||
            r['id'] == null ||
            !seen.add('${r['id']}') ||
            names.putIfAbsent(key, () => name) != name ||
            installment == null)
          throw inconsistent;
        groups.putIfAbsent(key, () => []).add(installment);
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
      loans.add(Loan(unique, e.value)..serverId = e.key);
    }
    return LoanBook(loans);
  }

  /// The company of each tracked loan that has one, by loan ID.
  Future<Map<String, String>> companies() async {
    final result = <String, String>{};
    final seen = <String>{};
    for (var number = 1; ; number++) {
      final data = await page(payments: false, number: number, pageSize: 48);
      final items = loanRows(data['items']);
      for (final row in items) {
        seen.add('${row['id']}');
        if (row['companyId'] != null) {
          result['${row['id']}'] = '${row['companyId']}';
        }
      }
      if (items.isEmpty ||
          seen.length >= (int.tryParse('${data['total']}') ?? 0)) {
        return result;
      }
    }
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  /// Contracts already tracked under the same name are left unchanged there,
  /// so sending the same list again after a lost reply is safe.
  Future<void> saveContracts(List<Loan> loans) async {
    String money(int minor) =>
        '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';
    for (var start = 0; start < loans.length; start += 100) {
      try {
        await _map(
          api.post('$root/contracts', {
            'contracts': [
              for (final loan in loans.skip(start).take(100))
                {
                  'name': loan.name,
                  'contractNumber': loan.agreement?.contractNumber ?? '',
                  'companyId': _uuid.hasMatch(loan.companyId ?? '')
                      ? loan.companyId
                      : null,
                  'sourceFile': loan.source,
                  if (loan.agreement != null)
                    'details': loan.agreement!.toJson(),
                  'schedules': [
                    for (final row in loan.rows)
                      {
                        'dueDate': loanDate(row.due),
                        'amount': money(row.amount),
                        'paidAmount': row.received == null
                            ? null
                            : money(row.received!),
                        'paidDate':
                            (row.received ?? 0) > 0 && row.paidDate != null
                            ? loanDate(row.paidDate!)
                            : '',
                        'note': row.note,
                      },
                  ],
                },
            ],
          }),
        );
      } on OyudentApiException catch (e) {
        throw _explain(e);
      }
    }
  }

  Future<void> linkCompany(String loanId, String? companyId) async {
    try {
      await _data(
        api.post('$root/loans/${Uri.encodeComponent(loanId)}/company', {
          'companyId': companyId,
        }),
      );
    } on OyudentApiException catch (e) {
      throw _explain(e);
    }
  }

  FormatException _explain(OyudentApiException e) => FormatException(
    e.status == 404 || e.status == 405
        ? 'Сервер энэ үйлдлийг хараахан дэмжихгүй байна. Гэрээ энэ компьютерт хэвээр байна.'
        : e.message,
  );

  /// Returns [book] with every sent contract refreshed from the server. A
  /// local contract becomes a server copy only when both schedules and all
  /// receipts are equal, so no payment recorded here can be lost. With
  /// [sendLinks], its company is set where the server has none.
  Future<LoanBook> syncBook(LoanBook book, {bool sendLinks = false}) async {
    final current = await fetchBook();
    final owners = await companies();
    String key(Loan loan) => loan.name.toLowerCase();
    final byId = {for (final l in current.loans) l.serverId!: l};
    final byName = {for (final l in current.loans) key(l): l};
    List<String> rows(Loan loan) => [
      for (final r in loan.rows)
        [
          loanDate(r.due),
          r.amount,
          r.received ?? '-',
          if ((r.received ?? 0) > 0 && r.paidDate != null)
            loanDate(r.paidDate!),
        ].join('|'),
    ]..sort();
    final taken = {for (final l in book.loans) ?l.serverId};
    final loans = <Loan>[];
    for (final loan in book.loans) {
      final sent = loan.serverId != null;
      final remote = sent ? byId[loan.serverId] : byName[key(loan)];
      final id = remote?.serverId;
      if (remote == null ||
          id == null ||
          (!sent &&
              (!listEquals(rows(loan), rows(remote)) || !taken.add(id)))) {
        loans.add(loan);
        continue;
      }
      var company = owners[id];
      final local = loan.companyId;
      if (company == null &&
          !sent &&
          sendLinks &&
          _uuid.hasMatch(local ?? '')) {
        await linkCompany(id, local);
        company = local;
      }
      loans.add(
        Loan(loan.source, remote.rows, agreement: loan.agreement)
          ..companyId = company
          ..serverId = id,
      );
    }
    return LoanBook(
      loans,
      drafts: book.drafts,
      review: book.review,
      excluded: book.excluded,
    );
  }

  Future<LoanRow> detail(String id) =>
      _map(api.get('$root/loans/${Uri.encodeComponent(id)}'));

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
