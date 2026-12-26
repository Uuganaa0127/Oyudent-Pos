part of '../main.dart';

Future<void> _showBankDemo(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _BankDemo());

class _BankDemo extends StatefulWidget {
  const _BankDemo();

  @override
  State<_BankDemo> createState() => _BankDemoState();
}

// Confine the exercise to its own snapshot. No cashier, register or API access.
class _BankDemoState extends State<_BankDemo> {
  final _day = businessDay();
  late final _csv = utf8.encode(
    'Огноо,Орлого,Илгээгч,Гүйлгээний утга,Гүйлгээний дугаар\n'
    '$_day 10:15,250000,Жишээ Дент,2026-001/001/01,DEMO-01\n'
    '$_day 11:40,100000,Жишээ Мед,РД 0000002,DEMO-02',
  );
  late final _deposits = readStatement((_csv, 'csv')).deposits;
  late List<RecordRow> _orders;
  final _posted = <String, Suggestion>{};
  var _book = RegisterSnapshot([]);
  int _index = 0;
  bool _chosen = false, _duplicate = false;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  void _reset() {
    _orders = [
      for (final (id, name, amount) in [
        ('01', 'Жишээ Дент', 250000),
        ('02', 'Жишээ Мед', 300000),
      ])
        {
          'id': id,
          'branch_id': 'demo',
          'invoice_number': '2026-001/001/$id',
          'invoice_date': _day,
          'company_id': id,
          'company_name': name,
          'company_register_number': '00000$id',
          'status_code': 'ORDER_STATUS_PENDING',
          'total_gross': amount,
        },
    ];
    _posted.clear();
    _book = RegisterSnapshot([]);
    _select(0);
  }

  void _select(int i) {
    _index = i;
    _chosen = _duplicate = false;
  }

  Future<void> _pay(Deposit tx, Suggestion match) async {
    final row = match.row;
    if (!_chosen || tx.recorded(_book)) return;
    setState(() {
      _posted[tx.key] = match;
      _book = RegisterSnapshot([
        ..._book.entries,
        {
          'id': tx.reference,
          'kind': 'payment',
          'order': orderKey(row),
          'stamp': invoiceStamp(row),
          'method': 'bank',
          'amount': tx.amount,
          'bankKey': tx.dayKey,
          'bankEventKey': tx.key,
        },
      ]);
    });
    if (!_paidByStatement(_book, row)) return;
    final deliver = await _confirmBankDelivery(context, row, demo: true);
    if (mounted && deliver) {
      setState(() => row['status_code'] = 'ORDER_STATUS_DELIVERED');
    }
  }

  Widget _deposit(int i, Deposit tx) {
    final paid = tx.recorded(_book);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: i == _index ? activeSurface : panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: i == _index ? green : lineColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _select(i)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      paid ? Icons.check_circle : Icons.south_west,
                      color: paid ? _checkoutGreen : green,
                      size: 19,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _mnt(tx.amount),
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ),
                    if (i == _index)
                      const Icon(Icons.chevron_right, color: green),
                  ],
                ),
                const SizedBox(height: 6),
                Text('${tx.time} · ${tx.payer}'),
                Text(tx.memo, style: const TextStyle(color: muted)),
                if (paid)
                  const Text(
                    'Бүртгэсэн',
                    style: TextStyle(color: _checkoutGreen),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _review(Deposit tx) {
    final paid = tx.recorded(_book);
    final match = _posted[tx.key] ?? BankMatcher(_orders, _book).rank(tx).first;
    final row = match.row;
    final remaining = _book.bankDue(row)! - (paid ? 0 : tx.amount);
    final full = remaining == 0;
    final status = _ZarlagaInvoicePageState.labels[row['status_code']];
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Text(
          paid ? 'Туршилтын үр дүн' : '2. Баримтаа сонгоод дүнг шалгана уу',
          style: const TextStyle(fontWeight: FontWeight.bold, color: ink),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          title: Text(
            _invoiceLabel(row),
            style: const TextStyle(fontWeight: FontWeight.bold, color: ink),
          ),
          subtitle: Text('${match.reason}\nЗарлага · $status'),
          value: paid || _chosen,
          onChanged: paid ? null : (v) => setState(() => _chosen = v!),
          controlAffinity: ListTileControlAffinity.leading,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: _chosen ? green : lineColor),
          ),
        ),
        const SizedBox(height: 14),
        for (final (label, value) in [
          ('Баримтын дүн', invoiceTotal(row)),
          ('Шилжүүлэг', tx.amount),
          (paid ? 'Үлдэгдэл' : 'Төлсний дараах үлдэгдэл', remaining),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(label, style: const TextStyle(color: muted)),
                ),
                Text(
                  _mnt(value),
                  style: const TextStyle(
                    fontFeatures: _figures,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 14),
        if (!paid)
          FilledButton.icon(
            onPressed: _chosen ? () => _pay(tx, match) : null,
            icon: const Icon(Icons.done),
            label: const Text('Төлбөрийг туршиж бүртгэх'),
          )
        else ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: full ? _checkoutLight : warningSurface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              full
                  ? 'Бүрэн төлсөн'
                  : 'Хэсэгчлэн төлсөн · Хүргэлтийн төлөв өөрчлөгдөөгүй.',
              style: TextStyle(
                color: full ? _checkoutGreen : warningInk,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (_duplicate)
            const Text(
              'Давхардсан гүйлгээ. Төлбөрийг дахин бүртгээгүй.',
              style: TextStyle(color: warningInk),
            )
          else
            OutlinedButton.icon(
              onPressed: () {
                final replay = readStatement((_csv, 'csv')).deposits[_index];
                setState(() => _duplicate = replay.recorded(_book));
              },
              icon: const Icon(Icons.replay),
              label: const Text('Ижил гүйлгээг дахин оруулах'),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(18),
    backgroundColor: panelColor,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: SizedBox(
      width: 970,
      height: 550,
      child: Column(
        children: [
          Container(
            color: _rail,
            padding: const EdgeInsets.fromLTRB(22, 8, 10, 8),
            child: Row(
              children: [
                const Icon(Icons.science_outlined, color: _mint),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Банк тулгах · Туршилт',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => setState(_reset),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Эхнээс нь'),
                ),
                IconButton(
                  tooltip: 'Туршилтыг хаах',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Text(
              'Жишээ хуулга, баримтаар туршина. Бодит төлбөр, зарлага өөрчлөгдөхгүй.',
              style: TextStyle(color: muted),
            ),
          ),
          const Divider(height: 1, color: lineColor),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: ColoredBox(
                    color: inputSurface,
                    child: ListView(
                      padding: const EdgeInsets.all(22),
                      children: [
                        const Text(
                          '1. Орлого сонгоно уу',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (final (i, tx) in _deposits.indexed)
                          _deposit(i, tx),
                        Text(
                          'Бүртгэсэн ${_posted.length} / ${_deposits.length}',
                          style: const TextStyle(color: muted),
                        ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(width: 1, color: lineColor),
                Expanded(flex: 3, child: _review(_deposits[_index])),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
