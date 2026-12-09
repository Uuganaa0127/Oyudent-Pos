part of '../main.dart';

class IncomingInvoicesPage extends StatefulWidget {
  final String apiToken;
  final String? initialBranchId;
  final Future<void> Function() onReload;
  const IncomingInvoicesPage({
    super.key,
    required this.apiToken,
    required this.initialBranchId,
    required this.onReload,
  });
  @override
  State<IncomingInvoicesPage> createState() => _IncomingInvoicesPageState();
}

class _IncomingInvoicesPageState extends State<IncomingInvoicesPage> {
  late final OyudentApi api = OyudentApi(widget.apiToken);
  List<Map<String, dynamic>> invoices = [];
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final body = await api.get(
        '/in-invoice/list?no_paginate=1&sort=-created_at,-id',
      );
      if (mounted) setState(() => invoices = _asMapList(body));
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _TopBar(
        title: 'Orlogo · Incoming stock',
        subtitle: 'Create incoming invoices and add warehouse quantities',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Search both warehouses',
              icon: const Icon(Icons.warehouse_outlined),
              onPressed: widget.apiToken.isEmpty
                  ? null
                  : () => showDialog(
                      context: context,
                      builder: (_) => _WarehouseSearch(widget.apiToken),
                    ),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.document_scanner_outlined),
              label: const Text('Import PI'),
              onPressed: widget.apiToken.isEmpty
                  ? null
                  : () async {
                      final saved = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => _PiReview(
                            token: widget.apiToken,
                            branch: widget.initialBranchId,
                            reload: widget.onReload,
                          ),
                        ),
                      );
                      if (saved == true && mounted) {
                        await widget.onReload();
                        await _load();
                      }
                    },
            ),
            IconButton(
              onPressed: loading ? null : _load,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: widget.apiToken.isEmpty
                  ? null
                  : () async {
                      final saved = await showDialog<bool>(
                        context: context,
                        builder: (_) => _IncomingInvoiceDialog(
                          apiToken: widget.apiToken,
                          initialBranchId: widget.initialBranchId,
                          onProductSaved: widget.onReload,
                        ),
                      );
                      if (saved == true) {
                        await widget.onReload();
                        await _load();
                      }
                    },
              icon: const Icon(Icons.add),
              label: const Text('Орлого нэмэх'),
            ),
          ],
        ),
      ),
      Expanded(
        child: loading
            ? const _BusyBar('Loading incoming invoices…')
            : error != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Could not load incoming invoices: $error'),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _load,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              )
            : invoices.isEmpty
            ? const Center(child: Text('No incoming invoices yet.'))
            : ListView.separated(
                padding: const EdgeInsets.all(24),
                itemCount: invoices.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final invoice = invoices[index];
                  return Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Edit incoming invoice',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: invoice['id'] == null
                              ? null
                              : () async {
                                  if (await showDialog<bool>(
                                        context: context,
                                        builder: (_) => _IncomingInvoiceDialog(
                                          invoice: invoice,
                                          apiToken: widget.apiToken,
                                          initialBranchId:
                                              widget.initialBranchId,
                                          onProductSaved: widget.onReload,
                                        ),
                                      ) ==
                                      true) {
                                    await widget.onReload();
                                    if (mounted) await _load();
                                  }
                                },
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (invoice['invoice_number'] ?? 'Invoice')
                                    .toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${invoice['branch_name'] ?? 'Branch'} · ${invoice['invoice_date'] ?? ''}',
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '₮${_money(_asInt(invoice['total_gross_amount'] ?? invoice['total']).toDouble())}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    ],
  );
}

class _IncomingLine {
  String? sourceName;
  String sourcePrice = '', pieces = '1';
  bool pricePerPiece = false;
  String? productId, variantId, warehouseId;
  List<Map<String, dynamic>> variants = [];
  final lotNumber = TextEditingController(),
      quantity = TextEditingController(text: '1'),
      unitCost = TextEditingController(text: '0'),
      netPrice = TextEditingController(text: '0'),
      grossPrice = TextEditingController(text: '0');
  DateTime? expirationDate;
  bool includeInStockReport = false;
  void dispose() {
    lotNumber.dispose();
    quantity.dispose();
    unitCost.dispose();
    netPrice.dispose();
    grossPrice.dispose();
  }
}

class _IncomingInvoiceDialog extends StatefulWidget {
  final String apiToken;
  final String? initialBranchId;
  final Map<String, dynamic>? invoice, pi;
  final Future<void> Function() onProductSaved;
  const _IncomingInvoiceDialog({
    required this.apiToken,
    required this.initialBranchId,
    this.invoice,
    this.pi,
    required this.onProductSaved,
  });
  @override
  State<_IncomingInvoiceDialog> createState() => _IncomingInvoiceDialogState();
}

class _IncomingInvoiceDialogState extends State<_IncomingInvoiceDialog> {
  late final OyudentApi api = OyudentApi(widget.apiToken);
  final invoiceNumber = TextEditingController();
  DateTime invoiceDate = DateTime.now();
  final shipmentTerms = _ShipmentTerms();
  bool detailsReady = false;
  String? branchId;
  List<Map<String, dynamic>> branches = [], warehouses = [], products = [];
  final lines = <_IncomingLine>[_IncomingLine()];
  bool loading = true, saving = false;
  String? error;
  @override
  void initState() {
    super.initState();
    branchId = widget.initialBranchId;
    _loadRefs();
  }

  @override
  void dispose() {
    invoiceNumber.dispose();
    for (final line in lines) line.dispose();
    super.dispose();
  }

  Future<void> _loadRefs() async {
    try {
      final values = await Future.wait([
        widget.pi?['review_products'] != null
            ? Future.value(<String, dynamic>{
                'data': widget.pi!['review_products'],
              })
            : api.get('/product/ref'),
        api.get('/branch/list?no_paginate=1'),
        api.get('/warehouse/ref/list'),
      ]);
      if (!mounted) return;
      products = _asMapList(values[0]['data']);
      branches = _asMapList(values[1]);
      warehouses = _asMapList(values[2]['data']);
      branchId ??= branches.isNotEmpty
          ? (branches.first['id'] ?? branches.first['code'])?.toString()
          : null;
      final pi = widget.pi;
      if (pi != null) {
        shipmentTerms.currency = (pi['currency'] ?? 'supplier currency')
            .toString()
            .toUpperCase();
        final terms = pi['pricing_terms'];
        if (terms is _ShipmentTerms) {
          shipmentTerms.inputs.addAll(terms.inputs);
          shipmentTerms.freightBasis = terms.freightBasis;
          shipmentTerms.vat = terms.vat;
        }
        invoiceNumber.text = (pi['invoice_number'] ?? '').toString();
        invoiceDate =
            DateTime.tryParse(pi['invoice_date'].toString()) ?? invoiceDate;
        final refs = <String, List<Map<String, dynamic>>>{};
        for (final v in _asMapList(pi['review_variants'])) {
          refs.putIfAbsent(v['product_id'].toString(), () => []).add(v);
        }
        for (final r in _asMapList(pi['items'])) {
          final id = r['product_id'] as String;
          refs[id] ??= _asMapList(
            await api.get(
              '/product/variant/list?no_paginate=1&product_id=${Uri.encodeQueryComponent(id)}',
            ),
          );
          if (!mounted) return;
          final line = _IncomingLine()
            ..productId = id
            ..variants = refs[id]!;
          final keys = [r['reference'], r['barcode']]
              .whereType<Object>()
              .map((v) => v.toString().trim().toLowerCase())
              .where((v) => v.isNotEmpty)
              .toSet();
          final matches = line.variants
              .where(
                (v) => [v['sku'], v['barcode'], v['barCode']].any(
                  (code) =>
                      keys.contains(code?.toString().trim().toLowerCase()),
                ),
              )
              .toList();
          final chosen = r['chosen_variant'];
          if (chosen != null) {
            if (line.variants.any((v) => _id(v) == chosen))
              line.variantId = chosen;
          } else if (matches.length == 1)
            line.variantId = _id(matches.single);
          line.sourcePrice = (r['source_price'] ?? r['unit_cost'] ?? '')
              .toString();
          line.pieces = (r['pieces_per_unit'] ?? 1).toString();
          line.pricePerPiece = r['price_basis'] == 'piece';
          line.quantity.text = (r['quantity'] ?? '').toString();
          line.unitCost.text = pi['currency'].toString().toUpperCase() == 'MNT'
              ? (r['unit_cost'] ?? '').toString()
              : '';
          if (r['applied_cost'] != null) {
            line.unitCost.text = r['applied_cost'];
            line.netPrice.text = r['applied_net'];
            line.grossPrice.text = r['applied_gross'];
          }
          line.lotNumber.text = (r['lot'] ?? '').toString();
          line.expirationDate = DateTime.tryParse(r['expiry'].toString());
          lines.add(line);
        }
        if (lines.length > 1) lines.removeAt(0).dispose();
      }
      final invoice = widget.invoice;
      if (invoice != null) {
        final details = _asMapList(
          await api.get(
            '/in-invoice/stock-detail/list?no_paginate=1&in_invoice_id=${Uri.encodeQueryComponent(invoice['id'].toString())}',
          ),
        );
        if (!mounted) return;
        final first = details.firstOrNull;
        branchId = (first?['branch_id'] ?? invoice['branch_id'])?.toString();
        invoiceNumber.text = (invoice['invoice_number'] ?? '').toString();
        invoiceDate = DateTime.parse(
          (invoice['in_invoice_date'] ??
                  invoice['invoice_date'] ??
                  first?['in_invoice_date'] ??
                  first?['invoice_date'])
              .toString(),
        );
        final refs = <String, List<Map<String, dynamic>>>{};
        for (final row in details) {
          final id = row['product_id'].toString();
          refs[id] ??= _asMapList(
            await api.get(
              '/product/variant/list?no_paginate=1&product_id=${Uri.encodeQueryComponent(id)}',
            ),
          );
          if (!mounted) return;
          final line = _IncomingLine()
            ..productId = id
            ..variantId = row['variant_id']?.toString()
            ..variants = refs[id]!
            ..warehouseId = row['warehouse_id']?.toString();
          line.quantity.text = (row['first_quantity'] ?? row['quantity'] ?? 0)
              .toString();
          line.unitCost.text = (row['unit_cost'] ?? 0).toString();
          line.netPrice.text = (row['net_unit_price'] ?? 0).toString();
          line.grossPrice.text = (row['gross_unit_price'] ?? 0).toString();
          line.lotNumber.text = (row['batch_number'] ?? row['note'] ?? '')
              .toString();
          line.includeInStockReport = row['include_in_stock_report'] == true;
          final date = DateTime.tryParse(row['expiration_date'].toString());
          line.expirationDate = date != null && date.year > 1 ? date : null;
          lines.add(line);
        }
        if (details.isNotEmpty) lines.removeAt(0).dispose();
      }
      detailsReady = true;
      setState(() => loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = '$e';
        });
      }
    }
  }

  String _label(Map<String, dynamic> m) =>
      ((m['mn_name'] ??
              m['mnName'] ??
              m['name'] ??
              m['title'] ??
              m['barcode'] ??
              '')
          .toString());
  String _id(Map<String, dynamic> m) => (m['id'] ?? m['code'] ?? '').toString();
  Future<void> _loadVariants(
    _IncomingLine line,
    String productId, {
    bool selectNew = false,
  }) async {
    try {
      final body = await api.get(
        '/product/variant/list?no_paginate=1&product_id=${Uri.encodeQueryComponent(productId)}',
      );
      final values = _asMapList(body);
      if (!mounted || !lines.contains(line) || line.productId != productId) {
        return;
      }
      setState(() {
        final previous = line.variants.map(_id).toSet();
        final added = values
            .map(_id)
            .where((id) => !previous.contains(id))
            .toList();
        final ids = values.map(_id).toSet();
        line.variants = values;
        if (selectNew && added.length == 1) {
          line.variantId = added.single;
        } else if (!ids.contains(line.variantId)) {
          line.variantId = ids.length == 1 ? ids.single : null;
        }
      });
    } catch (e) {
      if (mounted && lines.contains(line) && line.productId == productId) {
        setState(() => error = '$e');
      }
    }
  }

  double get _grossTotal => lines.fold(
    0,
    (sum, line) =>
        (sum +
        (double.tryParse(line.grossPrice.text) ?? 0) *
            (double.tryParse(line.quantity.text) ?? 0)),
  );
  List<Map<String, dynamic>> _invoiceItems() {
    final grouped = <String, Map<String, dynamic>>{};
    for (final line in lines) {
      final date = line.expirationDate?.toIso8601String().substring(0, 10);
      final item = <String, dynamic>{
        'branch_id': branchId,
        'product_id': line.productId,
        'product_variant_id': line.variantId,
        'unit_cost': double.tryParse(line.unitCost.text) ?? 0,
        'net_unit_price': double.tryParse(line.netPrice.text) ?? 0,
        'gross_unit_price': double.tryParse(line.grossPrice.text) ?? 0,
        'expiration_date': date == null ? null : '$date 00:00',
      };
      final group = grouped.putIfAbsent(
        jsonEncode(item),
        () => {...item, 'lines': <Map<String, dynamic>>[]},
      );
      (group['lines'] as List).add({
        'warehouse_id': line.warehouseId,
        'quantity': num.tryParse(line.quantity.text),
        'note': line.lotNumber.text.trim(),
        'batch_number': line.lotNumber.text.trim(),
        'include_in_stock_report': line.includeInStockReport,
      });
    }
    return grouped.values.toList();
  }

  Future<void> _save() async {
    if (lines.any(
      (line) => line.includeInStockReport && line.lotNumber.text.trim().isEmpty,
    )) {
      setState(
        () => error = 'Тайланд тусгах мөрийн цувралын дугаарыг оруулна уу.',
      );
      return;
    }
    if (branchId == null || branchId!.isEmpty) {
      setState(() => error = 'Select a branch.');
      return;
    }
    if (widget.pi != null &&
        lines.any((line) => double.tryParse(line.unitCost.text) == null)) {
      setState(
        () => error =
            'Enter or confirm the unit cost in ₮ for every imported line.',
      );
      return;
    }
    if (lines.any(
      (x) =>
          x.productId == null ||
          x.variantId == null ||
          x.warehouseId == null ||
          (num.tryParse(x.quantity.text) ?? 0) <= 0,
    )) {
      setState(
        () => error = 'Choose a product, variant, warehouse, and positive quantity for every row.',
      );
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await api.post('/in-invoice/', {
        if (widget.invoice != null) 'id': widget.invoice!['id'],
        'branchId': branchId,
        'invoice_number': invoiceNumber.text.trim(),
        'in_invoice_date':
            '${invoiceDate.year}-${invoiceDate.month.toString().padLeft(2, '0')}-${invoiceDate.day.toString().padLeft(2, '0')}',
        'list': _invoiceItems(),
      });
      if (mounted) {
        _notice(context, 'Incoming invoice saved.');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e.toString());
        _notice(context, 'Could not finish saving: $e', failed: true);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 950,
      height: 750,
      child: loading
          ? const _BusyBar('Loading incoming invoices…')
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 18, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.invoice == null
                              ? 'Орлого нэмэх'
                              : 'Орлого засах',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: saving
                            ? null
                            : () => Navigator.pop(context, false),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(22),
                    children: [
                      _ShipmentPricing(
                        lines: lines,
                        terms: shipmentTerms,
                        products: products,
                        onApply: () => setState(() {}),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextButton.icon(
                              onPressed: () async {
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: invoiceDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2100),
                                );
                                if (date != null) {
                                  setState(() => invoiceDate = date);
                                }
                              },
                              icon: const Icon(Icons.calendar_today),
                              label: Text(
                                'Invoice date · ${invoiceDate.year}-${invoiceDate.month.toString().padLeft(2, '0')}-${invoiceDate.day.toString().padLeft(2, '0')}',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _ReferenceDropdown(
                              initialValue: branchId,
                              decoration: const InputDecoration(
                                labelText: 'Branch',
                              ),
                              items: branches
                                  .map(
                                    (x) => DropdownMenuItem(
                                      value: _id(x),
                                      child: Text(_label(x)),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) => setState(() => branchId = v),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: invoiceNumber,
                              decoration: const InputDecoration(
                                labelText: 'Supplier invoice number (optional)',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ...lines.asMap().entries.map((entry) {
                        final index = entry.key;
                        final line = entry.value;
                        return Card(
                          color: const Color(0xfff7f8f6),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Product line ${index + 1}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Барааны хувилбар нэмэх, засах',
                                      icon: const Icon(Icons.edit_outlined),
                                      onPressed:
                                          line.productId == null || saving
                                          ? null
                                          : () async {
                                              final id = line.productId!;
                                              final saved =
                                                  await showDialog<bool>(
                                                    context: context,
                                                    builder: (_) =>
                                                        _ProductCreateDialog(
                                                          apiToken:
                                                              widget.apiToken,
                                                          editId: id,
                                                        ),
                                                  );
                                              if (saved != true || !mounted)
                                                return;
                                              try {
                                                final refreshed = await api.get(
                                                  '/product/ref',
                                                );
                                                if (!mounted) return;
                                                setState(
                                                  () => products = _asMapList(
                                                    refreshed,
                                                  ),
                                                );
                                                await Future.wait([
                                                  for (final item
                                                      in lines.where(
                                                        (row) =>
                                                            row.productId == id,
                                                      ))
                                                    _loadVariants(
                                                      item,
                                                      id,
                                                      selectNew: identical(
                                                        item,
                                                        line,
                                                      ),
                                                    ),
                                                ]);
                                                if (mounted)
                                                  await widget.onProductSaved();
                                              } catch (e) {
                                                if (mounted)
                                                  setState(
                                                    () => error = e.toString(),
                                                  );
                                              }
                                            },
                                    ),
                                    IconButton(
                                      onPressed: lines.length <= 1
                                          ? null
                                          : () => setState(
                                              () => lines
                                                  .removeAt(index)
                                                  .dispose(),
                                            ),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: _ReferenceDropdown(
                                        initialValue: line.productId,
                                        decoration: const InputDecoration(
                                          labelText: 'Product',
                                        ),
                                        items: products
                                            .map(
                                              (x) => DropdownMenuItem(
                                                value: _id(x),
                                                child: Text(
                                                  _label(x),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (v) {
                                          setState(() {
                                            line.productId = v;
                                            line.variantId = null;
                                            line.variants = [];
                                          });
                                          if (v != null) _loadVariants(line, v);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: _ReferenceDropdown(
                                        key: ValueKey((
                                          line,
                                          line.productId,
                                          line.variantId,
                                        )),
                                        initialValue: line.variantId,
                                        decoration: const InputDecoration(
                                          labelText: 'Хувилбар / баркод',
                                        ),
                                        items: line.variants
                                            .map(
                                              (x) => DropdownMenuItem(
                                                value: _id(x),
                                                child: Text(
                                                  [
                                                        x['barcode'] ??
                                                            x['barCode'],
                                                        x['sku'],
                                                        x['size_name'],
                                                        x['color_name'],
                                                        x['unit_name'],
                                                      ]
                                                      .whereType<String>()
                                                      .where(
                                                        (v) => v.isNotEmpty,
                                                      )
                                                      .join(' · '),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (v) =>
                                            setState(() => line.variantId = v),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: _ReferenceDropdown(
                                        initialValue: line.warehouseId,
                                        decoration: const InputDecoration(
                                          labelText: 'Warehouse',
                                        ),
                                        items: warehouses
                                            .map(
                                              (x) => DropdownMenuItem(
                                                value: _id(x),
                                                child: Text(
                                                  _label(x),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (v) => setState(
                                          () => line.warehouseId = v,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                TextField(
                                  controller: line.lotNumber,
                                  decoration: const InputDecoration(
                                    labelText: 'Warehouse note / lot number',
                                  ),
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: line.quantity,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Quantity',
                                        ),
                                        onChanged: (_) => setState(() {}),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: line.unitCost,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Unit cost',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: line.netPrice,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Price without VAT',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: line.grossPrice,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Price with VAT',
                                        ),
                                        onChanged: (_) => setState(() {}),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    TextButton(
                                      onPressed: () async {
                                        final d = await showDatePicker(
                                          context: context,
                                          initialDate:
                                              line.expirationDate ??
                                              DateTime.now(),
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2100),
                                        );
                                        if (d != null)
                                          setState(
                                            () => line.expirationDate = d,
                                          );
                                      },
                                      child: Text(
                                        line.expirationDate == null
                                            ? 'Expiry date'
                                            : '${line.expirationDate!.year}-${line.expirationDate!.month}-${line.expirationDate!.day}',
                                      ),
                                    ),
                                  ],
                                ),
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Тайланд тусгах'),
                                  value: line.includeInStockReport,
                                  onChanged: (value) => setState(
                                    () => line.includeInStockReport =
                                        value ?? false,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => lines.add(_IncomingLine())),
                            icon: const Icon(Icons.add),
                            label: const Text('Add line'),
                          ),
                          const Spacer(),
                          Text(
                            'Gross total: ₮${_money(_grossTotal)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      OutlinedButton.icon(
                        onPressed: saving
                            ? null
                            : () async {
                                final created = await showDialog<bool>(
                                  context: context,
                                  builder: (_) => _ProductCreateDialog(
                                    apiToken: widget.apiToken,
                                  ),
                                );
                                if (created == true) {
                                  await widget.onProductSaved();
                                  final result = await api.get('/product/ref');
                                  if (mounted)
                                    setState(
                                      () =>
                                          products = _asMapList(result['data']),
                                    );
                                }
                              },
                        icon: const Icon(Icons.add_box_outlined),
                        label: const Text('Add new product and variant'),
                      ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            error!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: saving
                            ? null
                            : () => Navigator.pop(context, false),
                        child: const Text('Close'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: saving || loading || !detailsReady
                            ? null
                            : _save,
                        child: saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Save incoming invoice'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    ),
  );
}
