part of '../main.dart';

class _LoanUnlockSetting extends StatefulWidget {
  const _LoanUnlockSetting({
    required this.accountId,
    required this.access,
    required this.signedIn,
  });
  final String? accountId;
  final LoanAccess? access;
  final bool signedIn;

  @override
  State<_LoanUnlockSetting> createState() => _LoanUnlockSettingState();
}

class _LoanUnlockSettingState extends State<_LoanUnlockSetting> {
  final unlock = LoanUnlock();
  bool busy = false;

  Future<void> change() async {
    final id = widget.accountId;
    if (busy || !widget.signedIn || !LoanUnlock.eligible(id, widget.access))
      return;
    setState(() => busy = true);
    try {
      final revoke = await unlock.enrolled();
      if (!mounted || id != widget.accountId || !widget.signedIn) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            revoke ? 'Офлайн эрхийг цуцлах уу?' : 'Зээлийг офлайнаар нээх',
          ),
          content: SizedBox(
            width: 420,
            child: Text(
              revoke
                  ? 'Дараагийн удаа зээл нээхийн тулд интернэтээр нэвтэрнэ. Энэ компьютерт хадгалсан гэрээ, төлөлт хэвээр үлдэнэ.'
                  : 'Зөвхөн өөрийн Windows бүртгэл дээр идэвхжүүлнэ үү. Энэ бүртгэлд Windows Hello ашиглаж чадах хүн 24 цагийн турш зээлийн мэдээллийг нээх боломжтой. Кассаас гарах эсвэл хэрэглэгч солиход эрх цуцлагдана.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Болих'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                revoke ? 'Эрх цуцлах' : 'Windows Hello баталгаажуулах',
              ),
            ),
          ],
        ),
      );
      if (!mounted || yes != true || id != widget.accountId || !widget.signedIn)
        return;
      if (revoke) {
        unlock.clear();
        _notice(context, 'Офлайн эрхийг цуцаллаа.');
      } else {
        final ok = await unlock.enroll(id!, widget.access);
        if (mounted)
          _notice(
            context,
            ok
                ? 'Windows Hello ашиглан 24 цагийн турш зээлийг офлайнаар нээнэ.'
                : 'Офлайн эрх үүссэнгүй. Windows Hello тохиргоо болон баталгаажуулалтаа шалгана уу.',
            failed: !ok,
          );
      }
    } on FileSystemException {
      if (mounted)
        _notice(context, 'Офлайн эрхийг цуцалж чадсангүй.', failed: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      !unlock.supported ||
          !widget.signedIn ||
          !LoanUnlock.eligible(widget.accountId, widget.access)
      ? const SizedBox.shrink()
      : IconButton(
          key: const ValueKey('loan-unlock-setting'),
          tooltip: 'Windows Hello · Зээлийн офлайн эрх (24 цаг)',
          onPressed: busy ? null : change,
          icon: const Icon(Icons.fingerprint),
        );
}

class _OfflineLoanButton extends StatefulWidget {
  const _OfflineLoanButton({this.enabled = true});
  final bool enabled;

  @override
  State<_OfflineLoanButton> createState() => _OfflineLoanButtonState();
}

class _OfflineLoanButtonState extends State<_OfflineLoanButton> {
  final unlock = LoanUnlock();
  late Future<bool> enrolled = unlock.enrolled();
  bool busy = false;

  Future<void> open() async {
    if (!widget.enabled || busy) return;
    setState(() => busy = true);
    final grant = await unlock.open();
    if (!mounted) return;
    setState(() => busy = false);
    if (!widget.enabled || ModalRoute.of(context)?.isCurrent != true) return;
    if (grant == null) {
      setState(() => enrolled = unlock.enrolled());
      _notice(
        context,
        'Офлайн эрх дууссан эсвэл Windows Hello баталгаажсангүй.',
        failed: true,
      );
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => grant.branches.isEmpty
            ? _OfflineLoans(grant)
            : PosShell(
                initialToken: '',
                accountId: grant.accountId,
                userName: 'Офлайн касс',
                offlineGrant: grant,
                loanAccess: grant.access,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: enrolled,
    builder: (_, status) => status.data != true
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton.icon(
              key: const ValueKey('loan-unlock-open'),
              icon: const Icon(Icons.fingerprint),
              label: const Text('Офлайнаар нээх'),
              onPressed: busy || !widget.enabled ? null : open,
            ),
          ),
  );
}

// Never dispatch an HTTP request from the locally authenticated page, even
// when a new action is added to the shared loans UI.
class _LocalOnlyApi implements OyudentApi {
  @override
  String get token => '';

  @override
  Never noSuchMethod(Invocation invocation) => throw const FormatException(
    'Сервер ашиглахын тулд интернэтээр нэвтэрнэ үү.',
  );
}

class _OfflineLoans extends StatefulWidget {
  const _OfflineLoans(this.grant);
  final OfflineLoanGrant grant;
  @override
  State<_OfflineLoans> createState() => _OfflineLoansState();
}

class _OfflineLoansState extends State<_OfflineLoans>
    with WidgetsBindingObserver {
  final api = _LocalOnlyApi();
  late final File file;
  late final Timer expiry;
  LoanBook book = LoanBook([]);
  bool readError = false;
  bool locked = false;

  @override
  void initState() {
    super.initState();
    final grant = widget.grant;
    WidgetsBinding.instance.addObserver(this);
    expiry = Timer(grant.expires.difference(DateTime.now()), lock);
    if (!grant.validAt(DateTime.now())) {
      WidgetsBinding.instance.addPostFrameCallback((_) => lock());
      return;
    }
    try {
      file = _posFile('loan-tracker', [grant.accountId]);
      if (file.existsSync()) book = LoanBook.restore(file.readAsStringSync());
    } catch (_) {
      readError = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !widget.grant.validAt(DateTime.now()))
      lock();
  }

  @override
  void dispose() {
    expiry.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void lock() {
    if (!mounted || locked) return;
    setState(() => locked = true);
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  bool save(LoanBook next) {
    if (!mounted ||
        locked ||
        readError ||
        !widget.grant.validAt(DateTime.now()))
      return false;
    try {
      _writeLocal(file, next.toJson());
      setState(() => book = next);
      return true;
    } catch (_) {
      _notice(
        context,
        'Зээлийг энэ компьютерт хадгалж чадсангүй.',
        failed: true,
      );
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final grant = widget.grant;
    if (locked || !grant.validAt(DateTime.now()))
      return const SizedBox.shrink();
    final until = grant.expires.toLocal();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Офлайн зээл  ·  ${loanDate(until)} ${TimeOfDay.fromDateTime(until).format(context)} хүртэл',
        ),
        actions: [
          TextButton.icon(
            key: const ValueKey('loan-unlock-lock'),
            onPressed: lock,
            icon: const Icon(Icons.lock_outline),
            label: const Text('Түгжих'),
          ),
        ],
      ),
      body: _LoanScope(
        _LoanTab.all,
        child: _PosLoans(
          api: api,
          server: null,
          products: const [],
          access: grant.access,
          settingsFile: _posFile('loan-settings', [grant.accountId]),
          book: book,
          currentBook: () => book,
          available: !readError,
          readError: readError,
          companies: const [],
          chooseCompany: (_) async => null,
          initialCompany: null,
          save: save,
        ),
      ),
    );
  }
}
