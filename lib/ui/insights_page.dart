part of '../main.dart';

class _InsightsPage extends StatefulWidget {
  const _InsightsPage({
    super.key,
    required this.load,
    required this.offline,
    required this.onStock,
  });
  final Future<_ShopReport> Function(bool) load;
  final bool offline;
  final VoidCallback onStock;
  @override
  State<_InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends State<_InsightsPage> {
  late Future<_ShopReport> source = widget.load(false);
  final question = TextEditingController();
  String output = '';
  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  void reload() => setState(() {
    source = widget.load(!widget.offline);
    output = '';
  });

  Widget metric(
    IconData icon,
    String name,
    String value,
    String note,
    Color tone, {
    VoidCallback? action,
  }) => Material(
    color: panelColor,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: lineColor),
      borderRadius: BorderRadius.circular(14),
    ),
    child: InkWell(
      onTap: action,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: tone),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    name,
                    style: const TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (action != null)
                  const Icon(Icons.chevron_right, size: 18, color: muted),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 30,
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 24,
                    color: tone,
                    fontFeatures: _figures,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(note, style: const TextStyle(fontSize: 12, color: muted)),
          ],
        ),
      ),
    ),
  );
  Widget box(String title, List<Widget> children) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      border: Border.all(color: lineColor),
      borderRadius: BorderRadius.circular(14),
      color: panelColor,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: ink,
            fontSize: 16,
          ),
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );
  Widget note(String text, {Color color = muted}) =>
      Text(text, style: TextStyle(fontSize: 12, color: color));
  Widget entry(String name, String value, {String? detail}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  color: ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (detail != null) note(detail),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 2,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: green,
              fontFeatures: _figures,
            ),
          ),
        ),
      ],
    ),
  );
  Widget report(_ShopReport data) {
    final s = data.summary, selected = s.selected;
    final top = s.top();
    final peak = s.branches.values.fold(1, (int v, b) => math.max(v, b.daily));
    void ask(String q) {
      if (q.trim().isEmpty) return;
      question.text = q;
      setState(() => output = data.answer(q));
    }

    final metrics = [
      metric(
        Icons.receipt_long_outlined,
        'Өнөөдрийн борлуулалт',
        selected.available ? _mnt(selected.daily) : '—',
        'Хүргэгдсэн ${selected.delivered} · Синк хүлээсэн ${selected.queued < 0 ? "—" : selected.queued}',
        green,
      ),
      metric(
        Icons.payments_outlined,
        'Өнөөдрийн төлбөр',
        _mnt(selected.collected),
        'Кассын бүртгэл · Бүх хэлбэр',
        _checkoutGreen,
      ),
      metric(
        Icons.account_balance_wallet_outlined,
        'Баталгаатай авлага',
        selected.available ? _mnt(selected.outstanding) : '—',
        'Бүх хүргэлт · Тулгах ${selected.unknown}',
        violet,
      ),
      metric(
        Icons.event_busy_outlined,
        'Хугацаа хэтэрсэн гэрээ',
        data.loans == null ? '—' : '${data.overdue}  ·  ${_mnt(data.arrears)}',
        'Бүх салбар · Тулгах ${data.checks}',
        errorInk,
      ),
      metric(
        Icons.inventory_2_outlined,
        'Бага үлдэгдэл',
        '${data.low.length}',
        '${_PosShellState.lowStockThreshold} ба түүнээс цөөн',
        warningInk,
        action: widget.onStock,
      ),
      metric(
        Icons.local_shipping_outlined,
        'Хүргэлт дуусаагүй',
        selected.available ? '${selected.pending}' : '—',
        'Шилжүүлэг ороогүй',
        green,
      ),
    ];
    final results = box('Салбарын үзүүлэлт · Өнөөдөр', [
      for (final b in s.branches.values) ...[
        entry(
          b.name,
          b.available ? _mnt(b.daily) : '—',
          detail:
              'Төлбөр ${_mnt(b.collected)} · Авлага ${b.available ? _mnt(b.outstanding) : "—"} · Синк хүлээсэн ${b.queued < 0 ? "—" : b.queued}',
        ),
        LinearProgressIndicator(
          value: (b.daily / peak).clamp(0.0, 1.0).toDouble(),
          color: b.id == s.current ? green : _checkoutGreen,
          backgroundColor: canvas,
          minHeight: 5,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 8),
      ],
    ]);
    final replenish = box('7 хоногийн тооцоо · Нөхөх бараа', [
      note(
        'Сүүлийн 30 хоногт хүргэгдсэн тоог 7 хоногт шилжүүлж, үлдэгдлийг хасав. Захиалга үүсгэхгүй.',
      ),
      if (data.coverage.isNotEmpty)
        note('Урьдчилсан тооцоо. ${data.coverage}', color: warningInk),
      for (final d in data.demand.take(7))
        entry(
          d.name,
          'Нөхөх ${d.suggested}',
          detail: 'Тооцоо ${d.forecast} · Үлдэгдэл ${_stockText(d.stock)}',
        ),
      if (data.demand.isEmpty)
        note('Тулгах боломжтой борлуулалт, үлдэгдэл алга.'),
    ]);
    final leaders = box('Өнөөдөр хамгийн их зарагдсан', [
      for (final e in top.take(5)) entry(e.key, _stockText(e.value)),
      if (top.isEmpty) note('Тооцох барааны мөр алга.'),
      if (data.coverage.isNotEmpty) note(data.coverage, color: warningInk),
    ]);
    final customers = box('Харилцагчийн худалдан авалт · 30 хоног', [
      for (final c in s.buyers.take(6))
        entry(
          c.name,
          _mnt(c.total),
          detail:
              '${c.invoices} баримт · ${c.last} ${c.favorite.isEmpty ? "" : "· ${c.favorite}"}',
        ),
      if (s.customers.isEmpty) note('Харилцагчтай холбосон борлуулалт алга.'),
      note('Нэрээр нь хайж дэлгэрэнгүй харна уу.'),
    ]);
    return LayoutBuilder(
      builder: (_, c) {
        final width = c.maxWidth - 36;
        final cols = width >= 810
            ? 3
            : width >= 504
            ? 2
            : 1;
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final m in metrics)
                  SizedBox(width: (width - (cols - 1) * 10) / cols, child: m),
              ],
            ),
            const SizedBox(height: 12),
            for (final msg in data.notices)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: note(msg, color: warningInk),
              ),
            box('Дотоод хайлт', [
              TextField(
                key: const ValueKey('insight-query'),
                controller: question,
                onSubmitted: ask,
                decoration: InputDecoration(
                  hintText: 'Жишээ нь GI implant аль агуулахын ямар тавиур дээр байна?',
                  prefixIcon: const Icon(Icons.manage_search_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Хайх',
                    onPressed: () => ask(question.text),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final text in [
                    'Өнөөдөр ямар бараа хамгийн их зарагдсан бэ?',
                    'Нөхөх бараа',
                    'Хугацаа хэтэрсэн гэрээ',
                    'Харилцагчийн худалдан авалт',
                  ])
                    ActionChip(
                      label: Text(text, style: const TextStyle(fontSize: 12)),
                      onPressed: () => ask(text),
                    ),
                ],
              ),
              if (output.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: inputSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    output,
                    key: const ValueKey('insight-answer'),
                    style: const TextStyle(
                      fontSize: 14,
                      color: ink,
                      height: 1.6,
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 12),
            if (width >= 790)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      children: [results, const SizedBox(height: 12), leaders],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        replenish,
                        const SizedBox(height: 12),
                        customers,
                      ],
                    ),
                  ),
                ],
              )
            else ...[
              results,
              const SizedBox(height: 12),
              leaders,
              const SizedBox(height: 12),
              replenish,
              const SizedBox(height: 12),
              customers,
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_ShopReport>(
    future: source,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      final info = snapshot.data;
      return Column(
        children: [
          _TopBar(
            title: 'Борлуулалтын тойм',
            subtitle: info == null
                ? 'Өнөөдөр · Улаанбаатар'
                : '${info.summary.selected.name} · ${info.summary.day} · Зарлага ${_syncTime(info.summary.selected.updated, full: true)}',
            trailing: IconButton.filledTonal(
              key: const ValueKey('overview-refresh'),
              tooltip: 'Шинэчлэх',
              onPressed: loading ? null : reload,
              icon: const Icon(Icons.refresh),
            ),
          ),
          Expanded(
            child: loading
                ? const _BusyBar('Тайлан бэлтгэж байна…')
                : snapshot.hasError || info == null
                ? Center(
                    child: TextButton.icon(
                      icon: const Icon(Icons.refresh),
                      onPressed: reload,
                      label: const Text('Мэдээлэл татагдсангүй. Дахин оролдох'),
                    ),
                  )
                : report(info),
          ),
        ],
      );
    },
  );
}
