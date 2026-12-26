import 'loans.dart';

/// Each minor unit falls into exactly one segment. Unknown historical
/// receipts must not increase a buyer's confirmed arrears.
class LoanBreakdown {
  int paid = 0, unpaid = 0, pending = 0, unverified = 0;
  int overdue = 0, checks = 0, rows = 0;
  int get total => paid + unpaid + pending + unverified;
  List<int> get amounts => [paid, unpaid, pending, unverified];

  void add(Installment row, DateTime today) {
    rows++;
    paid += row.received ?? 0;
    if (row.received != null) {
      unpaid += row.open;
      if (row.due.isBefore(today)) overdue += row.open;
    } else if (row.due.isBefore(today)) {
      checks++;
      unverified += row.amount;
    } else {
      pending += row.amount;
    }
  }
}

class LoanOverview {
  LoanOverview(Iterable<Loan> loans, this.today) {
    for (final loan in loans) {
      contracts++;
      if (loan.recordedBalance == 0) settled++;
      if (loan.checkDates) dateIssues++;
      for (final row in loan.rows) {
        total.add(row, today);
        final key = DateTime.utc(row.due.year, row.due.month);
        (months[key] ??= LoanBreakdown()).add(row, today);
        if (!row.due.isBefore(today) && row.due.difference(today).inDays < 7) {
          week += row.open;
        }
      }
    }
  }
  final DateTime today;
  final total = LoanBreakdown();
  final months = <DateTime, LoanBreakdown>{};
  int contracts = 0, settled = 0, week = 0, dateIssues = 0;
}
