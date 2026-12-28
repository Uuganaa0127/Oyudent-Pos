part of '../main.dart';

extension _LoanServerActions on _PosLoansState {
  LoanAccess? get access => widget.access;
  List<Loan> get unsent => _pendingContracts(book, access);
}

List<Loan> _pendingContracts(LoanBook book, LoanAccess? access) => book.loans
    .where(
      (l) =>
          l.serverId == null &&
          (l.agreement?.id.startsWith('docx-') == true
              ? access?.upload == true
              : access?.contracts == true),
    )
    .toList();
