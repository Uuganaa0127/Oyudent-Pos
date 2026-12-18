part of '../main.dart';

String? _field(Map row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value.toString().trim().isNotEmpty)
      return value.toString();
  }
  return null;
}

String? _destinationBranch(Map order, List<Map<String, dynamic>> branches) {
  final explicit = _field(order, [
    'receiving_branch_id',
    'destination_branch_id',
    'to_branch_id',
    'receivingBranchId',
  ]);
  if (explicit != null) return explicit;
  final buyer = _field(order, ['company_id', 'companyId']);
  final name = _field(order, ['company_name'])?.trim().toLowerCase();
  final candidates = branches
      .where(
        (b) =>
            b['id'] != null &&
            b['id'].toString() != order['branch_id']?.toString() &&
            ((buyer != null && b['company_id']?.toString() == buyer) ||
                (name != null && _refName(b).trim().toLowerCase() == name)),
      )
      .toList();
  return candidates.length == 1 ? candidates.single['id'].toString() : null;
}

class _TransferReview extends StatefulWidget {
  const _TransferReview(this.api, this.order, this.branches);
  final OyudentApi api;
  final Map<String, dynamic> order;
  final List<Map<String, dynamic>> branches;
  @override
  State<_TransferReview> createState() => _TransferReviewState();
}

class _TransferReviewState extends State<_TransferReview> {
  late String? branch = _destinationBranch(widget.order, widget.branches);
  List<Map<String, dynamic>> receipts = [], sent = [], received = [];
  Map<String, dynamic>? selected;
  String query = '';
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
      selected = null;
    });
    try {
      final orderId = widget.order['id'].toString();
      final results = await Future.wait([
        widget.api.orderDetails(orderId),
        widget.api.get('/in-invoice/list?no_paginate=1&sort=-created_at,-id'),
      ]);
      if (!mounted) return;
      final detail = results.first;
      final info = {...widget.order, ...detail};
      branch ??= _destinationBranch(info, widget.branches);
      sent = _asMapList(detail['items']);
      receipts = _asMapList(results.last);
      final linked = _field(info, [
        'receiving_invoice_id',
        'incoming_invoice_id',
        'transfer_in_invoice_id',
        'receivingInvoiceId',
        'incomingInvoiceId',
      ]);
      final direct = receipts
          .where(
            (r) =>
                r['id'] != null &&
                (r['id'].toString() == linked ||
                    _field(r, [
                          'source_order_id',
                          'out_order_id',
                          'order_id',
                        ]) ==
                        orderId),
          )
          .toList();
      if (direct.length == 1) {
        await compare(direct.single);
        return;
      }
    } catch (e) {
      error = e.toString();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> serverTransfers(String invoice) async {
    setState(() => busy = true);
    try {
      final query = Uri(
        queryParameters: {'no_paginate': '1', 'invoice_number[ilike]': invoice},
      ).query;
      final data = await widget.api.get('/order/internal-transfer/list?$query');
      if (!mounted) return;
      final matches = _asMapList(data)
          .where((r) => r['invoice_number']?.toString().trim() == invoice)
          .toList();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Дотоод шилжүүлэг • $invoice'),
          content: SizedBox(
            width: 640,
            height: 380,
            child: matches.isEmpty
                ? const Center(
                    child: Text('Энэ дугаартай шилжүүлэг олдсонгүй.'),
                  )
                : ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (_, i) {
                      final row = matches[i];
                      return ListTile(
                        title: Text(
                          [
                            row['product_name'],
                            row['color_name'],
                            row['size_name'],
                          ].whereType<String>().join(' • '),
                        ),
                        subtitle: Text(
                          [
                            row['direction_label'],
                            row['warehouse_name'],
                            _day(row['invoice_date']),
                          ].whereType<String>().join(' • '),
                        ),
                        trailing: Text(
                          "${row['quantity'] ?? '—'} ш\n${_apiMoney(row['gross_line_after'] ?? row['gross_line_total'])}",
                          textAlign: TextAlign.end,
                        ),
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
        ),
      );
    } catch (e) {
      if (mounted) _notice(context, '$e', failed: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> compare(Map<String, dynamic> receipt) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final id = Uri.encodeQueryComponent(receipt['id'].toString());
      final response = await widget.api.get(
        '/in-invoice/stock-detail/list?no_paginate=1&in_invoice_id=$id',
      );
      if (!mounted) return;
      received = _asMapList(response);
      selected = receipt;
    } catch (e) {
      error = e.toString();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final invoice = widget.order['invoice_number']?.toString().trim() ?? '';
    final options = {
      for (final b in widget.branches)
        if (b['id'] != null) b['id'].toString(): _refName(b),
      for (final r in receipts)
        if (r['branch_id'] != null)
          r['branch_id'].toString(): (r['branch_name'] ?? r['branch_id'])
              .toString(),
    };
    final visible = receipts
        .where(
          (r) =>
              (branch == null || r['branch_id']?.toString() == branch) &&
              '${r['invoice_number'] ?? ''} ${r['branch_name'] ?? ''}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return AlertDialog(
      title: Text('Зарлага ${widget.order['invoice_number'] ?? ''} → Орлого'),
      content: SizedBox(
        width: 780,
        height: 430,
        child: busy
            ? const Center(child: CircularProgressIndicator())
            : error != null
            ? Center(child: Text(error!))
            : selected != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Орлого ${selected!['invoice_number'] ?? selected!['id']} · ${selected!['branch_name'] ?? ''}',
                  ),
                  Expanded(child: _TransferTable(sent, received)),
                ],
              )
            : Column(
                children: [
                  DropdownButton<String>(
                    isExpanded: true,
                    value: options.containsKey(branch) ? branch : '',
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Бүх салбар'),
                      ),
                      for (final e in options.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) =>
                        setState(() => branch = v == '' ? null : v),
                  ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Хүлээн авсан орлогын баримт хайх',
                    ),
                    onChanged: (s) =>
                        setState(() => query = s.toLowerCase().trim()),
                  ),
                  Expanded(
                    child: visible.isEmpty
                        ? const Center(child: Text('Тохирох орлого олдсонгүй.'))
                        : ListView.builder(
                            itemCount: visible.length,
                            itemBuilder: (_, i) {
                              final r = visible[i];
                              return ListTile(
                                title: Text(
                                  '${r['invoice_number'] ?? r['id']}',
                                ),
                                subtitle: Text(
                                  '${r['branch_name'] ?? ''} · ${r['invoice_date'] ?? ''}',
                                ),
                                onTap: r['id'] == null
                                    ? null
                                    : () => compare(r),
                              );
                            },
                          ),
                  ),
                ],
              ),
      ),
      actions: [
        if (invoice.isNotEmpty)
          TextButton(
            onPressed: busy ? null : () => serverTransfers(invoice),
            child: const Text('Сервер дэх шилжүүлэг'),
          ),
        if (error != null)
          TextButton(onPressed: load, child: const Text('Дахин ачаалах')),
        if (selected != null)
          TextButton(
            onPressed: () => setState(() => selected = null),
            child: const Text('Өөр баримт сонгох'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Хаах'),
        ),
      ],
    );
  }
}

class _TransferTable extends StatelessWidget {
  const _TransferTable(this.sent, this.received);
  final List<Map<String, dynamic>> sent, received;
  @override
  Widget build(BuildContext context) {
    final groups =
        <String, ({String label, num? outQty, num? inQty, bool incomplete})>{};
    void add(List<Map<String, dynamic>> rows, bool incoming) {
      for (final row in rows) {
        final product = _field(row, ['product_id', 'productId']);
        final variant = _field(row, [
          'variant_id',
          'product_variant_id',
          'variantId',
        ]);
        final lot = _field(row, ['lot_number', 'lot_no', 'lotNumber']);
        final quantity = num.tryParse(
          '${incoming ? (row['first_quantity'] ?? row['received_quantity']) : row['quantity']}',
        );
        final key = jsonEncode([
          product,
          variant,
          lot,
          if (product == null || variant == null) [incoming, groups.length],
        ]);
        final previous = groups[key];
        final label = [
          _field(row, ['product_name', 'product_display_name', 'name']) ??
              product ??
              'Бараа',
          _field(row, ['variant_name', 'size_name']) ?? variant,
          row['color_name'],
          lot ?? 'LOT —',
        ].whereType<String>().join(' · ');
        groups[key] = (
          label: previous?.label ?? label,
          outQty:
              (previous != null && previous.outQty == null) ||
                  (!incoming && quantity == null)
              ? null
              : (previous?.outQty ?? 0) + (incoming ? 0 : quantity!),
          inQty:
              (previous != null && previous.inQty == null) ||
                  (incoming && quantity == null)
              ? null
              : (previous?.inQty ?? 0) + (incoming ? quantity! : 0),
          incomplete:
              previous?.incomplete == true ||
              product == null ||
              variant == null ||
              lot == null ||
              quantity == null,
        );
      }
    }

    add(sent, false);
    add(received, true);
    if (groups.isEmpty)
      return const Center(child: Text('Барааны мөр олдсонгүй.'));
    return ListView(
      children: [
        for (final g in groups.values)
          ListTile(
            leading: Icon(
              g.incomplete || g.outQty != g.inQty
                  ? Icons.warning_amber
                  : Icons.check_circle_outline,
              color: g.incomplete || g.outQty != g.inQty
                  ? Colors.orange
                  : green,
            ),
            title: Text(g.label),
            subtitle: Text(
              'Зарлага: ${g.outQty ?? '—'}     Орлого: ${g.inQty ?? '—'}' +
                  (g.incomplete ? ' · Мэдээлэл дутуу' : ''),
            ),
          ),
      ],
    );
  }
}
