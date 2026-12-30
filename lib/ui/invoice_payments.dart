part of '../main.dart';

bool _delivered(LoanRow row) => row['status_code'] == 'ORDER_STATUS_DELIVERED';

class _InvoicePayments {
  _InvoicePayments(this.rows, String? account, Directory? directory) {
    if (account != null && account.trim().isNotEmpty) {
      try {
        final file = _posFile('payment-notes', [account], directory: directory);
        if (file.existsSync())
          notes = jsonDecode(file.readAsStringSync()) as LoanRow;
        notesFile = file;
      } catch (_) {
        notesUnavailable = true;
      }
    }
    for (final row in rows) {
      server[row] = InvoicePayment.read(row);
      if (row['is_loan'] == true) loading = true;
    }
  }

  final List<LoanRow> rows;
  final server = <LoanRow, InvoicePayment>{};
  bool loading = false, notesUnavailable = false, loansUnavailable = false;
  RegisterSnapshot? register;
  bool shared = false, registerUnavailable = false;
  Future<void> readRegister(
    String? actor,
    Directory? directory,
    OyudentApi api,
  ) async {
    if (actor == null || actor.isEmpty) return;
    try {
      final opened = await _findRegister(actor, directory, api);
      if (opened == null) return;
      register = opened.initial ?? await opened.source.read();
      shared = opened.source.shared;
    } catch (_) {
      registerUnavailable = true;
    }
  }

  File? notesFile;
  LoanRow notes = {};

  void restoreBalances(
    File file,
    String account,
    String branch, {
    required bool includeLoans,
  }) {
    if (!file.existsSync()) return;
    final data = jsonDecode(file.readAsStringSync());
    if (data is! Map ||
        data['account'] != account ||
        data['branch'] != branch ||
        data['states'] is! Map) {
      return;
    }
    final states = data['states'] as Map;
    if (states.isEmpty) return;
    for (final row in rows) {
      if (row['branch_id']?.toString() != branch ||
          row['is_loan'] == true && !includeLoans ||
          InvoicePayment.hasExplicitPayment(row)) {
        continue;
      }
      final saved = _savedBalance(states[_balanceStamp(row)], row);
      if (saved != null) server[row] = saved;
    }
  }

  // Share the reconciled amounts with Хяналт. Never cache manual notes,
  // assumed receipts or full debts inferred from an unsettled flag.
  void saveBalances(File file, String account, String branch) {
    final states = <String, List<Object?>>{};
    for (final row in rows) {
      if (row['branch_id']?.toString() != branch ||
          InvoicePayment.hasExplicitPayment(row) ||
          (row['is_loan'] != true &&
              register?.records(row).isNotEmpty != true)) {
        continue;
      }
      final current = payment(row);
      if (current.state == PaymentState.unknown || current.remaining == null)
        continue;
      states[_balanceStamp(row)] = [current.state.name, current.remaining];
    }
    if (states.isEmpty && register == null && !file.existsSync()) return;
    final day = businessDay();
    _writeLocal(file, {
      'account': account,
      'branch': branch,
      'day': day,
      'total': register
          ?.totals(branch, day)
          .values
          .fold<int>(0, (a, b) => a + b),
      'states': states,
    });
  }

  Future<void> loadLoans(LoanApi api) async {
    try {
      final payments = paymentsByOrder(await api.orderList());
      for (final row in rows) {
        if (row['is_loan'] != true || InvoicePayment.hasExplicitPayment(row))
          continue;
        final payment = payments[row['id']?.toString()];
        if (payment != null) server[row] = payment;
      }
    } catch (_) {
      loansUnavailable = true;
    } finally {
      loading = false;
    }
  }

  // A changed invoice amount invalidates any previous cashier note.
  String _key(LoanRow row) => jsonEncode([
    row['id'].toString(),
    row['branch_id'],
    row['invoice_number'],
    invoiceTotal(row),
  ]);

  bool canNote(LoanRow row) =>
      notesFile != null &&
      !shared &&
      !registerUnavailable &&
      (register?.records(row).isEmpty ?? true) &&
      (row['id']?.toString() ?? '').isNotEmpty &&
      row['is_loan'] != true &&
      row['payment_source'] != 'ledger' &&
      server[row]?.state == PaymentState.unknown &&
      !InvoicePayment.hasEvidence(row);

  InvoicePayment payment(LoanRow row) {
    // The register is newer than a list loaded before the last receipt.
    final recorded = register?.payment(row, shared: shared);
    if (recorded != null) return recorded;
    if (row['payment_source'] == 'ledger' &&
        InvoicePayment.hasExplicitPayment(row)) {
      return InvoicePayment.read(row);
    }
    if (notes.isNotEmpty && canNote(row)) {
      final note = notes[_key(row)];
      if (note is bool) {
        return InvoicePayment(
          note ? PaymentState.paid : PaymentState.unpaid,
          local: true,
        );
      }
    }
    return server[row] ?? InvoicePayment.unknown;
  }

  void save(LoanRow row, PaymentState state) {
    if (!canNote(row)) return;
    final next = {...notes};
    if (state == PaymentState.unknown) {
      next.remove(_key(row));
    } else {
      next[_key(row)] = state == PaymentState.paid;
    }
    _writeLocal(notesFile!, next.isEmpty ? null : next);
    notes = next;
  }
}

class _PaymentBadge extends StatelessWidget {
  const _PaymentBadge(this.payment);
  final InvoicePayment payment;

  @override
  Widget build(BuildContext context) {
    final (color, background, icon) = switch (payment.state) {
      PaymentState.paid => (green, activeSurface, Icons.check_circle_outline),
      PaymentState.unpaid => (errorInk, errorSurface, Icons.pending_outlined),
      PaymentState.partial => (
        warningInk,
        warningSurface,
        Icons.pie_chart_outline,
      ),
      PaymentState.unknown => (muted, deepSpaceMid, Icons.help_outline),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 5),
          Text(
            payment.local
                ? '${payment.state.label} · Энэ төхөөрөмж'
                : payment.shared
                ? '${payment.state.label} · Дундын'
                : payment.state.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
