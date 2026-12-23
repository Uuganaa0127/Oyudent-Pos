import 'loans.dart';

enum PaymentState {
  paid('Төлсөн'),
  unpaid('Төлөөгүй'),
  partial('Хэсэгчлэн'),
  unknown('Тулгах');

  const PaymentState(this.label);
  final String label;
}

int? invoiceTotal(Map<String, dynamic> order) => loanMinorUnits(
  "${order['total_gross'] ?? order['total_amount'] ?? order['total']}",
);

class InvoicePayment {
  const InvoicePayment(
    this.state, {
    this.remaining,
    this.local = false,
    this.shared = false,
  });
  static const unknown = InvoicePayment(PaymentState.unknown);
  final PaymentState state;
  final int? remaining;
  final bool local, shared;

  static const fields = ['paid_amount', 'balance', 'payment_status', 'is_paid'];
  static bool hasEvidence(Map<String, dynamic> row) =>
      fields.any((key) => row[key] != null);

  // Amounts are in minor units. Shipping, terms and due dates are not receipts.
  static InvoicePayment read(Map<String, dynamic> row, {bool loan = false}) {
    final total = invoiceTotal(row);
    final paid = loanMinorUnits("${row['paid_amount']}");
    final balance = loanMinorUnits("${row['balance']}");
    if ((row['paid_amount'] != null && paid == null) ||
        (row['balance'] != null && balance == null) ||
        (paid != null &&
            balance != null &&
            total != null &&
            paid + balance != total)) {
      return unknown;
    }
    final flag = switch (row['is_paid']) {
      true || 1 || '1' || 'true' => true,
      false || 0 || '0' || 'false' => false,
      _ => null,
    };
    final code = (loan ? row['status_code'] : row['payment_status'])
        ?.toString()
        .toUpperCase();
    final settled = flag == true || code == 'PAID' || code == 'LOAN_PAID';
    final outstanding =
        flag == false || code == 'UNPAID' || code == 'LOAN_OVERDUE';
    final partial = code == 'PARTIAL' || code == 'PARTIALLY_PAID';
    final due =
        balance ?? (paid != null && total != null ? total - paid : null);
    if (due != null && (due < 0 || (total != null && due > total)))
      return unknown;
    if (settled || (due == 0 && ((total ?? 0) > 0 || (paid ?? 0) > 0))) {
      if (outstanding || partial || (due ?? 0) > 0) return unknown;
      return const InvoicePayment(PaymentState.paid, remaining: 0);
    }
    if (partial ||
        (outstanding && (paid ?? 0) > 0) ||
        (due != null &&
            due > 0 &&
            ((paid ?? 0) > 0 || (total != null && due < total)))) {
      if (due == 0 || paid == 0 || (due != null && due == total))
        return unknown;
      return InvoicePayment(PaymentState.partial, remaining: due);
    }
    if (outstanding || (due ?? 0) > 0) {
      return InvoicePayment(PaymentState.unpaid, remaining: due);
    }
    return unknown;
  }
}

// A loan ID is distinct from an order ID. Never join by customer or invoice text.
Map<String, InvoicePayment> paymentsByOrder(List<Map<String, dynamic>> loans) {
  final result = <String, InvoicePayment>{};
  for (final loan in loans) {
    final id = loan['order_id']?.toString() ?? '';
    if (id.isEmpty) continue;
    result[id] = result.containsKey(id)
        ? InvoicePayment.unknown
        : InvoicePayment.read(loan, loan: true);
  }
  return result;
}
