part of '../main.dart';

String _apiMoney(dynamic v) {
  final number = double.tryParse('$v');
  return number == null ? '—' : '₮${_money(number)}';
}

String _day(dynamic v) =>
    v == null ? '—' : v.toString().split('T').first.split(' ').first;
const _loanStatuses = {
  'ALL': 'Бүгд',
  'UNCONFIRMED': 'Тулгах',
  'OVERDUE': 'Хэтэрсэн',
  'DUE_TODAY': 'Өнөөдөр',
  'UPCOMING': 'Хүлээгдэж буй',
  'PARTIAL': 'Хэсэгчлэн',
  'PAID': 'Төлсөн',
};

Future<String?> _chooseLoanDate(
  BuildContext context,
  String value, {
  bool past = false,
}) async {
  final now = loanToday();
  final initial = parseLoanDate(value) ?? now;
  final picked = await showDatePicker(
    context: context,
    initialDate: past && initial.isAfter(now) ? now : initial,
    firstDate: DateTime(2000),
    lastDate: past ? now : DateTime(2099, 12, 31),
  );
  return picked == null ? null : loanDate(picked);
}

Future<(int, String)?> _orderTerms(
  BuildContext context,
  int current,
  String start,
  bool eligible,
) {
  var months = current == 0 ? 3 : current;
  var date = start.isEmpty ? loanDate(loanToday()) : start;
  return showDialog<(int, String)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: const Text('Зээлээр борлуулах'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!eligible)
              const Text('Байгууллагын зээлийн эрхийг дахин шалгана уу.'),
            TextFormField(
              initialValue: '$months',
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Хугацаа (1–60 сар)',
                errorText: months < 1 || months > 60
                    ? '1–60 сар сонгоно уу.'
                    : null,
              ),
              onChanged: (s) => update(() => months = int.tryParse(s) ?? 0),
            ),
            TextButton(
              onPressed: () async {
                final day = await _chooseLoanDate(ctx, date);
                if (ctx.mounted && day != null) update(() => date = day);
              },
              child: Text('Эхлэх огноо  $date'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          if (current > 0)
            TextButton(
              onPressed: () => Navigator.pop(ctx, (0, '')),
              child: const Text('Зээлгүй'),
            ),
          FilledButton(
            onPressed: !eligible || months < 1 || months > 60
                ? null
                : () => Navigator.pop(ctx, (months, date)),
            child: const Text('Хэрэглэх'),
          ),
        ],
      ),
    ),
  );
}

enum _LoanTab { agenda, all, contracts, payments, local, orders, dueToday }

class _LoanScope extends InheritedWidget {
  const _LoanScope(this.mode, {required super.child, this.openOrderDues});
  final _LoanTab mode;
  final VoidCallback? openOrderDues;
  @override
  bool updateShouldNotify(_LoanScope oldWidget) => oldWidget.mode != mode;
}

class _LoanWorkspace extends StatefulWidget {
  const _LoanWorkspace({
    super.key,
    required this.api,
    required this.access,
    required this.local,
  });
  final OyudentApi api;
  final LoanAccess? access;
  final _PosLoans local;
  @override
  State<_LoanWorkspace> createState() => _LoanWorkspaceState();
}

class _LoanWorkspaceState extends State<_LoanWorkspace> {
  _LoanTab? selected;
  @override
  Widget build(BuildContext context) {
    final rights = widget.access;
    final online = widget.api.token.isNotEmpty;
    final combined =
        widget.local.server != null &&
        widget.local.available &&
        !widget.local.readError;
    final tabs = {
      _LoanTab.agenda: 'Өнөөдөр төлөх',
      if (combined) _LoanTab.all: 'Бүх гэрээ',
      if (online && rights?.loans == true)
        _LoanTab.contracts: 'Серверийн гэрээ',
      if (online && rights?.payments == true) _LoanTab.payments: 'Төлөлт',
      _LoanTab.local: online ? 'Энэ компьютер' : 'Бүх гэрээ',
      if (online) _LoanTab.orders: 'Захиалгын зээл',
      if (online) _LoanTab.dueToday: 'Өнөөдрийн захиалга',
    };
    // Checkout links retain the buyer filter. Roles without a full ledger
    // read only their permitted endpoint for today's list.
    final initial = widget.local.initialCompany != null
        ? (combined ? _LoanTab.all : _LoanTab.local)
        : _LoanTab.agenda;
    final tab = tabs.containsKey(selected) ? selected! : initial;
    final limitedAgenda =
        tab == _LoanTab.agenda &&
        online &&
        !combined &&
        (rights?.payments == true || rights?.loans == true);
    final source = limitedAgenda
        ? (rights?.payments == true ? _LoanTab.payments : _LoanTab.contracts)
        : tab;
    return Column(
      children: [
        Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Color(0xFFE2E9F3))),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              for (final e in tabs.entries)
                ChoiceChip(
                  key: ValueKey('loan-tab-${e.key.name}'),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  backgroundColor: Colors.transparent,
                  side: BorderSide.none,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 9,
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                  avatar: Icon(
                    switch (e.key) {
                      _LoanTab.agenda => Icons.event_available_outlined,
                      _LoanTab.all => Icons.folder_copy_outlined,
                      _LoanTab.contracts => Icons.cloud_outlined,
                      _LoanTab.payments => Icons.payments_outlined,
                      _LoanTab.orders => Icons.receipt_long_outlined,
                      _LoanTab.dueToday => Icons.today_outlined,
                      _LoanTab.local => Icons.computer_outlined,
                    },
                    size: 17,
                    color: tab == e.key
                        ? const Color(0xFF66E0BF)
                        : const Color(0xFF64758C),
                  ),
                  selectedColor: const Color(0xFF112342),
                  labelStyle: TextStyle(
                    fontFamily: 'Segoe UI',
                    color: tab == e.key
                        ? Colors.white
                        : const Color(0xFF415671),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  label: Text(e.value),
                  selected: tab == e.key,
                  onSelected: (_) => setState(() => selected = e.key),
                ),
            ],
          ),
        ),
        Expanded(
          child:
              (tab == _LoanTab.agenda && !limitedAgenda) ||
                  tab == _LoanTab.local ||
                  tab == _LoanTab.all ||
                  (combined && tab == _LoanTab.contracts)
              ? _LoanScope(
                  tab,
                  openOrderDues: online
                      ? () => setState(() => selected = _LoanTab.dueToday)
                      : null,
                  child: widget.local,
                )
              : _ServerLoans(
                  key: ValueKey((tab, source)),
                  mode: source,
                  agenda: limitedAgenda,
                  api: LoanApi(widget.api),
                  access: rights,
                  wordSource: widget.local,
                ),
        ),
      ],
    );
  }
}

class _ServerLoans extends StatefulWidget {
  const _ServerLoans({
    super.key,
    required this.mode,
    required this.wordSource,
    required this.api,
    required this.access,
    this.agenda = false,
  });
  final bool agenda;
  final _LoanTab mode;
  final _PosLoans wordSource;
  final LoanApi api;
  final LoanAccess? access;
  @override
  State<_ServerLoans> createState() => _ServerLoansState();
}

class _ServerLoansState extends State<_ServerLoans> {
  int page = 1, total = 0, epoch = 0;
  String query = '', status = 'ALL', from = '', to = '';
  String? error;
  bool loading = false, sending = false;
  Timer? debounce;
  LoanRow? summary;
  List<LoanRow> rows = [];
  DateTime agendaDay = loanToday();
  bool agendaWarning = false;
  final selected = <LoanRow>{};
  bool get payments => widget.mode == _LoanTab.payments;
  bool get orders =>
      widget.mode == _LoanTab.orders || widget.mode == _LoanTab.dueToday;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  // The tracker labels a partly paid installment PARTIAL before checking
  // DUE_TODAY. For contract-only access, nextDue is the earliest unpaid
  // date across the entire term and can be earlier than today's installment.
  // Ask for both open statuses on this date and combine by contract ID.
  Future<void> _loadAgenda(int revision) async {
    final today = agendaDay;
    final date = loanDate(today);
    final search = query;
    final open = <String, LoanRow>{};
    var warning = false;
    const incomplete = FormatException(
      'Өнөөдрийн жагсаалт дутуу эсвэл өөрчлөгдсөн байна. Дахин татна уу.',
    );
    for (final state
        in payments ? const ['ALL'] : const ['DUE_TODAY', 'PARTIAL']) {
      int? count;
      final seen = <String>{};
      for (var number = 1; ; number++) {
        final result = await widget.api.page(
          payments: payments,
          number: number,
          pageSize: 100,
          q: search,
          status: state,
          from: date,
          to: date,
        );
        if (!mounted || revision != epoch) return;
        final items = loanRows(result['items']);
        final expected = int.tryParse('${result['total']}');
        if (expected == null ||
            (count != null && count != expected) ||
            (result['page'] != null && '${result['page']}' != '$number') ||
            (items.isEmpty && expected != 0) ||
            seen.length + items.length > expected) {
          throw incomplete;
        }
        count = expected;
        for (final row in items) {
          final id = row['id']?.toString().trim() ?? '';
          if (id.isEmpty || !seen.add(id)) throw incomplete;
          if (payments) {
            final item = serverInstallment(row);
            if (item == null || item.due != today) {
              warning = true;
              continue;
            }
            if (item.open <= 0) continue;
          } else {
            final balance = loanMinorUnits('${row['balance']}');
            final due = parseLoanDate(_day(row['nextDue']));
            if (balance == null ||
                balance <= 0 ||
                due == null ||
                due.isAfter(today)) {
              warning = true;
              continue;
            }
          }
          open[id] = row;
        }
        if (seen.length == expected) break;
      }
    }
    rows = open.values.toList();
    total = rows.length;
    agendaWarning = warning;
  }

  Future<void> load({bool reset = false}) async {
    final revision = ++epoch;
    debounce?.cancel();
    setState(() {
      loading = true;
      error = null;
      summary = null;
      selected.clear();
      rows = [];
      if (widget.agenda) {
        agendaDay = loanToday();
        agendaWarning = false;
        total = 0;
      }
      if (reset) page = 1;
    });
    try {
      if (widget.agenda) {
        await _loadAgenda(revision);
        return;
      }
      if (from.isNotEmpty && to.isNotEmpty && from.compareTo(to) > 0)
        throw const FormatException('Огнооны дарааллыг шалгана уу.');
      if (!orders && !widget.agenda && widget.access?.summary == true) {
        widget.api.summary().then((v) {
          if (mounted && revision == epoch) setState(() => summary = v);
        }, onError: (Object _) {});
      }
      final result = orders
          ? null
          : await widget.api.page(
              payments: payments,
              number: page,
              q: query,
              status: status,
              from: from,
              to: to,
            );
      final list = result == null
          ? await widget.api.orderList(today: widget.mode == _LoanTab.dueToday)
          : loanRows(result['items']);
      if (!mounted || revision != epoch) return;
      rows = widget.mode == _LoanTab.dueToday
          ? list.where(_isOpenOrderDue).toList()
          : list;
      total = orders ? rows.length : _asInt(result?['total']);
    } catch (e) {
      if (mounted && revision == epoch) error = '$e';
    } finally {
      if (mounted && revision == epoch) setState(() => loading = false);
    }
  }

  // Older order APIs return only company and invoice labels. Keep those
  // results separate from tracker totals, rejecting known settled rows.
  bool _isOpenOrderDue(LoanRow r) {
    final paid = '${r['is_paid']}'.toLowerCase();
    final status = '${r['status_code']}'.toUpperCase();
    final amount = loanMinorUnits('${r['amount']}');
    final received = loanMinorUnits('${r['paid_amount']}') ?? 0;
    final balance = loanMinorUnits('${r['balance']}');
    final due = parseLoanDate(_day(r['due_date']));
    return paid != 'true' &&
        paid != '1' &&
        status != 'PAID' &&
        (amount == null || amount > received) &&
        balance != 0 &&
        (due == null || due == loanToday());
  }

  Future<void> chart() async {
    setState(() => sending = true);
    late final LoanBook book;
    try {
      book = await widget.api.fetchBook();
    } catch (e) {
      if (mounted) _notice(context, '$e', failed: true);
      return;
    } finally {
      if (mounted) setState(() => sending = false);
    }
    if (mounted)
      await _showLoanChart(
        context,
        book.loans,
        title: 'Серверийн зээлийн тойм',
        note: 'Бүх хуудасны төлөлт · Хайлтын шүүлтүүрээс үл хамаарна.',
      );
  }

  Future<void> importWord() async {
    if (sending) return;
    setState(() => sending = true);
    try {
      final sent = await _wordImport(context, widget.wordSource);
      if (mounted && sent) await load(reset: true);
    } catch (e) {
      if (mounted) _notice(context, _loanTransferError(e), failed: true);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  bool canEdit(String? id) =>
      !widget.agenda &&
      widget.access?.mark == true &&
      (orders || !widget.wordSource.book.pending.any((p) => p.loanId == id));

  Future<void> detail(String id) async {
    await _openLoanDetail(
      context,
      widget.api,
      id,
      order: orders,
      canMark: canEdit(id),
    );
    if (mounted) await load();
  }

  Future<void> mark(List<LoanRow> items, {bool paid = false}) async {
    if (items.any((r) => !canEdit(r['loanId']?.toString()))) return;
    if (await _editServerPayment(context, widget.api, items, markPaid: paid) &&
        mounted)
      await load();
  }

  Widget range(bool start) {
    final date = start ? from : to;
    return TextButton.icon(
      icon: const Icon(Icons.calendar_today, size: 16),
      label: Text(date.isEmpty ? (start ? 'Эхлэх' : 'Дуусах') : date),
      onPressed: () async {
        final value = await _chooseLoanDate(context, date);
        if (value == null || !mounted) return;
        if (start) {
          from = value;
        } else {
          to = value;
        }
        load(reset: true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = orders
        ? rows
              .where(
                (r) => ['company_name', 'invoice_number', 'status_code'].any(
                  (k) => '${r[k] ?? ''}'.toLowerCase().contains(
                    query.toLowerCase(),
                  ),
                ),
              )
              .toList()
        : rows;
    final stats = summary;
    return Column(
      children: [
        if (widget.agenda)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(18, 14, 18, 0),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            decoration: BoxDecoration(
              color: const Color(0xFF112342),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Row(
              children: [
                const Icon(Icons.today_outlined, color: Color(0xFF66E0BF)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        payments
                            ? 'Өнөөдрийн төлөлт · Сервер'
                            : 'Өнөөдрийн гэрээ · Сервер',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        payments
                            ? 'Зөвхөн серверийн төлөлт · Унших горим'
                            : 'Зөвхөн серверийн гэрээ · Гэрээний нийт үлдэгдэл',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFC4D2E6),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  loanDate(agendaDay),
                  style: const TextStyle(
                    color: Color(0xFF66E0BF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 270,
                child: TextField(
                  decoration: InputDecoration(
                    hintText: orders
                        ? 'Байгууллага, нэхэмжлэх'
                        : 'Гэрээний нэр, дугаар',
                    prefixIcon: const Icon(Icons.search),
                  ),
                  onChanged: (s) {
                    query = s.trim();
                    if (orders) {
                      setState(() {});
                      return;
                    }
                    debounce?.cancel();
                    debounce = Timer(
                      const Duration(milliseconds: 350),
                      () => load(reset: true),
                    );
                  },
                ),
              ),
              if (!orders && !widget.agenda) ...[
                _PosSelect<String>(
                  icon: Icons.filter_alt_outlined,
                  value: status,
                  options: _loanStatuses,
                  onChanged: (v) {
                    status = v;
                    load(reset: true);
                  },
                ),
                range(true),
                range(false),
                if (from.isNotEmpty || to.isNotEmpty)
                  IconButton(
                    tooltip: 'Огноо арилгах',
                    onPressed: () {
                      from = to = '';
                      load(reset: true);
                    },
                    icon: const Icon(Icons.clear),
                  ),
              ],
              IconButton(
                tooltip: 'Серверээс шинэчлэх',
                onPressed: loading || sending ? null : () => load(),
                icon: const Icon(Icons.refresh),
              ),
              if (!orders && !widget.agenda && widget.access?.payments == true)
                TextButton.icon(
                  onPressed: sending ? null : chart,
                  icon: const Icon(Icons.bar_chart_rounded),
                  label: const Text('График'),
                ),
              if (!widget.agenda && widget.mode == _LoanTab.contracts)
                FilledButton.icon(
                  key: const ValueKey('loan-word-excel'),
                  onPressed: sending || widget.wordSource.readError
                      ? null
                      : importWord,
                  icon: const Icon(Icons.upload_file_outlined, size: 18),
                  label: const Text('Word → Excel'),
                ),
            ],
          ),
        ),
        if (!orders && stats != null)
          Padding(
            padding: const EdgeInsets.all(10),
            child: Wrap(
              spacing: 18,
              runSpacing: 4,
              children: [
                for (final entry in {
                  'scheduledBalance': 'Хуваарийн үлдэгдэл',
                  'dueWeek': '7 хоног',
                  'paid': 'Төлсөн',
                  'overdue': 'Хэтэрсэн',
                }.entries)
                  Text(
                    '${entry.value}  ${_apiMoney(stats[entry.key])}',
                    style: TextStyle(
                      color: entry.key == 'overdue' ? errorInk : green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                Text('Тулгах ${stats['unconfirmed'] ?? '—'}'),
              ],
            ),
          ),
        if (sending || loading) const LinearProgressIndicator(),
        if (widget.agenda && agendaWarning)
          const Text(
            'Энэ хуудсанд огноо эсвэл үлдэгдэл зөрсөн мөр байна. Бүрэн жагсаалтаас шалгана уу.',
            style: TextStyle(color: warningInk),
          ),
        if (payments && widget.wordSource.book.pending.isNotEmpty)
          const Text(
            'Дотоод өөрчлөлттэй гэрээг “Бүх гэрээ” хэсгээс синк хийнэ үү.',
            style: TextStyle(color: warningInk),
          ),
        if (selected.isNotEmpty)
          TextButton.icon(
            icon: const Icon(Icons.edit),
            onPressed: () => mark(selected.toList()),
            label: Text('Сонгосон ${selected.length} төлөлтийг шинэчлэх'),
          ),
        Expanded(
          child: error != null
              ? Center(
                  child: Text(error!, style: const TextStyle(color: errorInk)),
                )
              : visible.isEmpty
              ? Center(
                  child: Text(
                    loading
                        ? 'Уншиж байна…'
                        : widget.mode == _LoanTab.dueToday && query.isEmpty
                        ? 'Өнөөдөр төлөх захиалга алга'
                        : widget.agenda &&
                              query.isEmpty &&
                              total == 0 &&
                              !agendaWarning
                        ? 'Серверт өнөөдөр төлөх мөр алга'
                        : 'Илэрц алга',
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final row = visible[index];
                    final id = payments ? row['loanId'] : row['id'];
                    if (payments)
                      return _paymentTile(
                        row,
                        edit: canEdit(id?.toString())
                            ? () => mark([row])
                            : null,
                        markPaid: canEdit(id?.toString())
                            ? () => mark([row], paid: true)
                            : null,
                        selected: selected.contains(row),
                        toggle: !canEdit(id?.toString())
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  selected.add(row);
                                } else {
                                  selected.remove(row);
                                }
                              }),
                        open: id != null && widget.access?.detail == true
                            ? () => detail('$id')
                            : null,
                      );
                    final due = widget.mode == _LoanTab.dueToday;
                    final installment = due
                        ? serverInstallment(row, order: true)
                        : null;
                    final name = orders
                        ? '${row['company_name'] ?? '—'}   ·   ${row['invoice_number'] ?? '—'}'
                        : '${row['name']}';
                    return Card(
                      child: ListTile(
                        title: Text(
                          name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          due
                              ? '${_day(row['due_date'])}    ${installment == null ? _apiMoney(row['amount']) : _loanMoney(installment.open)}   ·   Үлдэгдэл ${_apiMoney(row['balance'])}'
                              : orders
                              ? 'Нийт ${_apiMoney(row['total_amount'])}   ·   Төлсөн ${_apiMoney(row['paid_amount'])}   ·   Үлдэгдэл ${_apiMoney(row['balance'])}'
                              : 'Эхний үлдсэн төлөлт ${_day(row['nextDue'])}   ·   Хуваарийн үлдэгдэл ${_apiMoney(row['balance'])}   ·   Тулгах ${row['unconfirmed'] ?? 0}   ·   Хэтэрсэн ${row['overdueCount'] ?? 0}',
                        ),
                        onTap:
                            due ||
                                id == null ||
                                (!orders && widget.access?.detail != true)
                            ? null
                            : () => detail('$id'),
                        trailing: due ? null : const Icon(Icons.chevron_right),
                      ),
                    );
                  },
                ),
        ),
        if (!orders && !widget.agenda && error == null && !loading)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: loading || page <= 1
                    ? null
                    : () {
                        page--;
                        load();
                      },
                icon: const Icon(Icons.chevron_left),
              ),
              Text('$page-р хуудас    ·    Нийт $total'),
              IconButton(
                onPressed: loading || page * 12 >= total
                    ? null
                    : () {
                        page++;
                        load();
                      },
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }
}

Widget _paymentTile(
  LoanRow row, {
  VoidCallback? edit,
  VoidCallback? open,
  VoidCallback? markPaid,
  bool selected = false,
  ValueChanged<bool?>? toggle,
  bool order = false,
  Installment? next,
  Widget? actions,
}) {
  final item = serverInstallment(row, order: order);
  final editable =
      edit != null && row['id'] != null && (order || row['version'] != null);
  final trailing =
      actions ??
      (editable
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (toggle != null &&
                    markPaid != null &&
                    item != null &&
                    item.open > 0)
                  TextButton.icon(
                    key: ValueKey('tracker-paid-${row['id']}'),
                    onPressed: markPaid,
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                    label: const Text('Төлсөн'),
                  ),
                IconButton(
                  tooltip: 'Төлөлт засах',
                  onPressed: edit,
                  icon: const Icon(Icons.edit_outlined),
                ),
              ],
            )
          : null);
  if (item == null) {
    final paid = row[order ? 'paid_amount' : 'paidAmount'];
    final date = row['paidDate'] ?? row['paid_date'];
    return ListTile(
      title: Text(
        [
          if (row['name'] != null) row['name'],
          _day(row[order ? 'due_date' : 'dueDate']),
          _apiMoney(row['amount']),
        ].join('    '),
      ),
      subtitle: Text(
        [
          'Төлөлтийн мэдээллийг шалгана уу.',
          if (paid != null) 'Төлсөн ${_apiMoney(paid)}',
          if (date != null && (loanMinorUnits('$paid') ?? 0) > 0)
            'Төлсөн огноо ${_day(date)}',
          _loanStatuses[row['status']] ?? row['status'] ?? '',
          if (row['note'] != null) row['note'],
        ].join('  '),
        style: const TextStyle(color: warningInk),
      ),
      onTap: open,
      trailing: trailing,
    );
  }
  final paid = item.open == 0;
  final partial = !paid && (item.received ?? 0) > 0;
  return _LoanInstallmentTile(
    item,
    loanToday(),
    next,
    name: row['name']?.toString(),
    leading: editable && toggle != null
        ? Tooltip(
            message: 'Бөөнөөр засахаар сонгох',
            child: Checkbox(value: selected, onChanged: toggle),
          )
        : editable && markPaid != null
        ? Tooltip(
            message: paid ? 'Төлөлт засах' : 'Бүтэн төлснөөр тэмдэглэх',
            child: Checkbox(
              tristate: true,
              value: partial ? null : paid,
              activeColor: _checkoutGreen,
              onChanged: (_) => paid ? edit() : markPaid(),
            ),
          )
        : Icon(
            paid ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 20,
            color: paid ? _checkoutGreen : muted,
          ),
    onTap: open,
    trailing: trailing,
  );
}

String _loanRequestId() {
  final random = math.Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Future<bool> _editServerPayment(
  BuildContext context,
  LoanApi api,
  List<LoanRow> rows, {
  bool order = false,
  bool edit = false,
  bool markPaid = false,
  ValueChanged<Installment>? onMarked,
}) async {
  final first = rows.first;
  final single = rows.length == 1;
  final current = single ? serverInstallment(first, order: order) : null;
  final existing = (current?.received ?? 0) > 0;
  var action = order || !single || markPaid
      ? 'PAID'
      : current?.received == 0
      ? 'UNPAID'
      : 'AMOUNT';
  final owed = order && !edit ? orderInstallmentDue(first) : null;
  var amount = owed != null
      ? '${owed ~/ 100}.${(owed % 100).toString().padLeft(2, '0')}'
      : '${!order && existing ? first['paidAmount'] : first['amount']}';
  // Kept for this dialog, so pressing Save again after a lost reply cannot
  // record the same money twice.
  var requestId = _loanRequestId();
  String? sent;
  var date = loanDate(loanToday());
  if (edit) {
    date = _day(first['due_date']);
  } else if (!markPaid && existing) {
    final previous = current?.paidDate;
    date = previous == null ? '' : loanDate(previous);
  }
  var note = single && (!order || edit)
      ? current?.note ?? first['note']?.toString() ?? ''
      : '';
  String? error;
  bool busy = false;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final needsDate = action == 'PAID' || action == 'AMOUNT';
        final valid = loanMinorUnits(amount);
        final max = owed ?? loanMinorUnits('${first['amount']}');
        final invalidAmount =
            (order || action == 'AMOUNT') &&
            (valid == null ||
                max == null ||
                (order
                    ? (valid <= 0 || (!edit && valid > max))
                    : (valid <= 0 || valid > max)));
        final invalid = invalidAmount || (needsDate && date.isEmpty);
        Future<void> submit() async {
          if (busy || invalid) return;
          update(() {
            busy = true;
            error = null;
          });
          // A changed entry is a different payment and needs its own ID.
          final entry = '$action|$amount|$date';
          if (sent != null && sent != entry) requestId = _loanRequestId();
          sent = entry;
          final request = requestId;
          try {
            if (order) {
              await api.saveOrderRow(
                first,
                editing: edit,
                date: date,
                amount: amount,
                note: note,
                requestId: edit ? null : request,
              );
            } else {
              final expected = await api.mark(
                rows,
                action,
                date,
                note,
                amount: amount,
                requestId: request,
              );
              if (expected != null) onMarked?.call(expected);
            }
            if (ctx.mounted) Navigator.pop(ctx, true);
          } catch (e) {
            if (ctx.mounted)
              update(() {
                busy = false;
                error = '$e';
              });
          }
        }

        return PopScope(
          canPop: !busy,
          child: AlertDialog(
            scrollable: true,
            title: Text(edit ? 'Хуваарь засах' : 'Төлөлт бүртгэх'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${rows.length} мөр   ·   ${_apiMoney(rows.fold<num>(0, (sum, r) => sum + (num.tryParse("${r['amount']}") ?? 0)))}',
                  ),
                  if (single)
                    Text(
                      '${first['name'] ?? ''}   ${_day(first[order ? 'due_date' : 'dueDate'])}',
                    ),
                  if (!order)
                    _PosSelect<String>(
                      icon: Icons.payments_outlined,
                      expand: true,
                      value: action,
                      options: {
                        'PAID': 'Бүтэн төлсөн',
                        'UNPAID': 'Төлөөгүй (0 ₮)',
                        if (single) 'AMOUNT': 'Төлсөн нийт дүн',
                        'UNCONFIRMED': 'Баталгаажаагүй',
                      },
                      onChanged: busy ? null : (v) => update(() => action = v),
                    ),
                  if (action == 'AMOUNT' || order)
                    TextFormField(
                      enabled: !busy,
                      initialValue: amount,
                      decoration: InputDecoration(
                        labelText: edit
                            ? 'Хуваарийн дүн'
                            : order
                            ? 'Одоо төлж буй дүн (₮)'
                            : 'Төлсөн нийт дүн (₮)',
                        errorText: invalidAmount
                            ? order && !edit
                                  ? 'Үлдэгдэл ${_loanMoney(max ?? 0)}-өөс ихгүй дүн оруулна уу.'
                                  : 'Дүнг шалгана уу.'
                            : null,
                      ),
                      onChanged: (v) => update(() => amount = v.trim()),
                    ),
                  if (needsDate)
                    TextButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text(
                        '${edit ? "Төлөх" : "Төлсөн"} огноо  ${date.isEmpty ? 'Сонгох' : date}',
                      ),
                      onPressed: busy
                          ? null
                          : () async {
                              final picked = await _chooseLoanDate(
                                ctx,
                                date,
                                past: !edit,
                              );
                              if (picked != null && ctx.mounted)
                                update(() => date = picked);
                            },
                    ),
                  TextFormField(
                    enabled: !busy,
                    initialValue: note,
                    maxLength: 2000,
                    onChanged: (v) => note = v,
                    decoration: const InputDecoration(labelText: 'Тэмдэглэл'),
                  ),
                  if (!order &&
                      rows.any(
                        (r) => (num.tryParse('${r['paidAmount']}') ?? 0) > 0,
                      ))
                    const Text(
                      'Өмнөх төлсөн дүнг өөрчилнө. Түүхэнд хадгалагдана.',
                      style: TextStyle(color: warningInk),
                    ),
                  if (error != null)
                    Text(error!, style: const TextStyle(color: errorInk)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('Болих'),
              ),
              FilledButton(
                onPressed: invalid || busy ? null : submit,
                child: Text(busy ? 'Хадгалж байна…' : 'Серверт хадгалах'),
              ),
            ],
          ),
        );
      },
    ),
  );
  return result == true;
}

Future<LoanRow?> _openLoanDetail(
  BuildContext context,
  LoanApi api,
  String id, {
  required bool order,
  bool byOrder = false,
  bool canMark = false,
}) async {
  Future<LoanRow> fetch() =>
      order ? api.order(id, byOrder: byOrder) : api.detail(id);
  var future = fetch();
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        Future<void> change(
          LoanRow row, {
          bool edit = false,
          bool markPaid = false,
        }) async {
          if (await _editServerPayment(
                ctx,
                api,
                [row],
                order: order,
                edit: edit,
                markPaid: markPaid,
              ) &&
              ctx.mounted)
            update(() => future = fetch());
        }

        return AlertDialog(
          title: const Text('Зээлийн хуваарь'),
          content: SizedBox(
            width: 690,
            height: 520,
            child: FutureBuilder<LoanRow>(
              future: future,
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return Center(
                    child: Text(
                      '${snapshot.error}',
                      style: const TextStyle(color: errorInk),
                    ),
                  );
                if (snapshot.connectionState != ConnectionState.done)
                  return const Center(child: CircularProgressIndicator());
                final data = snapshot.data!;
                final loan = order ? data : data['loan'];
                if (loan is! Map || data['schedules'] is! List)
                  return const Text('Хуваарь олдсонгүй.');
                final schedules = _asMapList(data['schedules']);
                final items = schedules
                    .map((r) => serverInstallment(r, order: order))
                    .whereType<Installment>()
                    .toList();
                // A partial response would understate the outstanding balance.
                final complete =
                    schedules.isNotEmpty &&
                    items.length == (data['schedules'] as List).length;
                final book = complete ? Loan(id, items) : null;
                final today = loanToday();
                final next = book?.next(today);
                return ListView(
                  children: [
                    Text(
                      order
                          ? '${loan['company_name'] ?? ''}  ${loan['invoice_number'] ?? ''}'
                          : '${loan['name']}   ${loan['contractNumber'] ?? ''}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (order) Text('Үлдэгдэл ${_apiMoney(loan['balance'])}'),
                    if (loan['sourceFile'] != null)
                      Text('Эх файл • ${loan['sourceFile']}'),
                    if (loan['note'] != null)
                      Text(
                        '${loan['note']}',
                        style: const TextStyle(color: warningInk),
                      ),
                    if (book != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: _LoanCheckpoints(book, today),
                      ),
                    const Divider(),
                    for (final r in schedules)
                      if (!order)
                        _paymentTile(
                          r,
                          next: next,
                          edit: canMark ? () => change(r) : null,
                          markPaid: canMark
                              ? () => change(r, markPaid: true)
                              : null,
                        )
                      else
                        _paymentTile(
                          r,
                          order: true,
                          next: next,
                          actions: r['is_paid'] == true
                              ? null
                              : orderInstallmentDue(r) == null
                              ? const Tooltip(
                                  message: 'Бүртгэлтэй төлөлтийг серверээс шалгана уу.',
                                  child: Icon(
                                    Icons.info_outline,
                                    color: warningInk,
                                  ),
                                )
                              : Wrap(
                                  children: [
                                    if (canChangeOrderInstallment(r))
                                      IconButton(
                                        tooltip: 'Хуваарь засах',
                                        onPressed: () => change(r, edit: true),
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                    TextButton(
                                      onPressed: () => change(r),
                                      child: const Text('Төлөлт бүртгэх'),
                                    ),
                                  ],
                                ),
                        ),
                    if (!order && _asMapList(data['history']).isNotEmpty)
                      ExpansionTile(
                        title: const Text('Өөрчлөлтийн түүх'),
                        children: [
                          for (final h in _asMapList(data['history']))
                            ListTile(
                              title: Text(
                                '${_apiMoney(h['before'])} → ${_apiMoney(h['after'])}',
                              ),
                              subtitle: Text(
                                '${h['createdAt'] ?? ''}   ${h['note'] ?? ''} • ${h['actorId'] ?? ''}',
                              ),
                            ),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Хаах'),
            ),
          ],
        );
      },
    ),
  );
  // Reuse the latest fetch, including a refresh after an installment change.
  try {
    return await future;
  } catch (_) {
    // The dialog already displayed the server error.
    return null;
  }
}
