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

class _LoanWorkspace extends StatefulWidget {
  const _LoanWorkspace({
    super.key,
    required this.api,
    required this.access,
    required this.local,
    required this.showLocal,
  });
  final OyudentApi api;
  final LoanAccess? access;
  final Widget local;
  final bool showLocal;
  @override
  State<_LoanWorkspace> createState() => _LoanWorkspaceState();
}

class _LoanWorkspaceState extends State<_LoanWorkspace> {
  late int tab = widget.showLocal || widget.access == null
      ? 4
      : widget.access!.loans
      ? 0
      : 2;
  @override
  Widget build(BuildContext context) {
    final rights = widget.access;
    if (widget.api.token.isEmpty) return widget.local;
    final tabs = {
      if (rights?.loans == true) 0: 'Excel гэрээ',
      if (rights?.loans == true && rights?.payments == true) 1: 'Төлөлт',
      2: 'Захиалгын зээл',
      3: 'Өнөөдөр төлөх',
      4: 'Энэ компьютер',
    };
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: panelColor,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final e in tabs.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: tab == e.key,
                  onSelected: (_) => setState(() => tab = e.key),
                ),
            ],
          ),
        ),
        Expanded(
          child: tab == 4
              ? widget.local
              : _ServerLoans(
                  key: ValueKey(tab),
                  mode: tab,
                  api: LoanApi(widget.api),
                  access: rights,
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
    required this.api,
    required this.access,
  });
  final int mode;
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
  final selected = <LoanRow>{};
  bool get payments => widget.mode == 1;
  bool get orders => widget.mode >= 2;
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

  Future<void> load({bool reset = false}) async {
    final revision = ++epoch;
    debounce?.cancel();
    setState(() {
      loading = true;
      error = null;
      selected.clear();
      rows = [];
      if (reset) page = 1;
    });
    try {
      if (from.isNotEmpty && to.isNotEmpty && from.compareTo(to) > 0)
        throw const FormatException('Огнооны дарааллыг шалгана уу.');
      if (!orders && widget.access?.summary == true) {
        summary = null;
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
          ? await widget.api.orderList(today: widget.mode == 3)
          : loanRows(result['items']);
      if (!mounted || revision != epoch) return;
      rows = list;
      total = orders ? rows.length : _asInt(result?['total']);
    } catch (e) {
      if (mounted && revision == epoch) error = '$e';
    } finally {
      if (mounted && revision == epoch) setState(() => loading = false);
    }
  }

  Future<void> exportAll() async {
    setState(() => sending = true);
    try {
      final book = await widget.api.exportBook();
      if (mounted) await _saveLoanExcel(context, book, server: true);
    } catch (e) {
      if (mounted) _notice(context, '$e', failed: true);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> upload() async {
    setState(() => sending = true);
    try {
      final pick = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        withData: true,
        dialogTitle: 'Админ серверт шалгах Excel файл',
      );
      if (pick == null || !mounted) return;
      final file = pick.files.single;
      final preview = await widget.api.preview(file);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Серверийн урьдчилсан шалгалт'),
          scrollable: true,
          content: SizedBox(
            width: 560,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  'Шинэ ${preview.fresh}   ·   Давхардсан ${preview.loans.length - preview.fresh}   ·   Мөр ${preview.data['rowCount'] ?? '—'}',
                ),
                Text(
                  'Хасагдсан ${preview.data['excludedCount'] ?? 0}   ·   Давхардсан гэрээг сервер алгасна.',
                ),
                const Text(
                  'Төлсөн дүн хоосон бол баталгаажаагүй, 0 бол төлөөгүй гэж хадгална.',
                ),
                for (final e in preview.errors)
                  Text(e, style: const TextStyle(color: errorInk)),
                for (final w in preview.warnings)
                  Text(w, style: const TextStyle(color: warningInk)),
                const Divider(),
                for (final loan in preview.loans)
                  ListTile(
                    dense: true,
                    title: Text('${loan['name']}'),
                    subtitle: Text(
                      "${(loan['schedules'] as List?)?.length ?? 0} төлөлт   ·   ${_apiMoney(_asMapList(loan['schedules']).fold<num>(0, (s, r) => s + _orderNumber(r['amount'])))}",
                    ),
                    trailing: Text(
                      loan['exists'] == false ? 'Шинэ' : 'Алгасна',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Болих'),
            ),
            FilledButton(
              onPressed: preview.ready ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Серверт хадгалах'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      final result = await widget.api.commit(preview);
      if (!mounted) return;
      _notice(
        context,
        'Импортолсон ${result['created']} • Алгассан ${result['skipped']}',
      );
      await load(reset: true);
    } catch (e) {
      if (mounted) _notice(context, '$e', failed: true);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> detail(String id) async {
    await _openLoanDetail(
      context,
      widget.api,
      id,
      order: orders,
      canMark: widget.access?.mark == true,
    );
    if (mounted) await load();
  }

  Future<void> mark(List<LoanRow> items) async {
    if (await _editServerPayment(context, widget.api, items) && mounted)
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
              if (!orders) ...[
                DropdownButton<String>(
                  value: status,
                  items: [
                    for (final e in _loanStatuses.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) {
                    status = v!;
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
              if (!orders && widget.access?.payments == true)
                TextButton.icon(
                  onPressed: sending ? null : exportAll,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Бүх төлөлт татах'),
                ),
              if (!orders && widget.access?.upload == true)
                FilledButton.icon(
                  onPressed: sending ? null : upload,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Excel серверт шалгах'),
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
              ? Center(child: Text(loading ? 'Уншиж байна…' : 'Илэрц алга'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final row = visible[index];
                    final id = payments ? row['loanId'] : row['id'];
                    if (payments)
                      return _paymentTile(
                        row,
                        edit: widget.access?.mark == true
                            ? () => mark([row])
                            : null,
                        selected: selected.contains(row),
                        toggle: (v) => setState(() {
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
                    final due = widget.mode == 3;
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
                              ? '${_day(row['due_date'])}    ${_apiMoney(row['amount'])}   ·   Үлдэгдэл ${_apiMoney(row['balance'])}'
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
        if (!orders)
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
  bool selected = false,
  ValueChanged<bool?>? toggle,
}) {
  final editable = edit != null && row['id'] != null && row['version'] != null;
  return ListTile(
    leading: !editable || toggle == null
        ? null
        : Checkbox(value: selected, onChanged: toggle),
    title: Text(
      [
        if (row['name'] != null) row['name'],
        _day(row['dueDate']),
        _apiMoney(row['amount']),
      ].join('    '),
    ),
    subtitle: Text(
      [
        _loanStatuses[row['status']] ?? row['status'] ?? '—',
        if (row['paidAmount'] != null)
          'Төлсөн ${_apiMoney(row['paidAmount'])}'
        else
          'Баталгаажаагүй',
        if (row['note'] != null) row['note'],
      ].join('  ·  '),
    ),
    onTap: open,
    trailing: editable
        ? IconButton(
            tooltip: 'Төлөлт засах',
            onPressed: edit,
            icon: const Icon(Icons.edit_outlined),
          )
        : null,
  );
}

Future<bool> _editServerPayment(
  BuildContext context,
  LoanApi api,
  List<LoanRow> rows, {
  bool order = false,
  bool edit = false,
}) async {
  final first = rows.first;
  final single = rows.length == 1;
  var action = order || !single ? 'PAID' : 'AMOUNT';
  var amount = '${first['paidAmount'] ?? first['amount']}';
  var date = edit ? _day(first['due_date']) : loanDate(loanToday());
  var note = edit ? first['note']?.toString() ?? '' : '';
  String? error;
  bool busy = false;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final needsDate = action == 'PAID' || action == 'AMOUNT';
        final valid = loanMinorUnits(amount);
        final max = loanMinorUnits('${first['amount']}');
        final invalid =
            (order || action == 'AMOUNT') &&
            (valid == null ||
                max == null ||
                (order ? (valid <= 0 || (!edit && valid < max)) : valid > max));
        Future<void> submit() async {
          if (busy || invalid) return;
          update(() {
            busy = true;
            error = null;
          });
          try {
            if (order) {
              await api.saveOrderRow(
                first,
                editing: edit,
                date: date,
                amount: amount,
                note: note,
              );
            } else {
              await api.mark(rows, action, date, note, amount: amount);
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
                    DropdownButton<String>(
                      isExpanded: true,
                      value: action,
                      items: [
                        for (final e in {
                          'PAID': 'Бүтэн төлсөн',
                          'UNPAID': 'Төлөөгүй (0 ₮)',
                          if (single) 'AMOUNT': 'Төлсөн нийт дүн',
                          'UNCONFIRMED': 'Баталгаажаагүй',
                        }.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: busy ? null : (v) => update(() => action = v!),
                    ),
                  if (action == 'AMOUNT' || order)
                    TextFormField(
                      enabled: !busy,
                      initialValue: amount,
                      decoration: InputDecoration(
                        labelText: edit
                            ? 'Хуваарийн дүн'
                            : 'Төлсөн нийт дүн (₮)',
                        errorText: invalid ? 'Дүнг шалгана уу.' : null,
                      ),
                      onChanged: (v) => update(() => amount = v.trim()),
                    ),
                  if (needsDate)
                    TextButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text('${edit ? "Төлөх" : "Төлсөн"} огноо  $date'),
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
        Future<void> change(LoanRow row, {bool edit = false}) async {
          if (await _editServerPayment(
                ctx,
                api,
                [row],
                order: order,
                edit: edit,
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
                    const Divider(),
                    for (final r in _asMapList(data['schedules']))
                      if (!order)
                        _paymentTile(r, edit: canMark ? () => change(r) : null)
                      else
                        ListTile(
                          title: Text(
                            '${_day(r['due_date'])}     ${_apiMoney(r['amount'])}',
                          ),
                          subtitle: Text(
                            r['is_paid'] == true
                                ? 'Төлсөн ${_apiMoney(r['paid_amount'])}   ${_day(r['paid_date'])}'
                                : 'Төлөөгүй',
                          ),
                          trailing: r['is_paid'] == true
                              ? null
                              : Wrap(
                                  children: [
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
