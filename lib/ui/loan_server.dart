part of '../main.dart';

/// Contracts a cashier sent to the server. Their schedule on this computer is
/// a copy: payments and company links are changed on the server first.
extension _LoanServerActions on _PosLoansState {
  LoanAccess? get access => widget.access;
  bool get canUpload =>
      widget.server != null &&
      access?.contracts == true &&
      widget.available &&
      !widget.readError;
  List<Loan> get unsent => book.loans.where((l) => l.serverId == null).toList();

  Future<void> uploadLoans() async {
    final server = widget.server, loans = unsent;
    if (server == null || loans.isEmpty) return;
    final unlinked = loans.where((l) => l.companyId == null).length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('${loans.length} гэрээг серверт илгээх үү?'),
        content: SizedBox(
          width: 420,
          child: Text(
            [
              'Илгээсний дараа гэрээ бүх компьютерт харагдана. Төлөлтийг цаашид серверт тэмдэглэнэ.',
              'Серверт байгаа ижил нэртэй гэрээ өөрчлөгдөхгүй.',
              if (unlinked > 0)
                '$unlinked гэрээ байгууллагатай холбогдоогүй байна. Дараа нь холбож болно.',
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Болих'),
          ),
          FilledButton(
            key: const ValueKey('loan-upload-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Илгээх'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await run(() => _send(server, loans));
  }

  Future<void> _send(LoanApi server, List<Loan> loans) async {
    await server.saveContracts(loans);
    if (!mounted) return;
    final next = await server.syncBook(
      book,
      sendLinks: access?.linkCompany == true,
    );
    if (!mounted || !widget.save(next)) return;
    final left = next.loans.where((l) => l.serverId == null).length;
    _notice(
      context,
      left == 0
          ? '${loans.length} гэрээ серверт хадгалагдлаа.'
          : '${loans.length - left} гэрээ серверт хадгалагдлаа. $left гэрээ серверт өөр хуваарь эсвэл төлөлттэй байгаа тул энэ компьютерт үлдлээ.',
      failed: left > 0,
    );
  }

  /// Refreshes the copies of sent contracts. Local contracts never change.
  Future<void> syncLoans() async {
    final server = widget.server;
    if (server == null || !book.loans.any((l) => l.serverId != null)) return;
    final before = book;
    final next = await server.syncBook(before);
    if (mounted && identical(book, before)) widget.save(next);
  }

  Future<void> openServerLoan(Loan loan) async {
    final server = widget.server;
    if (server == null) {
      _notice(
        context,
        'Энэ гэрээний төлөлтийг серверт тэмдэглэнэ. Танд харах эрх алга.',
        failed: true,
      );
      return;
    }
    await _openLoanDetail(
      context,
      server,
      loan.serverId!,
      order: false,
      canMark: access?.mark == true,
    );
    if (mounted) await run(syncLoans);
  }
}
