part of '../main.dart';

extension _OfflineRegister on _PosShellState {
  void _lockRegister() {
    if (!mounted) return;
    _saveDraft();
    draftReady = false;
    offlineExpiry?.cancel();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  Future<void> _enableOfflineRegister() async {
    final id = activeDraftUser, branch = selectedBranchId;
    if (id == null ||
        id != widget.accountId ||
        branch == null ||
        !widget.verifiedProfile ||
        localSession ||
        !isApiConnected) {
      _notice(context, 'Эхлээд онлайнаар нэвтэрч бараагаа татна уу.');
      return;
    }
    final branches = [
      branch,
      for (final b in apiBranches)
        if ('${b['id']}' != branch &&
            _SaleSnapshot.file(
              id,
              '${b['id']}',
              widget.draftDirectory,
            ).existsSync())
          '${b['id']}',
    ];
    final loans = LoanUnlock.eligible(id, access);
    final incoming = access?.can('GET_API_V1_IN_INVOICE_LIST') == true;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Кассыг офлайнаар нээх'),
        content: SizedBox(
          width: 420,
          child: Text(
            'Зөвхөн өөрийн Windows бүртгэл дээр тохируулна уу. Windows Hello баталгаажуулах боломжтой хүн 24 цагийн турш ${branches.length} салбарын хадгалсан бараа, харилцагч, зарлага${incoming ? ", орлогын падаан" : ""}${loans ? ", зээл" : ""} үзэж, борлуулалт${loans ? ", төлөлт" : ""} бүртгэнэ.\n\nЭнэ нь өмнөх офлайн эрхийг солино. Синк хийхдээ онлайнаар нэвтэрнэ. Кассаас гарахад эрх цуцлагдана.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Windows Hello баталгаажуулах'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted || id != activeDraftUser) return;
    final ok = await LoanUnlock().enrollRegister(id, access, branches);
    if (mounted)
      _notice(
        context,
        ok
            ? 'Кассыг 24 цагийн турш офлайнаар нээж болно.'
            : 'Windows Hello баталгаажсангүй.',
        failed: !ok,
      );
  }

  Future<void> _openOfflineRegister() async {
    final grant = widget.offlineGrant!;
    if (!grant.validAt(DateTime.now()) ||
        grant.accountId != activeDraftUser ||
        grant.branches.isEmpty ||
        apiToken.isNotEmpty) {
      _lockRegister();
      return;
    }
    try {
      final data = _SaleSnapshot.read(
        grant.accountId,
        grant.branches.first,
        widget.draftDirectory,
      );
      _installCatalog(data, cached: true, selectBuyer: true);
      apiBranches = apiBranches
          .where((b) => grant.branches.contains('${b['id']}'))
          .toList();
      _readQueueCounts();
      _updateRegister(() {});
      await _offerDraft();
    } catch (_) {
      if (mounted) {
        _notice(
          context,
          'Хадгалсан барааны мэдээлэл олдсонгүй. Онлайнаар нэвтэрнэ үү.',
          failed: true,
        );
        _lockRegister();
      }
    }
  }
}
