part of '../main.dart';

Future<void> _showLoanChart(
  BuildContext context,
  List<Loan> loans, {
  required String title,
  required String note,
}) => showDialog<void>(
  context: context,
  builder: (ctx) => Dialog(
    child: SizedBox(
      width: 920,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 19,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Хаах'),
                ),
              ],
            ),
            Text(note, style: const TextStyle(fontSize: 13, color: muted)),
            const SizedBox(height: 12),
            _LoanDashboard(LoanOverview(loans, loanToday())),
          ],
        ),
      ),
    ),
  ),
);

const _loanTones = [
  _checkoutGreen,
  Color(0xFFC23D56),
  Color(0xFF417CDD),
  Color(0xFFD28A17),
];
const _loanLabels = ['Төлсөн', 'Төлөөгүй', 'Хүлээгдэж буй', 'Тулгах'];
const _loanHints = [
  'Бүртгэсэн төлөлтийн дүн. Хэсэгчилсэн төлөлт орно.',
  'Төлөлт 0 гэж тэмдэглэсэн дүн болон хэсэгчилсэн төлөлтийн үлдэгдэл.',
  'Өнөөдөр болон цаашид төлөх, төлөлт оруулаагүй дүн.',
  'Өнгөрсөн хугацааны төлөлт тодорхойгүй дүн.',
];

class _LoanDashboard extends StatefulWidget {
  const _LoanDashboard(this.data, {this.onSelect, this.filter = 'Бүгд'});
  final LoanOverview data;
  final String filter;
  final ValueChanged<String>? onSelect;
  @override
  State<_LoanDashboard> createState() => _LoanDashboardState();
}

class _LoanDashboardState extends State<_LoanDashboard> {
  int? year;
  Widget ledger() {
    final data = widget.data;
    final amounts = data.total.amounts;
    final ratio = data.total.total == 0
        ? 0.0
        : 100 * data.total.paid / data.total.total;
    final pct = ratio == 100 || ratio == 0
        ? ratio.toStringAsFixed(0)
        : ratio < 0.1
        ? '<0.1'
        : ratio > 99.9
        ? '>99.9'
        : ratio.toStringAsFixed(1);
    return Row(
      children: [
        SizedBox.square(
          dimension: 114,
          child: CustomPaint(
            painter: _PaymentRing(amounts),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    data.total.total == 0 ? '—' : '$pct%',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: ink,
                      fontFeatures: _figures,
                    ),
                  ),
                  const Text(
                    'Төлөлт',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            children: [
              for (final e in amounts.indexed)
                Tooltip(
                  message: _loanHints[e.$1],
                  child: Material(
                    borderRadius: BorderRadius.circular(7),
                    color: widget.filter == _loanLabels[e.$1]
                        ? _loanTones[e.$1].withValues(alpha: .10)
                        : Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(7),
                      onTap: widget.onSelect == null
                          ? null
                          : () => widget.onSelect!(
                              widget.filter == _loanLabels[e.$1]
                                  ? 'Бүгд'
                                  : _loanLabels[e.$1],
                            ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: _loanTones[e.$1],
                                shape: BoxShape.circle,
                              ),
                              child: const SizedBox.square(dimension: 9),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                _loanLabels[e.$1],
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  _loanMoney(e.$2),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: _figures,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _tooltip(int year, int index, LoanBreakdown data) => [
    '$year • ${index + 1}-р сар    ${_loanMoney(data.total)}',
    for (final e in data.amounts.indexed)
      '${_loanLabels[e.$1]}    ${_loanMoney(e.$2)}',
  ].join('\n');

  Widget calendar() {
    final data = widget.data;
    final years = data.months.keys.map((d) => d.year).toSet().toList()..sort();
    if (years.isEmpty) years.add(data.today.year);
    final y = years.contains(year)
        ? year!
        : years.contains(data.today.year)
        ? data.today.year
        : years.firstWhere(
            (v) => v > data.today.year,
            orElse: () => years.last,
          );
    final months = List.generate(
      12,
      (i) => data.months[DateTime.utc(y, i + 1)] ?? LoanBreakdown(),
    );
    final peak = months.map((m) => m.total).fold<int>(1, math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Төлөх сараар',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ),
            if (years.length > 1)
              _PosSelect<int>(
                value: y,
                icon: Icons.calendar_month_rounded,
                compact: true,
                options: {for (final v in years) v: '$v он'},
                onChanged: (v) => setState(() => year = v),
              )
            else
              Text('$y он', style: const TextStyle(color: muted, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 110,
          child: Stack(
            children: [
              Positioned.fill(
                bottom: 20,
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Divider(height: 1, color: lineColor),
                    Divider(height: 1, color: lineColor),
                    Divider(height: 1, color: lineColor),
                  ],
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final m in months.indexed)
                    Expanded(
                      child: Tooltip(
                        message: _tooltip(y, m.$1, m.$2),
                        waitDuration: const Duration(milliseconds: 100),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Flexible(
                              child: FractionallySizedBox(
                                widthFactor: .56,
                                child: ClipRRect(
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(4),
                                  ),
                                  child: SizedBox(
                                    height: m.$2.total == 0
                                        ? 0
                                        : math.max(3.0, 90 * m.$2.total / peak),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (final e
                                            in m.$2.amounts.indexed
                                                .toList()
                                                .reversed)
                                          if (e.$2 > 0)
                                            Expanded(
                                              flex: math.max(
                                                1,
                                                (e.$2 * 10000 / m.$2.total)
                                                    .round(),
                                              ),
                                              child: ColoredBox(
                                                color: _loanTones[e.$1],
                                              ),
                                            ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              height: 20,
                              child: Center(
                                child: Text(
                                  '${m.$1 + 1}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color:
                                        data.today.year == y &&
                                            data.today.month == m.$1 + 1
                                        ? green
                                        : muted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    Widget label(String title, String value, Color color) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 12,
            color: muted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: _figures,
            ),
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: lineColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (_, size) {
              final numCols = size.maxWidth >= 1040
                  ? 6
                  : size.maxWidth >= 520
                  ? 3
                  : size.maxWidth >= 310
                  ? 2
                  : 1;
              final cell = (size.maxWidth - (numCols - 1) * 12) / numCols;
              final entries = <Widget>[
                label('Нийт гэрээ', '${data.contracts}', ink),
                label('Зээлийн нийт дүн', _loanMoney(data.total.total), ink),
                Tooltip(
                  message: 'Нийт дүнгээс бүртгэсэн төлөлтийг хассан дүн. Тулгах төлөлт багтсан.',
                  child: label(
                    'Хуваарийн үлдэгдэл',
                    _loanMoney(data.total.total - data.total.paid),
                    violet,
                  ),
                ),
                label('Бүрэн төлсөн', '${data.settled} гэрээ', _checkoutGreen),
                label('Хэтэрсэн дүн', _loanMoney(data.total.overdue), errorInk),
                label('Ойрын 7 хоногт', _loanMoney(data.week), green),
              ];
              return Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  for (final entry in entries)
                    SizedBox(width: cell, child: entry),
                ],
              );
            },
          ),
          const Divider(height: 30),
          LayoutBuilder(
            builder: (_, s) => s.maxWidth >= 694
                ? Row(
                    children: [
                      Expanded(flex: 11, child: ledger()),
                      const SizedBox(
                        width: 34,
                        height: 140,
                        child: VerticalDivider(),
                      ),
                      Expanded(flex: 10, child: calendar()),
                    ],
                  )
                : Column(
                    children: [
                      ledger(),
                      const SizedBox(height: 14),
                      calendar(),
                    ],
                  ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Зээлийн дүнд урьдчилгаа орохгүй. Тулгах дүнг төлөөгүйд тооцоогүй.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _PaymentRing extends CustomPainter {
  const _PaymentRing(this.parts);
  final List<int> parts;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..color = lineColor;
    final rect = (Offset.zero & size).deflate(6);
    canvas.drawOval(rect, paint);
    final sum = parts.fold<int>(0, (s, v) => s + v);
    if (sum == 0) return;
    var start = -math.pi / 2;
    for (final e in parts.indexed) {
      if (e.$2 == 0) continue;
      final angle = math.pi * 2 * e.$2 / sum;
      canvas.drawArc(
        rect,
        start,
        angle,
        false,
        paint..color = _loanTones[e.$1],
      );
      start += angle;
    }
  }

  @override
  bool shouldRepaint(_PaymentRing oldDelegate) => parts != oldDelegate.parts;
}
