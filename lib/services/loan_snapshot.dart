import 'loan_api.dart';
import 'loan_review.dart';
import 'loans.dart';

const _incomplete = FormatException(
  'Гэрээ, төлөлтийн жагсаалт дутуу эсвэл өөрчлөгдсөн байна. Дахин татна уу.',
);

String? _text(Object? value) {
  if (value == null) return null;
  if (value is! String && value is! int) throw _incomplete;
  final text = '$value'.trim();
  return text.isEmpty ? null : text;
}

String _clean(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[\u200B-\u200D\u2060\uFEFF]'), '')
    .replaceAll(RegExp(r'[\s_]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'\.docx$'), '')
    .replaceAll(RegExp(r' *№ *'), ' №')
    .trim();

String _number(String? text) =>
    _clean(text ?? '').replaceFirst(RegExp(r'^№ *'), '');

/// Only the reviewed foreign-currency reference rows are added. Literal
/// dates may be incomplete and are never parsed into live installments.
LoanBook keepHeldWorkbook(LoanBook local, LoanBook held) {
  const invalid = FormatException(
    'Тусдаа хуудасны нэр, валют, мөрийн тоо, дүнг эх гэрээтэй тулгана уу.',
  );
  if (held.loans.isNotEmpty ||
      held.pending.isNotEmpty ||
      held.drafts.isNotEmpty ||
      held.review.isEmpty ||
      held.excluded.isEmpty) {
    throw invalid;
  }
  final names = <String>{}, numbers = <String>{};
  void remember(Object? source, [Object? number]) {
    final name = _clean(source?.toString() ?? '');
    names.add(name);
    if (name.contains('№')) numbers.add(_number(name.split('№').last));
    numbers.add(_number(number?.toString()));
  }

  for (final loan in local.loans) {
    remember(loan.source, loan.agreement?.contractNumber);
    remember(loan.serverSource, loan.serverNumber);
    remember(loan.serverFile);
  }
  for (final draft in local.drafts) {
    remember(draft.source, draft.contractNumber);
  }
  for (final row in local.review) {
    if (row.length >= 2) remember(row.first, row[1]);
  }
  for (final row in local.excluded) {
    if (row.isNotEmpty) remember(row.first);
  }
  int money(Object? value) {
    if (value is! num) throw invalid;
    return loanMinorUnits('$value') ?? (throw invalid);
  }

  final grouped = <String, List<List<Object?>>>{};
  for (final row in held.excluded) {
    if ((row.length != 6 && row.length != 9) || row.first is! String) {
      throw invalid;
    }
    (grouped[row.first as String] ??= []).add(row);
  }
  for (final header in held.review) {
    if (header.length != 7 ||
        header.first is! String ||
        (header[1] != null && header[1] is! String) ||
        header[2] != 'Тусдаа' ||
        !const {'USD', 'EUR'}.contains(header[3]) ||
        (header[6] != null && header[6] is! String))
      throw invalid;
    final source = header.first as String;
    final name = _clean(source);
    final number = _number(header[1] as String?);
    final embedded = name.contains('№') ? _number(name.split('№').last) : '';
    if (name.isEmpty ||
        name.contains(RegExp(r'[/\\]')) ||
        (number.isNotEmpty && embedded.isNotEmpty && number != embedded)) {
      throw invalid;
    }
    if (names.contains(name) ||
        (number.isNotEmpty && numbers.contains(number)) ||
        (embedded.isNotEmpty && numbers.contains(embedded))) {
      throw FormatException(
        '$source · Энэ нэр эсвэл дугаартай гэрээ бүртгэлтэй байна.',
      );
    }
    remember(source, number);
    final rows = grouped.remove(source);
    if (rows == null || rows.length != header[4] || rows.length > 600)
      throw invalid;
    var total = 0;
    for (final (index, row) in rows.indexed) {
      final amount = money(row[4]);
      if (row[1] != index + 1 ||
          (row[2] != null && row[2] is! String) ||
          row[3] != header[3] ||
          amount <= 0 ||
          row[5] != 'Тусдаа' ||
          (row.length == 9 &&
              ((row[6] != null && money(row[6]) > amount) ||
                  (row[7] != null && row[7] is! String) ||
                  (row[8] != null && row[8] is! String))))
        throw invalid;
      total += amount;
    }
    if (total != money(header[5])) throw invalid;
  }
  if (grouped.isNotEmpty) throw invalid;
  return local.copyWith(
    review: [
      ...local.review,
      for (final row in held.review) [...row],
    ],
    excluded: [
      ...local.excluded,
      for (final row in held.excluded) [...row],
    ],
  );
}

/// A read-only, complete pair of tracker lists. No import, company link,
/// receipt or cache write takes place while downloading or comparing it.
class LoanSnapshot {
  LoanSnapshot.cached(this.book);

  final LoanBook book;
  final _warnings = <String>{};
  List<String> get warnings => List.unmodifiable(_warnings);
  late final _identities = {
    for (final loan in book.loans) loan: _Identity.loan(loan),
  };

  // Reuse the same index for server warnings, duplicate checks and matching
  // every local agreement during merge. Never select a winner on a collision.
  late final _byGuard = _buildIndex();
  Map<String, List<Loan>> _buildIndex() {
    final result = <String, List<Loan>>{};
    for (final entry in _identities.entries) {
      for (final key in entry.value.guardKeys) {
        (result[key] ??= []).add(entry.key);
      }
    }
    return result;
  }

  static Future<LoanSnapshot> fetch(LoanApi api) async {
    final started = DateTime.now().toUtc();
    final (:contracts, :payments) = await api.readLists();
    final grouped = <String, List<Installment>>{};
    for (final row in payments.values) {
      final id = _text(row['loanId']);
      final contract = contracts[id];
      if (id == null || contract == null) throw _incomplete;
      final name = _text(row['name']);
      final number = _text(row['contractNumber'] ?? row['contract_number']);
      final contractNumber = _text(
        contract['contractNumber'] ?? contract['contract_number'],
      );
      final paidDate =
          row['paidDate'] ??
          row['paid_date'] ??
          row['paidAt'] ??
          row['paid_at'];
      final item = serverInstallment(row);
      if (row['name'] is! String ||
          name == null ||
          contract['name'] is! String ||
          (name != contract['name'] &&
              _clean(name) != _clean(_text(contract['name']) ?? '')) ||
          (number != contractNumber &&
              !_compatibleNumbers(number, contractNumber)) ||
          (row.containsKey('companyId') &&
              contract.containsKey('companyId') &&
              _text(row['companyId']) != _text(contract['companyId'])) ||
          item == null ||
          (row['version'] != null && _text(row['version']) == null) ||
          (row['note'] != null && row['note'] is! String) ||
          (_text(paidDate) != null && item.paidDate == null)) {
        throw _incomplete;
      }
      (grouped[id] ??= []).add(item);
    }
    final loans = <Loan>[];
    final names = <String>{};
    final lastSuffix = <String, int>{};
    for (final entry in contracts.entries) {
      final row = entry.value;
      final name = _text(row['name']);
      final items = grouped[entry.key];
      if (name == null ||
          _clean(name).isEmpty ||
          items == null ||
          const ['count', 'rowCount', 'scheduleCount'].any(
            (key) =>
                row[key] != null && int.tryParse('${row[key]}') != items.length,
          )) {
        throw _incomplete;
      }
      items.sort((a, b) => a.due.compareTo(b.due));
      final label = Loan(name, items).name;
      var display = label;
      var n = lastSuffix[label] ?? 1;
      while (!names.add(_clean(display))) {
        display = '$label (${++n})';
      }
      if (n > 1) lastSuffix[label] = n;
      loans.add(
        Loan(display, items)
          ..serverId = entry.key
          ..serverSource = name
          ..serverNumber = _text(
            row['contractNumber'] ?? row['contract_number'],
          )
          ..serverFile = _text(row['sourceFile'] ?? row['source_file'])
          ..companyId = _text(row['companyId']),
      );
    }
    final snapshot = LoanSnapshot.cached(
      LoanBook(loans, lastSyncedAt: started),
    );
    for (final group in snapshot._byGuard.values) {
      final first = snapshot._identities[group.first]!;
      for (final loan in group.skip(1)) {
        if (!first.compatible(snapshot._identities[loan]!)) continue;
        snapshot._warnings.add(
          '${group.first.name} · ${loan.name} · Серверт давхардсан байж болзошгүй хоёр гэрээ байна.',
        );
      }
    }
    return snapshot;
  }

  static bool _compatibleNumbers(String? a, String? b) {
    if (a == null || b == null) return true;
    final first = _number(a), second = _number(b);
    return first.isEmpty || second.isEmpty || first == second;
  }

  List<Loan> _matches(_Identity candidate) {
    final hits = <Loan>{
      for (final key in candidate.guardKeys)
        for (final loan in _byGuard[key] ?? const <Loan>[])
          if (candidate.compatible(_identities[loan]!)) loan,
    };
    if (candidate.heldFilename == null && hits.length <= 1)
      return hits.toList();
    // Preserve ledger order for ambiguous matches. Held foreign agreements
    // can also match by filename or by amounts without a complete schedule.
    return [
      for (final entry in _identities.entries)
        if (hits.contains(entry.key) || candidate.heldMatch(entry.value))
          entry.key,
    ];
  }

  List<Loan> matchesReview(ReviewedAgreement record) =>
      _matches(_Identity.review(record));

  List<Loan> matches(Loan candidate, {String? filename}) =>
      _matches(_Identity.loan(candidate, filename: filename));

  /// A missing company can be linked separately after confirmation. A
  /// different server company or any receipt discrepancy is never accepted.
  Loan? verifiedUpload(Loan candidate) {
    final identity = _Identity.loan(candidate);
    final hits = _matches(identity);
    if (hits.length != 1) return null;
    final loan = hits.single;
    if (loan.serverId == null ||
        (loan.companyId != null && loan.companyId != candidate.companyId) ||
        !identity.exact(_identities[loan]!))
      return null;
    final byDate = {for (final row in loan.rows) row.due: row};
    if (byDate.length != loan.rows.length) return null;
    for (final row in candidate.rows) {
      final actual = byDate.remove(row.due);
      if (actual == null ||
          actual.amount != row.amount ||
          actual.received != row.received ||
          actual.paidDate != row.paidDate ||
          actual.note != row.note)
        return null;
    }
    return byDate.isEmpty ? loan : null;
  }

  String? _reason(_Identity candidate) {
    final hits = _matches(candidate);
    if (hits.isEmpty) {
      bool known(Object? source, [Object? number, bool byNumber = false]) =>
          candidate.labels.contains(_clean(source?.toString() ?? '')) ||
          (candidate.numbers.contains(_number(number?.toString())) &&
              (byNumber ||
                  candidate.guardKeys.contains(
                    'number:${loanContractKey('$source', '$number')?.replaceFirst('\n', ':')}',
                  )));
      // Held foreign rows keep a file name, not a buyer, so their number alone
      // still needs review.
      bool held(List<Object?> r) =>
          r.length > 3 && const {'USD', 'EUR'}.contains(r[3]);
      if (book.drafts.any((d) => known(d.borrower, d.contractNumber)) ||
          book.drafts.any((d) => known(d.source)) ||
          book.review.any((r) => r.length >= 2 && known(r[0], r[1], held(r))) ||
          book.excluded.any((r) => r.isNotEmpty && known(r.first))) {
        return 'Энэ нэр эсвэл дугаартай гэрээ, ноорог бүртгэлтэй байна.';
      }
      return null;
    }
    final different = hits.any((l) {
      final known = _identities[l]!;
      return known.numbers.isNotEmpty &&
          candidate.numbers.isNotEmpty &&
          !known.numbers.any(candidate.numbers.contains);
    });
    final names = hits.map((l) => l.name).join(', ');
    return different
        ? '$names · Гэрээний дугаар өөр боловч эх файл эсвэл нэр, хуваарь давхцаж байна. Тулгаж шалгана уу.'
        : '$names · Ижил гэрээ бүртгэлтэй байж болзошгүй. Дахин оруулахаас өмнө шалгана уу.';
  }

  String? duplicateReason(Loan candidate, {String? filename}) =>
      _reason(_Identity.loan(candidate, filename: filename));

  /// Do not reuse an existing number even if the new borrower or the
  /// schedule differs. This stricter rule applies only to new contracts.
  String? registrationProblem(Loan candidate) {
    final keys = candidate.numberKeys;
    if (book.loans.any((loan) => loan.numberKeys.any(keys.contains))) {
      return loanNumberInUse;
    }
    return duplicateReason(candidate);
  }

  String? duplicateReasonForReview(ReviewedAgreement record) =>
      _reason(_Identity.review(record));
  static String? cachedDuplicateReason(
    LoanBook local,
    Loan candidate, {
    String? filename,
  }) =>
      LoanSnapshot.cached(local).duplicateReason(candidate, filename: filename);
  static String? cachedDuplicateReasonForReview(
    LoanBook local,
    ReviewedAgreement record,
  ) => LoanSnapshot.cached(local).duplicateReasonForReview(record);

  /// Server IDs always take precedence. A local-only contract can acquire
  /// one only with an unambiguous, numbered name and identical installments.
  LoanBook merge(LoanBook local) {
    final stamp = book.lastSyncedAt;
    if (stamp == null || local.lastSyncedAt?.isAfter(stamp) == true) {
      throw _incomplete;
    }
    final byId = {for (final loan in book.loans) loan.serverId: loan};
    final linked = {for (final loan in local.loans) ?loan.serverId};
    if (linked.length != local.loans.where((l) => l.serverId != null).length) {
      throw _incomplete;
    }
    final possible = <Loan, Loan>{};
    final counts = <Loan, int>{};
    for (final loan in local.loans.where((l) => l.serverId == null)) {
      final key = _Identity.loan(loan);
      final matches = _matches(key);
      if (matches.length == 1 &&
          !linked.contains(matches.single.serverId) &&
          key.exact(_identities[matches.single]!) &&
          (loan.companyId == null ||
              loan.companyId == matches.single.companyId) &&
          _safeRows(loan, matches.single)) {
        possible[loan] = matches.single;
        counts.update(matches.single, (n) => n + 1, ifAbsent: () => 1);
      } else if (matches.isNotEmpty) {
        _warnings.add(
          '${loan.name} · Ижил байж болох гэрээг автоматаар нэгтгэсэнгүй.',
        );
      }
    }
    final result = <Loan>[];
    var stale = false;
    for (final loan in local.loans) {
      if (local.hasPending(loan)) {
        result.add(loan);
        continue;
      }
      final next = loan.serverId == null ? possible[loan] : byId[loan.serverId];
      if (next == null ||
          (loan.serverId == null
              ? counts[next] != 1
              : !_safeRows(loan, next))) {
        result.add(loan);
        if (loan.serverId != null) stale = true;
        if (loan.serverId != null || next != null) {
          _warnings.add(
            '${loan.name} · Зөрүүтэй эсвэл дутуу мэдээллийг хуучин хэвээр үлдээлээ.',
          );
        }
        continue;
      }
      linked.add(next.serverId!);
      result.add(
        Loan(
            loan.agreement == null && loan.serverId != null
                ? next.source
                : loan.source,
            next.rows.map((r) => r.copy()).toList(),
            agreement: loan.agreement,
          )
          ..serverId = next.serverId
          ..serverSource = next.serverSource
          ..serverNumber = next.serverNumber ?? loan.serverNumber
          ..serverFile = next.serverFile ?? loan.serverFile
          ..companyId = next.companyId ?? loan.companyId,
      );
    }
    for (final loan in book.loans) {
      if (!linked.contains(loan.serverId)) {
        result.add(loan.withRows(loan.rows.map((r) => r.copy()).toList()));
      }
    }
    return local.copyWith(
      loans: result,
      lastSyncedAt: stale ? local.lastSyncedAt : stamp,
    );
  }

  static bool _safeRows(Loan local, Loan remote) {
    if (local.rows.length != remote.rows.length) return false;
    final byId = {for (final r in remote.rows) r.serverId: r};
    final byDate = {for (final r in remote.rows) r.due: r};
    final seen = <Installment>{};
    for (final row in local.rows) {
      final next = row.serverId == null ? byDate[row.due] : byId[row.serverId];
      if (next == null ||
          !seen.add(next) ||
          row.due != next.due ||
          row.amount != next.amount) {
        return false;
      }
      final version = int.tryParse('${row.version}');
      final current = int.tryParse('${next.version}');
      if (local.serverId != null && version != null) {
        if (current == null || current < version) return false;
        if (current > version) continue;
      }
      if ((row.received != null && row.received != next.received) ||
          (row.paidDate != null && row.paidDate != next.paidDate) ||
          (row.note.isNotEmpty && row.note != next.note)) {
        return false;
      }
    }
    return true;
  }
}

class _Identity {
  final aliases = <String>{}, numbers = <String>{}, labels = <String>{};
  final List<String> rows = [];
  String? company;
  String? heldFilename;
  final List<int> amounts = [];

  void _name(String? value) {
    if (value == null) return;
    final name = _clean(value);
    if (name.isEmpty) return;
    labels.add(name);
    final index = name.lastIndexOf('№');
    final base = index == -1 ? name : name.substring(0, index).trim();
    if (base.isNotEmpty) aliases.add(base);
    if (index != -1) _addNumber(name.substring(index + 1));
  }

  void _addNumber(String? value) {
    final number = _number(value);
    if (number.isNotEmpty) numbers.add(number);
  }

  _Identity.loan(Loan loan, {String? filename}) {
    company = _text(loan.companyId)?.toLowerCase();
    _name(loan.serverSource ?? loan.source);
    _name(loan.serverFile);
    _name(filename);
    _addNumber(loan.serverNumber);
    _addNumber(loan.agreement?.contractNumber);
    for (final row in loan.rows) {
      rows.add('${loanDate(row.due)}:${row.amount}');
      amounts.add(row.amount);
    }
    rows.sort();
  }

  _Identity.review(ReviewedAgreement record) {
    _name(record.borrower);
    final filename = record.field('filename').split(RegExp(r'[/\\]')).last;
    _name(filename);
    if (const {'EUR', 'USD'}.contains(record.field('currency').toUpperCase())) {
      heldFilename = _clean(filename);
    }
    _addNumber(record.number);
    var complete = true;
    for (final row in record.rows) {
      final due = parseLoanDate('${row['due']}');
      if (row['amount'] is! int) {
        amounts.clear();
        rows.clear();
        return;
      }
      amounts.add(row['amount']);
      if (due == null) {
        complete = false;
        continue;
      }
      rows.add('${loanDate(due)}:${row['amount']}');
    }
    if (!complete) rows.clear();
    rows.sort();
  }

  // Held schedules can have incomplete literal dates. Only flag a possible
  // duplicate for review. Never infer dates, convert currency or bind a loan.
  bool heldMatch(_Identity other) {
    final file = heldFilename;
    if (file == null) return false;
    if (file.isNotEmpty && other.labels.contains(file)) return true;
    return rows.isEmpty &&
        amounts.isNotEmpty &&
        amounts.join(',') == other.amounts.join(',') &&
        aliases.map(_borrower).any(other.aliases.map(_borrower).contains);
  }

  // A contract is its buyer plus its number, as on the server. One buyer can
  // have several numbers, and two buyers can share a number.
  bool compatible(_Identity other) =>
      (company == null || other.company == null || company == other.company) &&
      (numbers.isEmpty ||
          other.numbers.isEmpty ||
          numbers.any(other.numbers.contains));

  // Broader keys are only for duplicate warnings. A similar borrower or a
  // reused schedule never supplies the server ID used for a payment.
  late final guardKeys = {
    for (final number in numbers) ...{
      if (aliases.isEmpty) 'number:$number',
      for (final name in aliases) 'number:${_borrower(name)}:$number',
      if (company != null) 'company:$company:$number',
    },
    for (final name in aliases)
      if (rows.isNotEmpty) 'schedule:${_borrower(name)}:${rows.join('|')}',
  };

  static String _borrower(String name) => loanBuyerKey(name);

  bool exact(_Identity other) =>
      numbers.length == 1 &&
      other.numbers.length == 1 &&
      numbers.single == other.numbers.single &&
      aliases.any(other.aliases.contains) &&
      rows.join('|') == other.rows.join('|');
}
