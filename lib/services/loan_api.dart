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

// The older Excel importer persists notes but omits the paid-date column.
// Reserve one exact final line so an ordinary date in a note is never read
// as a receipt. Native payment edits leave the original marker in the note.
const _receiptPrefix = '[OYUDENT-POS · Төлсөн огноо';
final _receiptLine = RegExp(
  r'(?:^|\r?\n)\[OYUDENT-POS · Төлсөн огноо (\d{4}-\d{2}-\d{2})\]$',
);

String loanUploadNote(Installment row) {
  if (row.note.contains(_receiptPrefix)) {
    throw const FormatException(
      'Тэмдэглэлд төлсөн огнооны тусгай мөр давхардлаа.',
    );
  }
  final date = row.paidDate;
  if (date == null) return row.note;
  if ((row.received ?? 0) <= 0 || date.isAfter(loanToday())) {
    throw const FormatException('Төлсөн дүн, огноог шалгана уу.');
  }
  final line = '$_receiptPrefix ${loanDate(date)}]';
  return row.note.isEmpty ? line : '${row.note}\n$line';
}

/// The tracker distinguishes a blank payment (unconfirmed) from confirmed
/// zero. Order schedules expose a separate settlement flag instead.
Installment? serverInstallment(
  LoanRow row, {
  bool order = false,
  bool preview = false,
}) {
  DateTime? day(dynamic value) {
    if (value == null || value == '') return null;
    final text = '$value';
    final time = text.indexOf(_timeSeparator);
    return parseLoanDate(time < 0 ? text : text.substring(0, time));
  }

  final due = day(row[order ? 'due_date' : 'dueDate']);
  final amount = loanMinorUnits('${row['amount']}');
  if (due == null || amount == null || amount <= 0) return null;
  final raw = row[order ? 'paid_amount' : 'paidAmount'];
  var received = raw == null ? null : loanMinorUnits('$raw');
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
  final native =
      row['paidDate'] ?? row['paid_date'] ?? row['paidAt'] ?? row['paid_at'];
  var date = day(native);
  var note = row['note']?.toString() ?? '';
  if (!order && note.contains(_receiptPrefix)) {
    final marker = _receiptLine.firstMatch(note);
    if (marker == null) return null;
    note = note.substring(0, marker.start);
    final legacy = parseLoanDate(marker[1]!);
    if (note.contains(_receiptPrefix) ||
        legacy == null ||
        legacy.isAfter(loanToday())) {
      return null;
    }
    date = null;
    for (final key in ['paidDate', 'paid_date', 'paidAt', 'paid_at']) {
      final value = row[key];
      if (value == null || value.toString().trim().isEmpty) continue;
      final parsed = day(value);
      if (parsed == null ||
          parsed.isAfter(loanToday()) ||
          (date != null && date != parsed)) {
        return null;
      }
      date = parsed;
    }
    // Imports start at version 1. Marking the row increments its version
    // without touching the note, even for a reversal or date correction.
    final edited = !preview && (int.tryParse('${row['version']}') ?? 0) > 1;
    if ((received ?? 0) <= 0) {
      if (!edited || date != null) return null;
    } else {
      date ??= legacy;
      if (date != legacy && (preview || (!edited && date.isBefore(legacy)))) {
        return null;
      }
    }
  }
  final version = row['version'];
  return Installment(
    due,
    amount,
    received: received,
    paidDate: (received ?? 0) > 0 && date != null && !date.isAfter(loanToday())
        ? date
        : null,
    note: note,
    serverId: order ? null : row['id']?.toString(),
    version: !order && (version is int || version is String) ? version : null,
  );
}

final _timeSeparator = RegExp('[T ]');

// The order endpoint adds the entire submitted amount to the loan's paid
// total. It cannot settle the remainder of a partially recorded installment.
/// What is still owed on an unsettled order installment, or null when the
/// server's figures cannot be trusted.
int? orderInstallmentDue(LoanRow row) {
  if (row['id'] == null ||
      (row['is_paid'] != null && row['is_paid'] != false)) {
    return null;
  }
  final amount = loanMinorUnits('${row['amount']}');
  final raw = row['paid_amount'] ?? row['paidAmount'];
  final paid = raw == null ? 0 : loanMinorUnits('$raw');
  if (amount == null || paid == null || paid < 0 || paid >= amount) return null;
  return amount - paid;
}

bool canChangeOrderInstallment(LoanRow row) {
  if (row['id'] == null ||
      (row['is_paid'] != null && row['is_paid'] != false)) {
    return false;
  }
  for (final key in ['paid_amount', 'paidAmount']) {
    if (row[key] != null && loanMinorUnits('${row[key]}') != 0) return false;
  }
  return true;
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
    String? loanId,
    String status = 'ALL',
    String from = '',
    String to = '',
  }) {
    final args = Uri(
      queryParameters: {
        'q': q,
        if (loanId != null) 'loanId': loanId,
        'status': status,
        'from': from,
        'to': to,
        'page': '$number',
        'pageSize': '$pageSize',
      },
    ).query;
    return _map(api.get('$root/${payments ? 'payments' : 'loans'}?$args'));
  }

  // The tracker resets oversized requests to 20. Ask for its maximum,
  // following the returned total even on servers that cap pages lower.
  Future<Map<String, LoanRow>> _allRows({
    required bool payments,
    String q = '',
    String? loanId,
  }) async {
    final rows = <String, LoanRow>{};
    int? count;
    const inconsistent = FormatException(
      'Гэрээ, төлөлтийн жагсаалт дутуу эсвэл өөрчлөгдсөн байна. Дахин татна уу.',
    );
    for (var number = 1; ; number++) {
      final result = await page(
        payments: payments,
        number: number,
        pageSize: 100,
        q: q,
        loanId: loanId,
      );
      final total = int.tryParse('${result['total']}');
      final items = result['items'];
      if (total == null ||
          total < 0 ||
          (count != null && count != total) ||
          (result['page'] != null &&
              int.tryParse('${result['page']}') != number) ||
          items is! List ||
          (items.isEmpty && total != 0) ||
          rows.length + items.length > total) {
        throw inconsistent;
      }
      count = total;
      for (final r in items) {
        if (r is! LoanRow) throw inconsistent;
        final rawId = r['id'];
        if (rawId is! String && rawId is! int) throw inconsistent;
        final id = '$rawId'.trim();
        if (id.isEmpty || rows.containsKey(id)) throw inconsistent;
        rows[id] = r;
      }
      if (rows.length == count) return rows;
    }
  }

  /// Two independent reads, with pages within each list kept in order.
  /// Never reuse a read across a write or an operator confirmation.
  Future<({Map<String, LoanRow> contracts, Map<String, LoanRow> payments})>
  readLists({String q = '', String? loanId}) async {
    final lists = await Future.wait([
      _allRows(payments: false, q: q, loanId: loanId),
      _allRows(payments: true, q: q, loanId: loanId),
    ]);
    return (contracts: lists.first, payments: lists.last);
  }

  Future<LoanBook> fetchBook() async =>
      _bookFrom((await _allRows(payments: true)).values);

  /// The server's name search could omit another buyer's contract, so check
  /// every page, including paid loans and contracts with no scheduled rows.
  /// This check needs read access to contracts only and never updates them.
  Future<void> checkNewNumber(String number) async {
    final key = loanNumberKey(number);
    if (key.isEmpty)
      throw const FormatException('Гэрээний дугаар дутуу байна.');
    final rows = await _allRows(payments: false);
    for (final row in rows.values) {
      final name = row['name'];
      final file = row['sourceFile'] ?? row['source_file'];
      final value = row['contractNumber'] ?? row['contract_number'];
      if (name is! String ||
          name.trim().isEmpty ||
          (file != null && file is! String) ||
          (value != null && value is! String && value is! int)) {
        throw const FormatException(
          'Серверийн гэрээний мэдээлэл дутуу байна. Дахин шалгана уу.',
        );
      }
      if (key == loanNumberKey(value?.toString()) ||
          key == loanLabelNumber(name) ||
          key == loanLabelNumber(file?.toString())) {
        throw const FormatException(loanNumberInUse);
      }
    }
  }

  LoanBook _bookFrom(Iterable<LoanRow> payments) {
    final groups = <String, List<Installment>>{};
    final names = <String, String>{};
    if (payments.isEmpty)
      throw const FormatException('Татах төлөлт байхгүй байна.');
    for (final r in payments) {
      final key = r['loanId']?.toString() ?? '';
      final name = r['name']?.toString().trim() ?? '';
      final installment = serverInstallment(r);
      if (key.isEmpty ||
          name.isEmpty ||
          names.putIfAbsent(key, () => name) != name ||
          installment == null)
        throw const FormatException(
          'Төлөлтийн жагсаалт дутуу эсвэл өөрчлөгдсөн байна. Дахин татна уу.',
        );
      groups.putIfAbsent(key, () => []).add(installment);
    }
    final used = <String>{};
    final lastSuffix = <String, int>{};
    final loans = <Loan>[];
    for (final e in groups.entries) {
      final name = names[e.key]!;
      var unique = name;
      var suffix = lastSuffix[name] ?? 1;
      while (!used.add(unique.toLowerCase())) {
        unique = '$name (${++suffix})';
      }
      if (suffix > 1) lastSuffix[name] = suffix;
      e.value.sort((a, b) => a.due.compareTo(b.due));
      loans.add(
        Loan(unique, e.value)
          ..serverId = e.key
          ..serverSource = name,
      );
    }
    return LoanBook(loans);
  }

  /// The company of each tracked loan that has one, by loan ID.
  Future<Map<String, String>> companies() async => {
    for (final row in (await _allRows(payments: false)).values)
      if (row['companyId'] != null) '${row['id']}': '${row['companyId']}',
  };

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
        final saved = await _map(
          api.post('$root/contracts', {
            'contracts': [
              for (final loan in loans.skip(start).take(100))
                {
                  'name': loan.name,
                  'contractNumber':
                      loan.agreement?.contractNumber ??
                      (loan.name.split('№').length == 2
                          ? loan.name.split('№').last.trim()
                          : ''),
                  'companyId': _uuid.hasMatch(loan.companyId ?? '')
                      ? loan.companyId
                      : null,
                  'sourceFile': loan.source,
                  if (loan.agreement != null)
                    'details': loan.agreement!.toJson(
                      includeWordDetails: false,
                    ),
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
        // Older servers do not report a contract that needs review.
        final results = saved['results'];
        final review = [
          if (results is List)
            for (final row in results)
              if (row is LoanRow && row['status'] == 'conflict')
                '${row['reason']}',
        ];
        if (review.isNotEmpty) throw FormatException(review.join('\n'));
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

  static String _name(Object? value) => (value?.toString() ?? '')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ')
      .toLowerCase();

  static List<String> _receipts(
    Iterable<Installment> rows, {
    bool scheduleOnly = false,
  }) => [
    for (final r in rows)
      [
        loanDate(r.due),
        r.amount,
        if (!scheduleOnly) ...[
          r.received ?? '-',
          if ((r.received ?? 0) > 0 && r.paidDate != null)
            loanDate(r.paidDate!),
        ],
      ].join('|'),
  ]..sort();

  static bool _compatibleNumber(Loan loan, LoanRow remote) {
    final number = _name(loan.serverNumber ?? loan.agreement?.contractNumber);
    final other = _name(remote['contractNumber']);
    return number.isEmpty || other.isEmpty || number == other;
  }

  static const _mismatch = FormatException(
    'Гэрээ, байгууллага эсвэл төлөлтийн мэдээлэл зөрж байна. Серверийн гэрээг шалгана уу.',
  );
  static const _ambiguous = FormatException(
    'Төлөлтийг нэг утгаар таних боломжгүй байна. Төлөлт цэсээс шалгана уу.',
  );
  static const _wrongCompany = FormatException(
    'Гэрээний байгууллага зөрж байна. “Серверт илгээх” хэсэгт эсвэл админ системд холбоосыг шалгана уу.',
  );

  // fetchBook appends a display suffix when two different IDs share a name.
  static String _query(Loan loan) =>
      loan.serverSource ??
      (loan.serverId == null
          ? loan.name
          : loan.name.replaceFirst(RegExp(r' \(\d+\)$'), ''));

  Future<LoanRow?> _findContract(Loan loan, {String? expectedServerId}) async =>
      _selectContract(
        loan,
        (await _allRows(
          payments: false,
          q: _query(loan),
          loanId: loan.serverId,
        )).values,
        expectedServerId: expectedServerId,
      );

  LoanRow? _selectContract(
    Loan loan,
    Iterable<LoanRow> contracts, {
    String? expectedServerId,
  }) {
    final query = _query(loan);
    final id = loan.serverId;
    final key = _name(loan.name);
    if (key.isEmpty) throw _mismatch;
    var matches = contracts
        .where(
          (r) =>
              id != null ? r['id'].toString() == id : _name(r['name']) == key,
        )
        .toList();
    // One buyer can have several numbered contracts under the same name.
    if (id == null && matches.length > 1) {
      matches = matches.where((r) => _compatibleNumber(loan, r)).toList();
      final exact = matches
          .where((r) => _name(r['contractNumber']).isNotEmpty)
          .toList();
      if (exact.length == 1) matches = exact;
    }
    if (matches.isEmpty && expectedServerId == null) return null;
    if (matches.length != 1) throw _mismatch;
    final contract = matches.single;
    final remoteName = _name(contract['name']);
    if ((expectedServerId != null &&
            contract['id'].toString() != expectedServerId) ||
        remoteName.isEmpty ||
        (loan.serverSource != null && remoteName != _name(loan.serverSource)) ||
        (remoteName != key && (id == null || remoteName != _name(query))) ||
        !_compatibleNumber(loan, contract))
      throw _mismatch;
    final owner = contract['companyId']?.toString();
    if (!contract.containsKey('companyId') ||
        (owner != null && owner != loan.companyId))
      throw _wrongCompany;
    return contract;
  }

  Future<LoanRow?> _verifiedSchedule(
    Loan loan,
    LoanRow contract, {
    Installment? selected,
  }) async => _selectPayment(
    loan,
    contract,
    (await _allRows(
      payments: true,
      q: _query(loan),
      loanId: contract['id'].toString(),
    )).values,
    selected: selected,
  );

  LoanRow? _selectPayment(
    Loan loan,
    LoanRow contract,
    Iterable<LoanRow> payments, {
    Installment? selected,
    bool scheduleOnly = false,
  }) {
    final rows = <Installment>[];
    LoanRow? target;
    for (final r in payments) {
      if (r['loanId']?.toString() != contract['id'].toString()) continue;
      final current = serverInstallment(r);
      if (current == null ||
          _name(r['name']) != _name(contract['name']) ||
          !_compatibleNumber(loan, r) ||
          (r['companyId'] != null &&
              r['companyId'].toString() != contract['companyId']?.toString()))
        throw _mismatch;
      rows.add(current);
      if (selected == null ||
          current.due != selected.due ||
          current.amount != selected.amount)
        continue;
      if (target != null || (r['version']?.toString().trim() ?? '').isEmpty)
        throw _ambiguous;
      if (selected.serverId != null && selected.serverId != current.serverId)
        throw _mismatch;
      target = r;
    }
    if ((selected != null && target == null) ||
        (contract['count'] != null &&
            int.tryParse('${contract['count']}') != rows.length) ||
        !listEquals(
          _receipts(rows, scheduleOnly: scheduleOnly),
          _receipts(loan.rows, scheduleOnly: scheduleOnly),
        ))
      throw _mismatch;
    return target;
  }

  /// Read-only lookup for a pending local edit. Other installments may have
  /// their own queued receipts, but the scheduled amounts and dates must agree.
  Future<LoanRow> readPayment(Loan loan, Installment original) async {
    final id = loan.serverId;
    if (id == null || id.trim().isEmpty) throw _mismatch;
    final lists = await readLists(q: _query(loan), loanId: id);
    final contract = _selectContract(
      loan,
      lists.contracts.values,
      expectedServerId: id,
    );
    if (contract == null || contract['companyId']?.toString() != loan.companyId)
      throw _mismatch;
    final live = _selectPayment(
      loan,
      contract,
      lists.payments.values,
      selected: original,
      scheduleOnly: true,
    );
    if (live == null) throw _mismatch;
    final payment = serverInstallment(live);
    final paidDate =
        live['paidDate'] ??
        live['paid_date'] ??
        live['paidAt'] ??
        live['paid_at'];
    if (payment == null ||
        payment.version == null ||
        (paidDate != null &&
            paidDate.toString().isNotEmpty &&
            payment.paidDate == null))
      throw _mismatch;
    return live;
  }

  /// For an approved, newly imported contract only. The caller checks link
  /// permissions. No payment is marked and no contract is uploaded here.
  Future<String> linkVerifiedCompany(
    Loan loan, {
    String? expectedServerId,
  }) async {
    final company = loan.companyId;
    if (company == null || !_uuid.hasMatch(company)) throw _wrongCompany;
    final contract = await _findContract(
      loan,
      expectedServerId: expectedServerId,
    );
    if (contract == null) throw _mismatch;
    final id = contract['id'].toString();
    await _verifiedSchedule(loan, contract);
    if (contract['companyId'] == null)
      await _linkVacantCompany(loan, id, company);
    return id;
  }

  Future<LoanRow> _linkVacantCompany(
    Loan loan,
    String id,
    String company,
  ) async {
    // Recheck the same ID immediately before the write. Another operator may
    // have assigned a company while the approval dialog was open.
    final current = await _findContract(loan, expectedServerId: id);
    if (current == null || loan.companyId != company) throw _wrongCompany;
    if (current['companyId'] != null) return current;
    await linkCompany(id, company);
    final fresh = await _findContract(loan, expectedServerId: id);
    if (fresh == null || fresh['companyId']?.toString() != company)
      throw const FormatException(
        'Байгууллагын холбоос баталгаажаагүй байна. Төлөлт хийхээс өмнө серверт шалгана уу.',
      );
    return fresh;
  }

  /// An installment has no persistent payment ID in older ledgers. Verify
  /// the whole schedule before presenting a fresh ID/version to the cashier.
  /// Uploading a missing contract and marking a payment are separate approvals.
  Future<({LoanBook book, LoanRow row})?> preparePayment(
    LoanBook book,
    Loan loan,
    Installment selected, {
    bool allowUpload = false,
    Future<bool> Function()? uploadWord,
    Future<bool> Function()? approveCompanyLink,
  }) async {
    if (book.hasPending(loan))
      throw const FormatException(
        'Энэ гэрээний хүлээгдэж буй төлөлтийг эхлээд сервертэй тулгана уу.',
      );
    if (!book.loans.contains(loan) ||
        !loan.rows.contains(selected) ||
        loan.name.isEmpty)
      throw _mismatch;
    bool sameSlot(Installment row) =>
        row.due == selected.due && row.amount == selected.amount;
    if (loan.rows.where(sameSlot).length != 1) throw _ambiguous;
    final id = loan.serverId;
    final key = _name(loan.name);
    if (id == null && book.loans.where((l) => _name(l.name) == key).length != 1)
      throw _mismatch;
    var contract = await _findContract(loan);
    if (contract == null && id == null) {
      if (allowUpload || uploadWord != null) {
        for (final number in loan.numberKeys) {
          await checkNewNumber(number);
        }
      }
      if (loan.agreement?.id.startsWith('docx-') == true) {
        if (uploadWord != null) {
          if (!await uploadWord()) return null;
          contract = await _findContract(loan);
        }
      } else if (allowUpload) {
        if (loan.companyId != null && !_uuid.hasMatch(loan.companyId!))
          throw _mismatch;
        await saveContracts([loan]);
        contract = await _findContract(loan);
      }
    }
    if (contract == null) {
      throw const FormatException(
        'Сервер дээр тохирох гэрээ олдсонгүй. Гэрээг эхлээд серверт оруулна уу.',
      );
    }
    final remoteId = contract['id'].toString();
    if (book.loans.any((l) => l != loan && l.serverId == remoteId))
      throw _mismatch;
    final company = loan.companyId;
    if (contract['companyId'] == null && company != null) {
      if (approveCompanyLink == null || !_uuid.hasMatch(company))
        throw _wrongCompany;
      await _verifiedSchedule(loan, contract, selected: selected);
      if (!await approveCompanyLink()) return null;
      contract = await _linkVacantCompany(loan, remoteId, company);
    }
    final target = (await _verifiedSchedule(
      loan,
      contract,
      selected: selected,
    ))!;
    if (id != null) return (book: book, row: target);
    final linked =
        loan.withRows([
            for (final row in loan.rows)
              row == selected ? serverInstallment(target)! : row,
          ])
          ..serverId = remoteId
          ..serverSource = contract['name'].toString()
          ..serverNumber = contract['contractNumber']?.toString()
          ..serverFile = contract['sourceFile']?.toString();
    return (
      book: book.copyWith(
        loans: [for (final l in book.loans) l == loan ? linked : l],
      ),
      row: target,
    );
  }

  /// Refresh the receipt from the tracker without touching other local loans.
  Future<LoanBook> refreshPayment(
    LoanBook book,
    LoanRow previous, {
    required Installment expected,
  }) async {
    final loanId = previous['loanId']?.toString();
    final previousRow = serverInstallment(previous);
    const incomplete = FormatException(
      'Төлөлтийн шинэчилсэн мэдээлэл дутуу байна.',
    );
    if (loanId == null || previousRow == null) throw incomplete;
    final matches = book.loans.where((l) => l.serverId == loanId).toList();
    if (matches.length != 1) throw incomplete;
    final loan = matches.single;
    if (book.pendingFor(loan, previousRow) != null) throw incomplete;
    final payments = await _allRows(
      payments: true,
      q: previous['name'].toString(),
      loanId: loanId,
    );
    final fresh = payments[previous['id'].toString()];
    final row = fresh == null ? null : serverInstallment(fresh);
    if (row == null ||
        fresh == null ||
        fresh['id'].toString() != previous['id'].toString() ||
        fresh['loanId']?.toString() != loanId ||
        _name(fresh['name']) != _name(previous['name']) ||
        row.amount != previousRow.amount ||
        row.due != previousRow.due ||
        !listEquals(row.toRow(), expected.toRow()) ||
        (fresh['version'] == previous['version'] &&
            row.received == previousRow.received &&
            row.paidDate == previousRow.paidDate &&
            row.note == previousRow.note))
      throw incomplete;
    final updated = loan.withRows([
      for (final item in loan.rows)
        if (item.amount == row.amount && item.due == row.due) row else item,
    ]);
    return book.copyWith(
      loans: [for (final l in book.loans) l == loan ? updated : l],
    );
  }

  /// Returns [book] with every sent contract refreshed from the server. A
  /// local contract becomes a server copy only when both schedules and all
  /// receipts are equal, so no payment recorded here can be lost. With
  /// [sendLinks], its company is set where the server has none. Pass an empty
  /// [submitted] set for background refreshes to leave unsent loans alone.
  Future<LoanBook> syncBook(
    LoanBook book, {
    bool sendLinks = false,
    Set<Loan>? submitted,
  }) async {
    final lists = await readLists();
    final current = _bookFrom(lists.payments.values);
    final contracts = lists.contracts.values;
    final owners = {
      for (final c in contracts)
        if (c.containsKey('companyId'))
          '${c['id']}': c['companyId']?.toString(),
    };
    final byId = {for (final l in current.loans) l.serverId!: l};
    final byName = <String, LoanRow?>{};
    for (final c in contracts) {
      final name = _name(c['name']);
      byName[name] = byName.containsKey(name) ? null : c;
    }
    final localNames = <String>{};
    for (final l in book.loans) {
      final key = _name(l.name);
      if (!localNames.add(key)) byName[key] = null;
    }
    final taken = {for (final l in book.loans) ?l.serverId};
    final loans = <Loan>[];
    for (final loan in book.loans) {
      if (book.hasPending(loan)) {
        loans.add(loan);
        continue;
      }
      final sent = loan.serverId != null;
      final match = submitted == null || submitted.contains(loan)
          ? byName[_name(loan.name)]
          : null;
      final remote = byId[loan.serverId ?? match?['id']?.toString()];
      final id = remote?.serverId;
      if (remote == null ||
          id == null ||
          !owners.containsKey(id) ||
          (!sent &&
              (match == null ||
                  _name(remote.name) != _name(loan.name) ||
                  !_compatibleNumber(loan, match) ||
                  (loan.companyId != null &&
                      loan.companyId != owners[id] &&
                      !(owners[id] == null &&
                          sendLinks &&
                          _uuid.hasMatch(loan.companyId!))) ||
                  !listEquals(_receipts(loan.rows), _receipts(remote.rows)) ||
                  !taken.add(id)))) {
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
        loan.withRows(remote.rows)
          ..companyId = company
          ..serverSource = loan.serverSource ?? remote.serverSource
          ..serverNumber =
              loan.serverNumber ?? match?['contractNumber']?.toString()
          ..serverFile = loan.serverFile ?? match?['sourceFile']?.toString()
          ..serverId = id,
      );
    }
    return book.copyWith(loans: loans);
  }

  Future<LoanRow> detail(String id) =>
      _map(api.get('$root/loans/${Uri.encodeComponent(id)}'));

  Future<Installment?> mark(
    List<LoanRow> rows,
    String action,
    String date,
    String note, {
    String? amount,
    String? requestId,
  }) async {
    if (rows.isEmpty ||
        rows.any(
          (r) =>
              (r['id']?.toString().trim() ?? '').isEmpty ||
              (r['version']?.toString().trim() ?? '').isEmpty,
        ) ||
        rows.map((r) => r['id'].toString().trim()).toSet().length !=
            rows.length)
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
            cents <= 0 ||
            cents > (loanMinorUnits('${rows.first['amount']}') ?? -1)))
      throw const FormatException('Төлсөн дүнг шалгана уу.');
    await _data(
      api.post('$root/payments/mark', {
        'rows': [
          for (final r in rows) {'id': r['id'], 'version': r['version']},
        ],
        'requestId': ?requestId,
        'action': action,
        'paidDate': date,
        'note': note.trim(),
        if (action == 'AMOUNT')
          'amount': amount!.replaceAll(RegExp(r'[\s₮,]'), ''),
      }),
    );
    final current = rows.length == 1 ? serverInstallment(rows.single) : null;
    if (current == null) return null;
    final received = switch (action) {
      'PAID' => current.amount,
      'AMOUNT' => cents,
      'UNPAID' => 0,
      _ => null,
    };
    return Installment(
      current.due,
      current.amount,
      received: received,
      paidDate: (received ?? 0) > 0 ? parseLoanDate(date) : null,
      note: note.trim(),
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
    // DueToday scans into a nil Go slice on days with no unpaid rows.
    // Only this endpoint's explicit successful null is an empty list.
    if (today &&
        result['status'] == 'success' &&
        result.containsKey('data') &&
        result['data'] == null &&
        result['errors'] == null &&
        !result.containsKey('items') &&
        !result.containsKey('rows')) {
      return const [];
    }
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
    String? requestId,
  }) async {
    final cents = loanMinorUnits(amount);
    if (editing
        ? !canChangeOrderInstallment(row)
        : orderInstallmentDue(row) == null) {
      throw const FormatException('Бүртгэлтэй төлөлтийг серверээс шалгана уу.');
    }
    if (cents == null || cents <= 0 || parseLoanDate(date) == null)
      throw const FormatException('Огноо болон дүнг шалгана уу.');
    if (!editing) {
      _validatePaymentDate(date);
      if (cents > orderInstallmentDue(row)!)
        throw const FormatException('Төлөлт үлдэгдлээс их байна.');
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
          'requestId': ?requestId,
        },
        'note': note.trim(),
      }),
    );
  }
}
