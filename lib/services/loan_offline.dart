import 'loan_api.dart';
import 'loans.dart';

const _conflict = FormatException(
  'Гэрээ эсвэл төлөлт өөрчлөгдсөн байна. Серверийн төлөлттэй тулгана уу.',
);
const _uncertain = FormatException(
  'Өмнөх илгээлт баталгаажаагүй байна. Дахин илгээгүй. Серверт шалгана уу.',
);

bool _sameReceipt(Installment a, Installment b) =>
    a.due == b.due &&
    a.amount == b.amount &&
    a.received == b.received &&
    a.paidDate == b.paidDate &&
    a.note == b.note;

bool _sameVersion(Installment a, Installment b) =>
    a.serverId == b.serverId && a.version == b.version;

LoanBook _replace(
  LoanBook book,
  Loan loan,
  Installment row,
  Installment replacement,
  List<PendingLoanPayment> pending,
) {
  final updated = loan.withRows([
    for (final r in loan.rows) r == row ? replacement : r,
  ]);
  return book.copyWith(
    loans: [for (final l in book.loans) l == loan ? updated : l],
    pending: pending,
  );
}

/// Records a cumulative payment locally. The caller persists this new book
/// before showing success. Editing again keeps the first server snapshot.
LoanBook queueLoanPayment(
  LoanBook book,
  Loan loan,
  Installment row,
  int? received,
  DateTime? paidDate,
) {
  final id = loan.serverId;
  if (id == null ||
      id.trim().isEmpty ||
      loan.name.isEmpty ||
      !book.loans.contains(loan) ||
      book.loans.where((l) => l.serverId == id).length != 1 ||
      !loan.rows.contains(row) ||
      loan.rows
              .where((r) => r.due == row.due && r.amount == row.amount)
              .length !=
          1) {
    throw _conflict;
  }
  final prior = book.pendingFor(loan, row);
  if (prior != null) {
    if (prior.attempted) throw _uncertain;
    _local(book, prior);
  }
  final original = prior?.original ?? row;
  final payment = original.copy()
    ..recordPayment(received, paidDate, loanToday());
  return _replace(book, loan, row, payment, [
    for (final p in book.pending)
      if (p != prior) p,
    if (!_sameReceipt(payment, original))
      PendingLoanPayment(
        loanId: id,
        name: loan.name,
        companyId: loan.companyId,
        contractNumber: loan.serverNumber ?? loan.agreement?.contractNumber,
        original: original,
        payment: payment,
      ),
  ]);
}

({Loan loan, Installment row}) _local(LoanBook book, PendingLoanPayment p) {
  final loans = book.loans.where((l) => l.serverId == p.loanId);
  if (!book.pending.contains(p) || loans.length != 1) throw _conflict;
  final loan = loans.single;
  final rows = loan.rows.where((r) => p.matches(loan, r));
  if (loan.name != p.name ||
      loan.companyId != p.companyId ||
      (loan.serverNumber ?? loan.agreement?.contractNumber) !=
          p.contractNumber ||
      rows.length != 1)
    throw _conflict;
  final row = rows.single;
  final desired = p.payment;
  if (book.pending.where((e) => e.matches(loan, row)).length != 1 ||
      !_sameVersion(row, p.original) ||
      !_sameVersion(row, desired) ||
      !_sameReceipt(row, desired) ||
      row.note != p.original.note ||
      _sameReceipt(p.original, desired))
    throw _conflict;
  return (loan: loan, row: row);
}

LoanBook _resolve(LoanBook book, PendingLoanPayment p, Installment live) {
  final local = _local(book, p);
  return _replace(book, local.loan, local.row, live, [
    for (final other in book.pending)
      if (other != p) other,
  ]);
}

/// Discard one local edit only after the operator has reviewed the current
/// server receipt. Do not accept a different version than the one shown.
Future<LoanBook?> acceptServerPayment(
  LoanBook book,
  LoanApi server,
  PendingLoanPayment entry, {
  required Future<bool> Function(Installment live) confirm,
}) async {
  final local = _local(book, entry);
  Future<Installment> read() async =>
      serverInstallment(await server.readPayment(local.loan, entry.original))!;
  final live = await read();
  if (!await confirm(live.copy())) return null;
  final verified = await read();
  if (!_sameVersion(live, verified) || !_sameReceipt(live, verified)) {
    throw _conflict;
  }
  return _resolve(book, entry, verified);
}

/// Called only by the manual sync action. A durable "attempted" flag precedes
/// every POST. A timeout, crash, stale read or failed final disk write can
/// therefore only trigger a read-only check on the next sync.
Future<({LoanBook book, int synced, List<String> issues})> syncLoanPayments(
  LoanBook book,
  LoanApi server, {
  required bool Function(LoanBook next) save,
}) async {
  var current = book;
  var synced = 0;
  final issues = <String>[];
  bool persist(LoanBook next) {
    try {
      if (save(next)) {
        current = next;
        return true;
      }
    } catch (_) {
      // Do not start or repeat a write when the local journal is unavailable.
    }
    issues.add(
      'Төлөлтийн төлөв энэ компьютерт хадгалагдсангүй. Илгээлтийг зогсоолоо.',
    );
    return false;
  }

  for (var entry in book.pending) {
    final original = entry.original;
    final desired = entry.payment;
    final label = '${entry.name} · ${loanDate(original.due)}';
    try {
      final local = _local(current, entry);
      if ((original.serverId ?? '').trim().isEmpty ||
          (original.version is! int && original.version is! String) ||
          original.version.toString().trim().isEmpty) {
        throw const FormatException(
          'Эх төлөлтийн дугаар эсвэл хувилбар дутуу. Серверийн төлөлттэй тулгана уу.',
        );
      }
      final raw = await server.readPayment(local.loan, original);
      var live = serverInstallment(raw)!;
      if (!_sameReceipt(live, desired)) {
        if (entry.attempted) throw _uncertain;
        if (!_sameVersion(live, original) || !_sameReceipt(live, original)) {
          throw _conflict;
        }
        final value = desired.received;
        // Validate persisted input as well as interactive edits.
        desired.copy().recordPayment(value, desired.paidDate, loanToday());
        final action = value == null
            ? 'UNCONFIRMED'
            : value == 0
            ? 'UNPAID'
            : value == desired.amount
            ? 'PAID'
            : 'AMOUNT';
        final sending = entry.withAttempt();
        if (!persist(
          current.copyWith(
            pending: [
              for (final p in current.pending) p == entry ? sending : p,
            ],
          ),
        ))
          break;
        entry = sending;
        await server.mark(
          [raw],
          action,
          desired.paidDate == null ? '' : loanDate(desired.paidDate!),
          desired.note,
          amount: action == 'AMOUNT' ? loanAmountText(value!) : null,
        );
        live = serverInstallment(
          await server.readPayment(local.loan, original),
        )!;
      }
      final from = int.tryParse('${original.version}');
      final to = int.tryParse('${live.version}');
      if (!_sameReceipt(live, desired) ||
          live.version == original.version ||
          (from != null && (to == null || to <= from))) {
        throw _uncertain;
      }
      if (!persist(_resolve(current, entry, live))) break;
      synced++;
    } on FormatException catch (error) {
      issues.add('$label · ${error.message}');
    } catch (_) {
      issues.add(
        '$label · Серверт баталгаажуулж чадсангүй. Төлөлт энэ компьютерт хэвээр байна.',
      );
    }
  }
  return (book: current, synced: synced, issues: issues);
}
