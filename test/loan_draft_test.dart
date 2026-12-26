import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loans.dart';

LoanDraft draft({
  String id = 'local-1',
  String number = 'L-01',
  String borrower = 'Clinic',
  int total = 110000,
  int down = 10000,
  int months = 3,
  List<Installment>? rows,
}) => LoanDraft(
  id: id,
  contractNumber: number,
  borrower: borrower,
  companyId: 'company',
  description: 'Scanner • SN 123',
  phone: '99000001',
  seller: 'Centech',
  agreementDate: DateTime.utc(2027, 1, 1),
  firstDue: DateTime.utc(2027, 1, 31),
  total: total,
  downPayment: down,
  months: months,
  customRows: rows,
);

void main() {
  final first = DateTime.utc(2027, 1, 31);
  test('Editable amounts round-trip all legal precisions, including large contracts', () {
    for (final minor in [
      0,
      1,
      9,
      10,
      100,
      49999,
      12345678912345,
      99999999999999,
    ]) {
      expect(loanMinorUnits(loanAmountText(minor)), minor);
    }
    expect(loanAmountText(123456789), '1,234,567.89');
  });
  test(
    'Generated dates recover after a short month and currency sums exactly',
    () {
      final example = draft();
      expect(example.rows.map((row) => row.amount), [33400, 33300, 33300]);
      expect(example.rows.map((row) => loanDate(row.due)), [
        '2027-01-31',
        '2027-02-28',
        '2027-03-31',
      ]);
      expect(
        LoanDraft.monthAfter(DateTime.utc(2028, 1, 31), 1),
        DateTime.utc(2028, 2, 29),
      );
      for (final months in [1, 4, 6, 12, 60]) {
        for (final price in [110000, 110001, 110099]) {
          final loan = draft(total: price, months: months);
          loan.validate();
          expect(loan.rows.length, months);
          expect(
            loan.rows.fold<int>(0, (s, r) => s + r.amount),
            loan.principal,
          );
        }
      }
    },
  );

  test(
    'Edits persist without affecting balances, confirmation is once only',
    () {
      final before = LoanBook([
        Loan('Old', [Installment(first, 20000)]),
      ]);
      final saved = before.saveDraft(draft());
      final revised = saved.saveDraft(draft(borrower: 'Updated'));
      expect(before.drafts, isEmpty);
      expect(saved.drafts.single.borrower, 'Clinic');
      expect(revised.drafts.single.borrower, 'Updated');
      expect(revised.forCompany('company'), isEmpty);
      expect(revised.week(first), 20000);
      expect(revised.rowCount, 1);
      final restored = LoanBook.restore(jsonEncode(revised));
      expect(restored.loans.single.source, 'Old');
      expect(restored.drafts.single.toJson(), revised.drafts.single.toJson());
      final confirmed = restored.confirmDraft('local-1');
      expect(confirmed.drafts, isEmpty);
      expect(confirmed.rowCount, 4);
      final agreement = LoanBook.restore(jsonEncode(confirmed))
          .forCompany('company')
          .single;
      expect(agreement.name, 'Updated №L-01');
      expect(agreement.total, 100000);
      expect(agreement.agreement!.description, 'Scanner • SN 123');
      expect(agreement.agreement!.phone, '99000001');
      expect(agreement.agreement!.seller, 'Centech');
      expect(() => confirmed.confirmDraft('local-1'), throwsFormatException);
      expect(
        () => confirmed.saveDraft(draft(id: 'another', number: ' l-01 ')),
        throwsFormatException,
      );
      expect(restored.loans.length, 1);
    },
  );

  test(
    'Legacy tracker, later server snapshots and edits preserve local data',
    () {
      final legacy = LoanBook.restore(
        '{"version":1,"loans":[],"review":[],"excluded":[]}',
      );
      final saved = legacy
          .saveDraft(draft())
          .confirmDraft('local-1')
          .saveDraft(draft(id: 'two', number: 'L-02'));
      saved.loans.single.rows.first.received = 12000;
      final incoming = LoanBook([
        Loan('Imported', [Installment(first, 15000)]),
      ]);
      expect(incoming.reconcile(saved).replaced, 0);
      expect(incoming.drafts.single.id, 'two');
      expect(incoming.loans.length, 2);
      expect(incoming.loans.last.paid, 12000);
      final duplicate = LoanBook([Loan(draft().source, draft().rows)]);
      expect(duplicate.reconcile(saved).kept, 1);
      expect(duplicate.loans.single.agreement!.phone, '99000001');
      expect(duplicate.loans.single.paid, 12000);
      final conflicting = LoanBook([
        Loan(draft().source, [Installment(first, 1200)]),
      ]);
      expect(() => conflicting.reconcile(saved), throwsFormatException);
    },
  );

  test('Incomplete or inconsistent terms cannot be confirmed', () {
    for (final loan in [
      draft(number: ' '),
      draft(borrower: ''),
      draft(months: 0),
      draft(months: 61),
      draft(total: 0),
      draft(down: -1),
      draft(down: 110000),
      draft(
        months: 2,
        rows: [Installment(first, 50000), Installment(first, 50000)],
      ),
      draft(months: 1, rows: [Installment(first, 99999)]),
    ]) {
      final book = LoanBook([], drafts: [loan]);
      expect(() => book.confirmDraft(loan.id), throwsFormatException);
      expect(book.loans, isEmpty);
    }
    expect(
      () => LoanBook([]).saveDraft(draft()).saveDraft(draft(id: 'copy')),
      throwsFormatException,
    );
  });

  test('Agreed irregular installments survive draft edits and approval', () {
    final custom = draft(
      months: 2,
      rows: [
        Installment(first, 70000, note: 'item A'),
        Installment(
          DateTime.utc(2027, 3, 2),
          30000,
          received: 500,
          paidDate: first,
        ),
      ],
    );
    final next = LoanBook.restore(jsonEncode(LoanBook([]).saveDraft(custom)));
    final confirmed = next.confirmDraft(custom.id);
    final approved = confirmed.loans.single;
    expect(approved.rows.first.amount, 70000);
    expect(approved.rows.last.due, DateTime.utc(2027, 3, 2));
    expect(approved.rows.last.paidDate, first);
    expect(approved.agreement!.rows.last.paidDate, first);
    expect(approved.rows.first.note, 'item A');
    approved.rows.first.received = 1000;
    expect(approved.agreement!.rows.first.received, isNull);
  });
}
