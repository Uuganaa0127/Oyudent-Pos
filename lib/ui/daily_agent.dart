part of '../main.dart';

extension _DailyReports on _PosShellState {
  void _stopDaily() {
    _dailyTimer?.cancel();
    _daily?.stopped = true;
    _daily = null;
  }

  void _startDaily() {
    final account = activeDraftUser;
    if (account == null || account.trim().isEmpty || apiBranches.isEmpty)
      return;
    try {
      final settings = _posFile('daily-settings', [
        account,
      ], directory: widget.draftDirectory);
      final device = Platform.localHostname;
      final agent = DailyAgent(
        settings: settings,
        local: Directory(
          '${settings.parent.parent.path}${Platform.pathSeparator}Daily reports',
        ),
        machine: device,
        clock: widget.reportClock,
        account: account,
      )..initialize();
      _daily = agent;
      _dailyTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => _runDaily(agent),
      );
      _runDaily(agent);
    } catch (_) {
      _notice(
        context,
        'Өдрийн тайлангийн тохиргоог уншиж чадсангүй.',
        failed: true,
      );
    }
  }

  Future<void> _runDaily(DailyAgent agent, {bool manual = false}) async {
    if (!mounted || agent.stopped || agent.busy || activeDraftUser == null)
      return;
    Future<_DaySource>? source;
    try {
      await agent.run((day) async {
        source ??= _DaySource.load(
          _api,
          activeDraftUser!,
          widget.draftDirectory,
          List.of(apiCompanies),
          List.of(apiBranches),
          loanReadError ? null : loanBook,
        );
        return (await source!).build(day, agent);
      }, manual: manual);
    } catch (_) {
      agent.issue =
          'Тайлан хадгалагдсангүй. Хавтасны эрх болон сул зайг шалгана уу.';
    }
  }

  Future<void> _openDailyAgent() async {
    final agent = _daily;
    if (agent == null) {
      _notice(
        context,
        'Тайлан бэлэн биш байна. Нэвтрэлт, хадгалах хавтсаа шалгана уу.',
        failed: true,
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _DailyDialog(agent: agent, run: () => _runDaily(agent, manual: true)),
    );
  }
}

/// One order query and register snapshot for a whole catch-up batch. Branch
/// selection on the checkout screen must never narrow a daily export.
class _DaySource {
  _DaySource(
    this.api,
    this.rows,
    this.branches,
    this.payments,
    this.loans, {
    this.server = false,
  });

  /// The admin system builds the whole day from its own register.
  final bool server;
  final OyudentApi api;
  final List<_Dispatch> rows;
  final List<RecordRow> branches;
  final _InvoicePayments payments;
  final LoanBook loans;

  static Future<_DaySource> load(
    OyudentApi api,
    String actor,
    Directory? dir,
    List<RecordRow> companies,
    List<RecordRow> branches,
    LoanBook? loans,
  ) async {
    if (loans == null)
      throw const FormatException('Зээлийн бүртгэл уншигдсангүй.');
    final register = (await _openRegister(actor, dir, api)).source;
    if (register is ServerRegister) {
      return _DaySource(
        api,
        const [],
        branches,
        _InvoicePayments([], null, null),
        loans,
        server: true,
      );
    }
    final snapshot = await register.read();
    final ids = {
      for (final b in branches)
        if (b['id'] != null) b['id'].toString(),
    };
    final rows = (await _salesDispatches(
      api,
      companies,
      branches,
    )).where((d) => ids.contains(d.row['branch_id']?.toString())).toList();
    final payments =
        _InvoicePayments(
            [
              for (final d in rows)
                if (d.sale) d.row,
            ],
            actor,
            dir,
          )
          ..shared = register.shared
          ..register = snapshot;
    if (payments.loading) await payments.loadLoans(LoanApi(api));
    return _DaySource(api, rows, branches, payments, loans);
  }

  Future<RecordRow> _invoice(RecordRow row) async {
    final id = _field(row, ['id']);
    if (id == null) throw const FormatException('Зарлагын дугаар дутуу байна.');
    final details = row['items'] is List && (row['items'] as List).isNotEmpty
        ? row
        : await api.orderDetails(id);
    if ((details['id'] != null && details['id'].toString() != id) ||
        (details['branch_id'] != null &&
            details['branch_id'].toString() != row['branch_id'].toString())) {
      throw const FormatException('Баримтын дугаар эсвэл салбар зөрсөн байна.');
    }
    final items = _asMapList(details['items'], requiredList: true);
    if (items.length != (details['items'] as List).length)
      throw const FormatException();
    final buyer =
        _field(row, [
          'company_name',
          'customer_name',
          'buyer_name',
          'contact_name',
        ]) ??
        _field(details, [
          'company_name',
          'customer_name',
          'buyer_name',
          'contact_name',
        ]);
    return dailyInvoice(
      {...row, 'company_name': buyer},
      payments.payment(row),
      items,
    );
  }

  Future<RecordRow> _serverReport(String day, DailyAgent agent) async {
    final data = (await api.get('/pos/daily-report?day=$day'))['data'];
    final ids = {
      for (final b in branches) _field(b, ['id']),
    };
    final reports = data is Map && data['date'] == day
        ? loanRows(data['branches'])
              .where((b) => ids.contains(b['branchId']))
              .toList()
        : const <RecordRow>[];
    if (reports.isEmpty)
      throw const FormatException('Серверийн өдрийн тайлан дутуу байна.');
    return {
      'branches': reports,
      'invoiceScope': data['invoiceScope'],
      'receiptScope': data['receiptScope'],
      'warnings': data['warnings'],
      'localLoanBook': dailyLoans(loans, day, parseLoanDate(agent.today)!),
    };
  }

  Future<RecordRow> build(String day, DailyAgent agent) async {
    if (server) return _serverReport(day, agent);
    final orders = rows.where((d) => reportInvoiceDay(d.row) == day).toList();
    final reports = <RecordRow>[];
    for (final branch in branches) {
      final id = _field(branch, ['id']);
      if (id == null) continue;
      final dispatches = orders.where(
        (e) => e.row['branch_id'].toString() == id,
      );
      final sales = dispatches.where((d) => d.sale).toList();
      final invoices = <RecordRow>[];
      for (var i = 0; i < sales.length; i += 4) {
        if (agent.stopped) throw StateError('Гарсан');
        invoices.addAll(
          await Future.wait(sales.skip(i).take(4).map((d) => _invoice(d.row))),
        );
      }
      reports.add(
        dailyBranch(
          id: id,
          name: _refName(branch),
          day: day,
          invoices: invoices,
          register: payments.register!,
          transfers: dispatches.where((d) => d.transfer).length,
          cancelled: dispatches.where((d) => !d.transfer && !d.sale).length,
        ),
      );
    }
    if (reports.isEmpty) throw const FormatException();
    return {
      'branches': reports,
      'invoiceScope': 'all-accessible-branches',
      'receiptScope': payments.shared ? 'shared-register' : 'local-register',
      'warnings': [
        if (payments.notesUnavailable) 'payment-notes-unavailable',
        if (payments.loansUnavailable) 'loan-status-unavailable',
      ],
      'localLoanBook': dailyLoans(loans, day, parseLoanDate(agent.today)!),
    };
  }
}

class _DailyDialog extends StatefulWidget {
  const _DailyDialog({required this.agent, required this.run});
  final DailyAgent agent;
  final Future<void> Function() run;
  @override
  State<_DailyDialog> createState() => _DailyDialogState();
}

class _DailyDialogState extends State<_DailyDialog> {
  DailyAgent get agent => widget.agent;
  Timer? refresh;
  String? feedback;
  bool waiting = false;

  @override
  void initState() {
    super.initState();
    Object status() => (
      agent.busy,
      agent.lastSaved,
      agent.lastCopied,
      agent.pending,
      agent.issue,
    );
    var previous = status();
    refresh = Timer.periodic(const Duration(seconds: 2), (_) {
      final current = status();
      if (mounted && previous != current) {
        previous = current;
        setState(() => waiting = agent.busy);
      }
    });
  }

  @override
  void dispose() {
    refresh?.cancel();
    super.dispose();
  }

  void configure(bool active, String? folder) {
    try {
      agent.configure(active: active, folder: folder);
      setState(() => feedback = null);
    } catch (_) {
      setState(() => feedback = 'Тохиргоог хадгалж чадсангүй.');
    }
  }

  Future<void> choose() async {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Үндсэн компьютерын тайлангийн хавтас',
    );
    if (path == null || !mounted || path == agent.destination) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Тайлан илгээх хавтас'),
        content: SingleChildScrollView(
          child: Text(
            '$path\n\nХарилцагчийн нэр, баримтын мөрүүд болон төлбөрийн дүн энд хадгалагдана. Зөвхөн эрхтэй ажилтан нээх боломжтой хавтас сонгоно уу.'
            '${agent.pending > 0 ? '\nӨмнөх хавтас руу илгээгдээгүй хуулбар энэ компьютер дээр үлдэнэ.' : ''}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Зөвшөөрөх'),
          ),
        ],
      ),
    );
    if (ok == true && mounted)
      configure(agent.enabled, path == agent.local.path ? null : path);
  }

  Future<void> save() async {
    setState(() => feedback = null);
    final result = widget.run();
    setState(() => waiting = true);
    await result;
    if (!mounted) return;
    setState(() {
      waiting = false;
      if (agent.issue == null && agent.lastSaved == agent.today) {
        feedback = agent.target == null
            ? 'Өнөөдрийн тайлан хадгалагдлаа.'
            : 'Өнөөдрийн тайлан илгээгдлээ.';
      }
    });
  }

  Future<void> viewReport() async {
    try {
      final data = jsonDecode(
        await agent.report(agent.lastSaved!).readAsString(),
      ) as RecordRow;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => _DailyPreview(data),
      );
    } catch (_) {
      if (mounted) setState(() => feedback = 'Сүүлийн тайланг нээж чадсангүй.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final remote = agent.target != null;
    final busy = agent.busy || waiting;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 610),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Өдрийн тайлан',
                      style: TextStyle(
                        color: ink,
                        fontWeight: FontWeight.w800,
                        fontSize: 22,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: 'Хаах',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: _rail,
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '18:00',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              fontSize: 28,
                            ),
                          ),
                          Text(
                            'Өдөр бүр · Улаанбаатарын цагаар',
                            style: TextStyle(color: Color(0xFFCAD9EB)),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      key: const ValueKey('daily-enabled'),
                      value: agent.enabled,
                      activeTrackColor: _checkoutGreen,
                      onChanged: busy
                          ? null
                          : (v) => configure(v, agent.target),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                agent.enabled
                    ? 'POS-д нэвтэрсэн үед ажиллана. Алгассан өдрүүдийн тайланг дараагийн нэвтрэлтээр нөхөж хадгална.'
                    : 'Автомат тайлан унтраалттай.',
                style: const TextStyle(color: muted),
              ),
              const Divider(height: 28),
              Row(
                children: [
                  Icon(
                    remote
                        ? Icons.folder_shared_outlined
                        : Icons.desktop_windows_rounded,
                    color: green,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      remote
                          ? 'Үндсэн компьютер руу илгээнэ'
                          : 'Энэ компьютер дээр хадгална',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: ink,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SelectableText(
                agent.destination,
                style: const TextStyle(fontSize: 13, color: muted),
              ),
              Wrap(
                spacing: 6,
                children: [
                  TextButton.icon(
                    onPressed: busy ? null : choose,
                    icon: const Icon(Icons.folder_open, size: 18),
                    label: const Text('Хуваалцсан хавтас сонгох'),
                  ),
                  if (remote)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => configure(agent.enabled, null),
                      child: const Text('Зөвхөн энэ компьютерт'),
                    ),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: agent.destination),
                      );
                      if (mounted)
                        setState(() => feedback = 'Хавтасны замыг хууллаа.');
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Зам хуулах'),
                  ),
                ],
              ),
              const Text(
                'Бүх салбарын борлуулалт, харилцагчийн нэр, баримт, барааны мөр, төлбөр, үлдэгдэл болон зээлийн нэгтгэл.',
                style: TextStyle(color: muted, fontSize: 13),
              ),
              const Divider(height: 26),
              Text(
                'Сүүлд хадгалсан өдөр   ${agent.lastSaved ?? '—'}',
                style: const TextStyle(color: ink, fontWeight: FontWeight.w600),
              ),
              if (remote)
                Text('Сүүлд илгээсэн өдөр   ${agent.lastCopied ?? '—'}'),
              if (agent.pending > 0)
                Text(
                  'Хүлээгдэж буй тайлан   ${agent.pending}',
                  style: const TextStyle(color: warningInk),
                ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: LinearProgressIndicator(),
                ),
              if (agent.issue != null || feedback != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    agent.issue ?? feedback!,
                    style: TextStyle(
                      color: agent.issue == null ? _checkoutGreen : errorInk,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('daily-run'),
                    onPressed: busy ? null : save,
                    icon: Icon(
                      remote ? Icons.send_outlined : Icons.save_alt_rounded,
                      size: 18,
                    ),
                    label: Text(remote ? 'Одоо илгээх' : 'Одоо хадгалах'),
                  ),
                  if (agent.lastSaved != null)
                    OutlinedButton(
                      onPressed: busy ? null : viewReport,
                      child: const Text('Сүүлийн тайлан харах'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DailyPreview extends StatelessWidget {
  const _DailyPreview(this.data);
  final RecordRow data;
  @override
  Widget build(BuildContext context) {
    final loans = data['localLoanBook'] as RecordRow;
    return AlertDialog(
      title: Text('Өдрийн тайлан · ${data['date']}'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final b in _asMapList(data['branches'])) ...[
                Text(
                  '${b['name']}',
                  style: const TextStyle(
                    color: green,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'Хүргэсэн ${b['delivered']}  ·  Дуусаагүй ${b['unfinished']}  ·  Тулгах ${b['balanceUnknown']}',
                ),
                Text(
                  'Борлуулалт ${_mnt(b['deliveredGross'])}  ·  Үлдэгдэл ${_mnt(b['knownOutstanding'])}',
                ),
                Wrap(
                  spacing: 14,
                  children: [
                    for (final m in tenders.entries)
                      Text('${m.value} ${_mnt(b['collected'][m.key])}'),
                  ],
                ),
                for (final invoice in _asMapList(b['invoices']))
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      '${invoice['number'] ?? invoice['id']}  ·  ${invoice['customer'] ?? '—'}',
                    ),
                    subtitle: Text(
                      '${_mnt(invoice['gross'])}  ·  ${PaymentState.values.byName(invoice['payment']).label}',
                    ),
                    children: [
                      for (final item in _asMapList(invoice['items']))
                        ListTile(
                          dense: true,
                          title: Text(
                            [
                              item['product'],
                              item['variant'],
                            ].whereType<String>().join(' · '),
                          ),
                          subtitle: Text(
                            '${item['quantity']} × ${_mnt(item['unitPrice'])}',
                          ),
                        ),
                    ],
                  ),
                const Divider(height: 20),
              ],
              Text(
                'Зээл · ${loans['asOf']}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                'Үлдэгдэл ${_mnt(loans['recordedBalance'])}  ·  Хугацаа хэтэрсэн ${_mnt(loans['confirmedOverdue'])}',
              ),
              if ((data['warnings'] as List).isNotEmpty)
                const Text(
                  'Төлбөрийн зарим мэдээллийг тулгах шаардлагатай.',
                  style: TextStyle(color: warningInk),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Хаах'),
        ),
      ],
    );
  }
}
