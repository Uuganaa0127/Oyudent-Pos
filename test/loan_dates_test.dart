import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loans.dart';

void main() {
  final today = DateTime.utc(2026, 9, 12);
  final yesterday = DateTime.utc(2026, 9, 11);
  final tomorrow = DateTime.utc(2026, 9, 13);

  test(
    'Next, overdue and last paid use different dates on an unsorted schedule',
    () {
      final rows = [
        Installment(tomorrow, 1000),
        Installment(DateTime.utc(2026, 8), 500),
        Installment(yesterday, 800, received: 0),
        Installment(
          DateTime.utc(2026, 9, 2),
          1500,
          received: 200,
          paidDate: yesterday,
        ),
        Installment(today, 900, received: 900, paidDate: today),
        Installment(tomorrow, 700, received: 300, paidDate: yesterday),
      ];
      final loan = Loan('A', rows);
      expect(loan.unverified(today), 1);
      expect(loan.overdueSince(today), DateTime.utc(2026, 9, 2));
      expect(loan.overdue(today), 2100);
      expect(loan.next(today)?.due, tomorrow);
      expect(loan.next(today)?.open, 1400);
      expect(loan.lastPaidDate, today);
      rows[4].recordPayment(0, null, today);
      expect(rows[4].status(today), 'Төлөөгүй');
      expect(loan.lastPaidDate, yesterday);
      expect(loan.next(today)?.due, today);
      expect(loan.overdue(today), 2100);
      rows[2].recordPayment(800, today, today);
      rows[3].recordPayment(1500, today, today);
      expect(loan.overdueSince(today), isNull);
      expect(loan.overdue(today), 0);
      expect(loan.unverified(today), 1);
    },
  );

  test('Legacy paid rows stay undated, new dates persist, zero and unknown clear them', () {
    final old = LoanBook.restore(
      jsonEncode({
        'version': 1,
        'loans': [
          {
            'source': 'Sample',
            'rows': [
              [loanDate(yesterday), 16000, 1000, 'Legacy'],
            ],
          },
        ],
        'review': [],
        'excluded': [],
      }),
    );
    expect(old.loans.single.lastPaidDate, isNull);
    final row = old.loans.single.rows.single;
    expect(row.open, 15000);
    row.recordPayment(16000, yesterday, today);
    final stored = LoanBook.restore(jsonEncode(old)).loans.single;
    expect(stored.lastPaidDate, yesterday);
    expect(stored.rows.single.note, 'Legacy');
    expect(stored.rows.single.status(today), 'Төлсөн');
    expect(stored.next(today), isNull);
    expect(stored.overdueSince(today), isNull);
    stored.rows.single.recordPayment(0, yesterday, today);
    expect(stored.rows.single.paidDate, isNull);
    expect(stored.overdue(today), 16000);
    stored.rows.single.recordPayment(null, yesterday, today);
    expect(stored.rows.single.paidDate, isNull);
    expect(stored.overdue(today), 0);
    expect(stored.unverified(today), 1);
  });

  test('Bad amount or receipt date never changes an existing payment', () {
    final row = Installment(
      yesterday,
      1000,
      received: 100,
      paidDate: yesterday,
    );
    for (final (value, date) in [
      (-1, today),
      (1001, today),
      (250, tomorrow),
      (250, null),
    ]) {
      expect(
        () => row.recordPayment(value, date, today),
        throwsFormatException,
      );
      expect(row.received, 100);
      expect(row.paidDate, yesterday);
    }
  });

  test('Matching schedules keep dates only for the same payment', () {
    LoanBook sample(int? paid, [DateTime? date]) => LoanBook([
      Loan('A', [Installment(yesterday, 1000, received: paid, paidDate: date)]),
    ]);
    final previous = sample(400, yesterday);
    for (final next in [sample(null), sample(400)]) {
      expect(next.reconcile(previous).kept, 1);
      expect(next.loans.single.lastPaidDate, yesterday);
    }
    final changed = sample(550);
    expect(changed.reconcile(previous).conflicts, 1);
    expect(changed.loans.single.lastPaidDate, isNull);
    final corrected = sample(400, today);
    expect(corrected.reconcile(previous).conflicts, 1);
    expect(corrected.loans.single.lastPaidDate, today);
  });
}
