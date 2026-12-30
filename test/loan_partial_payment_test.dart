import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loans.dart';

LoanDraft _draft(String id, String buyer, String number, {String? company}) =>
    LoanDraft(
      id: id,
      contractNumber: number,
      borrower: buyer,
      companyId: company,
      agreementDate: DateTime.utc(2025),
      total: 10000,
      months: 1,
      firstDue: DateTime.utc(2025, 2),
    );

void main() {
  test('An installment owes what is left after partial receipts', () {
    int? due(Object? paid, [Object? settled = false]) => orderInstallmentDue({
      'id': 1,
      'amount': '100000',
      'paid_amount': paid,
      'is_paid': settled,
    });
    expect(due(null), 10000000);
    expect(due('40000'), 6000000);
    for (final bad in [due('100000'), due('x'), due('0', true)]) {
      expect(bad, isNull);
    }
  });

  test('The invoice list state is read without a second request', () {
    InvoicePayment read(
      String status,
      num paid,
      num balance, {
      bool loan = false,
    }) => InvoicePayment.read({
      'total': '100000',
      'paid_amount': '$paid',
      'balance': '$balance',
      'payment_status': status,
      'is_paid': status == 'PAID',
      'is_loan': loan,
    });
    expect(read('PARTIAL', 40000, 60000).state, PaymentState.partial);
    expect(read('PARTIAL', 40000, 60000).remaining, 6000000);
    expect(read('UNPAID', 0, 100000).state, PaymentState.unpaid);
    expect(read('PAID', 100000, 0).state, PaymentState.paid);
    // The register holds a receipt made against another total.
    expect(read('REVIEW', 40000, 60000).state, PaymentState.unknown);
    // A raised installment makes a loan differ from its invoice.
    final loan = read('PARTIAL', 40000, 70000, loan: true);
    expect((loan.state, loan.remaining), (PaymentState.partial, 7000000));
    expect(read('PARTIAL', 40000, 70000).state, PaymentState.unknown);
  });

  test('Buyers can share a number and one buyer can have several', () {
    final book = LoanBook([]).saveDraft(_draft('a', 'Clinic', '7'));
    expect(book.saveDraft(_draft('b', 'Clinic', '8')).drafts, hasLength(2));
    expect(book.saveDraft(_draft('b', 'Dental', '7')).drafts, hasLength(2));
    expect(
      () => book.saveDraft(_draft('b', '“Clinic” ХХК', '№ 7')),
      throwsFormatException,
    );
    final linked = LoanBook([])
        .saveDraft(_draft('a', 'Clinic', '7', company: 'one'));
    expect(
      () => linked.saveDraft(_draft('b', 'New name', '7', company: 'one')),
      throwsFormatException,
    );
    expect(
      linked.saveDraft(_draft('b', 'Clinic', '7', company: 'two')).drafts,
      hasLength(2),
    );
  });
}
