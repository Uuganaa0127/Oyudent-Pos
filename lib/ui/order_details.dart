part of '../main.dart';

// The same stage always has the same icon and colour, on the rail, on
// the action that advances to it and in the order detail dialog.
({Color color, IconData icon}) _dispatchStyle(
  String status,
) => switch (status) {
  'ORDER_STATUS_PENDING' => (
    color: const Color(0xFF925708),
    icon: Icons.schedule_rounded,
  ),
  'ORDER_STATUS_PROCESSING' => (color: green, icon: Icons.inventory_2_outlined),
  'ORDER_STATUS_SHIPPING' => (
    color: const Color(0xFF7049B4),
    icon: Icons.local_shipping_outlined,
  ),
  'ORDER_STATUS_DELIVERED' => (
    color: _checkoutGreen,
    icon: Icons.task_alt_rounded,
  ),
  'ORDER_STATUS_RETURNED' => (
    color: const Color(0xFFA34D15),
    icon: Icons.assignment_return_outlined,
  ),
  'ORDER_STATUS_CANCELLED' => (color: errorInk, icon: Icons.cancel_outlined),
  'ORDER_STATUS_FAILED_DELIVERY' => (
    color: const Color(0xFFA13C25),
    icon: Icons.report_problem_outlined,
  ),
  _ => (color: muted, icon: Icons.info_outline_rounded),
};

class _DeliveryProgress extends StatelessWidget {
  const _DeliveryProgress(this.status);
  final String status;
  static const codes = [
    'ORDER_STATUS_PENDING',
    'ORDER_STATUS_PROCESSING',
    'ORDER_STATUS_SHIPPING',
    'ORDER_STATUS_DELIVERED',
  ];

  @override
  Widget build(BuildContext context) {
    final stage = codes.indexOf(status);
    if (stage < 0) {
      final style = _dispatchStyle(status);
      final message = switch (status) {
        'ORDER_STATUS_RETURNED' =>
          'Буцаагдсан · Захиалгаа шалгаж засаад дахин бэлтгэлд шилжүүлнэ үү.',
        'ORDER_STATUS_FAILED_DELIVERY' =>
          'Хүргэлт амжилтгүй · Дахин хүргэх эсвэл захиалгыг цуцална уу.',
        'ORDER_STATUS_CANCELLED' => 'Цуцлагдсан · Хүргэлт зогссон.',
        _ => 'Хүргэлтийн төлөв тодорхойгүй',
      };
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: style.color.withAlpha(18),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(style.icon, color: style.color, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: style.color,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (_, c) {
        final narrow = c.maxWidth < 590;
        Widget step(int index) {
          final code = codes[index];
          final style = _dispatchStyle(code);
          final active = stage == index;
          final done = index < stage;
          final text = _ZarlagaInvoicePageState.labels[code]!;
          final color = active
              ? Colors.white
              : done
              ? style.color
              : muted;
          return Semantics(
            selected: active,
            label: 'Хүргэлтийн 4 үе шатны ${index + 1} · $text',
            excludeSemantics: true,
            child: Container(
              decoration: BoxDecoration(
                color: active
                    ? style.color
                    : done
                    ? style.color.withAlpha(23)
                    : style.color.withAlpha(9),
                border: Border.all(
                  color: index == stage + 1
                      ? style.color.withAlpha(95)
                      : Colors.transparent,
                ),
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 5),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    done ? Icons.check_rounded : style.icon,
                    size: 16,
                    color: active ? Colors.white : style.color,
                  ),
                  if (!narrow || active) ...[
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: active
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }

        return Row(
          children: [
            for (int i = 0; i < codes.length; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                flex: narrow && i == stage ? 4 : 1,
                child: narrow && i != stage
                    ? Tooltip(
                        message: _ZarlagaInvoicePageState.labels[codes[i]]!,
                        child: step(i),
                      )
                    : step(i),
              ),
            ],
          ],
        );
      },
    );
  }
}

double _orderNumber(dynamic value) => double.tryParse('$value') ?? 0;
String _orderMoney(double value) => '₮${value.toStringAsFixed(2)}';

class _OrderDetails extends StatefulWidget {
  const _OrderDetails({
    required this.api,
    required this.id,
    required this.order,
    required this.startEditing,
    required this.branches,
    this.lookup,
    this.printSummary,
    this.readOnly = false,
    this.cached = false,
    this.transferSubmit,
  });
  final OyudentApi api;
  final String id;
  final Map<String, dynamic> order;
  final Map<String, dynamic>? printSummary;
  final bool startEditing;
  final bool readOnly;
  final bool cached;
  final Future<bool> Function(StockRow payload)? transferSubmit;
  final List<StockRow> branches;
  final ProductLookup? lookup;

  @override
  State<_OrderDetails> createState() => _OrderDetailsState();
}

class _ReturnLine {
  _ReturnLine(this.stock, this.quantity, this.price, this.taxShare);
  factory _ReturnLine.fromOrder(Map<String, dynamic> row, bool vat) {
    final gross =
        _orderNumber(row['unit_price']) * _orderNumber(row['quantity']);
    final share = gross > 0
        ? _orderNumber(row['tax']) / gross
        : (vat ? 1 / 11 : 0.0);
    return _ReturnLine(
      row,
      _stockText(_orderNumber(row['quantity'])),
      row['unit_price'].toString(),
      share,
    );
  }
  final Map<String, dynamic> stock;
  late final savedNote = _readDispatchNote(stock['note']);
  late _DispatchFields fields = savedNote.fields;
  String quantity, price;
  final double taxShare;
  int revision = 0;
  double get gross => _orderNumber(quantity) * _orderNumber(price);
  double get tax => double.parse((gross * taxShare).toStringAsFixed(2));
}

class _OrderDetailsState extends State<_OrderDetails> {
  late bool editing = !widget.readOnly && widget.startEditing;
  late final order = widget.order;
  late final original = List<Map<String, dynamic>>.from(order['items']);
  late final vat =
      _orderNumber(order['tax']) > 0 ||
      ['true', '1'].contains(order['is_vat'].toString().toLowerCase());
  late final lines = original
      .map((r) => _ReturnLine.fromOrder(r, vat))
      .toList();
  bool loadingStock = false;
  late String note = order['note']?.toString() ?? '';
  bool saving = false;
  String? error;
  final form = GlobalKey<FormState>();

  Product productFor(_ReturnLine line) =>
      widget.lookup?.resolve(
        line.stock,
        branchId: order['branch_id']?.toString(),
      ) ??
      Product.fromApi(line.stock);

  String describeLine(_ReturnLine line) {
    final p = productFor(line);
    final lot = line.fields.lot ?? p.lotNumber;
    final expiry = line.fields.expiry ?? _lotExpiry(line.stock);
    return [
      p.bothNames,
      _productSummary([
        p.categoryLabel,
        line.stock['variant_name'],
        line.stock['variant_code'],
      ]),
      _productSummary([
        if (lot.isNotEmpty) 'Лот: $lot',
        if (expiry.isNotEmpty) 'Дуусах: $expiry',
      ]),
      p.location(),
    ].where((s) => s.isNotEmpty).join('\n');
  }

  Future<void> _exportPdf() async {
    setState(() => saving = true);
    try {
      final printed = receiptOrder(widget.printSummary, order);
      final includeVat = receiptIncludesVat(printed);
      final buyerPhone = includeVat || widget.readOnly
          ? null
          : await _buyerPhone(
              widget.api,
              order: order,
              summary: widget.printSummary,
            );
      if (!includeVat) {
        printed['items'] = original.map((line) {
          final fields = _readDispatchNote(line['note']).fields;
          return {
            ...line,
            'lot_number': fields.lot ?? _stockLot(line),
            'expiration_date': fields.expiry ?? _lotExpiry(line),
          };
        }).toList();
      }
      final bytes = await buildOrderPdf(
        printed,
        format: PdfPageFormat.a4,
        includeVat: includeVat,
        buyerPhone: buyerPhone,
      );
      final number = invoiceFileNumber(
        printed['invoice_number'] ?? printed['invoiceNumber'] ?? widget.id,
      );
      if (!mounted) return;
      await FilePicker.platform.saveFile(
        fileName: includeVat
            ? 'Oyudent-$number.pdf'
            : '$settlementSheetTitle-$number.pdf',
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        bytes: bytes,
      );
    } catch (e) {
      if (mounted) setState(() => error = 'PDF хадгалж чадсангүй. $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  String get status => order['status_code']?.toString() ?? '';
  bool get editingTransfer =>
      widget.transferSubmit != null &&
      const {
        'ORDER_STATUS_PENDING',
        'ORDER_STATUS_PROCESSING',
      }.contains(status);
  double get total {
    var result = _orderNumber(
      order['total_gross'] ?? order['total_amount'] ?? order['total'],
    );
    for (final row in original) {
      result -= _orderNumber(row['quantity']) * _orderNumber(row['unit_price']);
    }
    return lines.fold(result, (sum, l) => sum + l.gross);
  }

  Future<void> addProduct() async {
    if (widget.readOnly) return;
    final branch = order['branch_id']?.toString() ?? '';
    if (loadingStock || saving || branch.isEmpty) return;
    setState(() {
      loadingStock = true;
      error = null;
    });
    try {
      final source = widget.branches
          .where((b) => b['id']?.toString() == branch)
          .firstOrNull;
      final location = SalesWarehouse.forBranch(
        source ??
            {
              'branch_name':
                  order['branch_name'] ?? widget.printSummary?['branch_name'],
            },
      );
      final stocks = await _saleStock(widget.api, branch, location);
      if (!mounted) return;
      setState(() => loadingStock = false);
      final stock = await showDialog<StockRow>(
        context: context,
        builder: (_) => _SaleStockPicker(stocks, lookup: widget.lookup),
      );
      if (stock == null || !mounted) return;
      final key = _stockLineKey(stock);
      final existing = lines
          .where((l) => _stockLineKey(l.stock) == key)
          .firstOrNull;
      final next = existing == null ? 1.0 : _orderNumber(existing.quantity) + 1;
      setState(() {
        if (existing != null) {
          existing.quantity = next.toString();
          existing.revision++;
        } else {
          final net = _orderNumber(
            stock['unit_price'] ?? stock['base_unit_price'] ?? stock['price'],
          );
          final gross = vat ? net * 1.1 : net;
          lines.add(
            _ReturnLine(
              {
                ...stock,
                'stock_id': ?_orderStockId(stock),
                'product_name': Product.fromApi(stock).name,
                'lot_no': stock['lot_no'] ?? stock['lot_number'],
                'variant_code': stock['barcode'] ?? stock['variant_code'],
                'discount': 0,
                'note': '',
              },
              '1',
              gross.toStringAsFixed(2),
              vat ? 1 / 11 : 0,
            ),
          );
        }
      });
    } catch (e) {
      if (mounted)
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => loadingStock = false);
    }
  }

  Future<void> save() async {
    if (widget.readOnly ||
        saving ||
        lines.isEmpty ||
        loadingStock ||
        (!editingTransfer && status != 'ORDER_STATUS_RETURNED') ||
        !form.currentState!.validate())
      return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final fresh = await widget.api.orderDetails(widget.id);
      if (fresh['status_code'] != status ||
          jsonEncode(fresh) != jsonEncode(order)) {
        throw Exception(
          'Захиалга өөрчлөгдсөн байна. Хаагаад дахин нээж шинэ мэдээллийг шалгана уу.',
        );
      }
      final items = <Map<String, dynamic>>[];
      var tax = _orderNumber(order['tax']);
      for (final row in original) {
        tax -= _orderNumber(row['tax']);
      }
      for (final draft in lines) {
        final line = draft.stock;
        final qty = double.parse(draft.quantity);
        final gross = double.parse(draft.price);
        final newTax = draft.tax;
        tax += newTax;
        items.add({
          'productId': line['product_id'],
          'variantId': line['variant_id'],
          'warehouseId': line['warehouse_id'],
          'inInvoiceId': _orderInvoiceId(line),
          'stockId': ?line['stock_id'],
          'quantity': qty,
          'grossUnitPrice': gross,
          'netUnitPrice': gross - newTax / qty,
          'tax': newTax,
          'discount': line['discount'] ?? 0,
          'note': _dispatchNote(
            draft.savedNote.note,
            draft.fields,
            stock: line,
          ),
        });
      }
      final payload = <String, dynamic>{
        'id': widget.id,
        'branchId': order['branch_id'],
        'companyId': order['company_id'],
        'invoiceNumber': order['invoice_number'],
        'invoiceDate': order['invoice_date'],
        'dueDate': order['due_date'],
        'isVat': order['is_vat'] ?? (_orderNumber(order['tax']) > 0),
        'discount': order['discount'] ?? 0,
        'tax': double.parse(tax.toStringAsFixed(2)),
        'total': double.parse(total.toStringAsFixed(2)),
        'items': items,
        'note': note,
        'vatBankAccountNumber': order['vat_bank_account_number'] ?? '',
        'noVatBankAccountNumber': order['no_vat_bank_account_number'] ?? '',
        'isLoan': order['is_loan'] ?? false,
        'loanMonths': order['loan_months'] ?? 0,
        'loanStart': order['loan_start'] ?? '',
      };
      if (editingTransfer) {
        if (!await widget.transferSubmit!(payload)) {
          if (mounted) setState(() => saving = false);
          return;
        }
      } else {
        await widget.api.post('/order/', payload);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          error = e.toString().replaceFirst('Exception: ', '');
          saving = false;
        });
    }
  }

  Widget numberField(int i, {required bool price}) => SizedBox(
    width: 150,
    child: TextFormField(
      key: ValueKey((lines[i], price, price ? 0 : lines[i].revision)),
      initialValue: price ? lines[i].price : lines[i].quantity,
      enabled: !saving,
      decoration: InputDecoration(
        labelText: price
            ? (vat ? 'НӨАТ-тай нэгж үнэ (₮)' : 'Нэгж үнэ (₮)')
            : 'Тоо хэмжээ',
      ),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      validator: (text) {
        final n = double.tryParse(text ?? '');
        if (n == null || !n.isFinite || n < 0 || (!price && n == 0))
          return 'Зөв тоон утга оруулна уу';
        return null;
      },
      onChanged: (v) => setState(() {
        if (price) {
          lines[i].price = v;
        } else {
          lines[i].quantity = v;
        }
      }),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      '${editingTransfer
          ? 'Шилжүүлэг засах'
          : editing
          ? 'Буцаагдсан захиалгыг засах'
          : 'Захиалгын дэлгэрэнгүй'} · ${order['invoice_number'] ?? widget.id}',
    ),
    content: SizedBox(
      width: 640,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.cached)
                const Text(
                  'Офлайн · Хадгалсан хувилбар',
                  style: TextStyle(color: warningInk),
                )
              else if (widget.readOnly)
                const Text(
                  'Шилжүүлэг хэсгээс удирдана',
                  style: TextStyle(color: violet),
                ),
              _DeliveryProgress(status),
              const Divider(height: 24),
              Text(
                [
                  order['company_name'],
                  order['branch_name'],
                ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
              ),
              Text(
                'Баримтын огноо: ${_displayApiDate(order['invoice_date'])}   Төлөх огноо: ${_displayApiDate(order['due_date'])}',
              ),
              if (editing)
                OutlinedButton.icon(
                  onPressed:
                      saving || loadingStock || order['branch_id'] == null
                      ? null
                      : addProduct,
                  icon: const Icon(Icons.add_shopping_cart),
                  label: const Text('Бараа нэмэх'),
                ),
              if (loadingStock) const LinearProgressIndicator(),
              if (lines.isEmpty) const Text('Захиалгад бараа байхгүй.'),
              if (!editing && lines.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: _InvoiceGrid(
                    headers: const [
                      '№',
                      'Бараа · Ангилал · Лот · Байршил',
                      'Тоо',
                      'Нэгж үнэ',
                      'Нийт дүн',
                    ],
                    widths: const [0.43, 3.1, 0.8, 1.25, 1.4],
                    numericFrom: 2,
                    minWidth: 630,
                    rows: [
                      for (final (i, l) in lines.indexed)
                        [
                          '${i + 1}',
                          describeLine(l),
                          _stockText(_orderNumber(l.quantity)),
                          '₮${_receiptMoney(_orderNumber(l.price))}',
                          '₮${_receiptMoney(_orderNumber(l.stock['gross_line_after'] ?? l.stock['gross_line_total'] ?? l.gross))}',
                        ],
                    ],
                  ),
                ),
              if (editing)
                for (var i = 0; i < lines.length; i++) ...[
                  const Divider(height: 24),
                  Text(
                    productFor(lines[i]).bothNames,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    [
                          lines[i].stock['variant_name'],
                          lines[i].stock['variant_code'],
                          productFor(lines[i]).categoryLabel,
                          productFor(lines[i]).location(),
                        ]
                        .whereType<String>()
                        .where((s) => s.isNotEmpty)
                        .join(' · '),
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      numberField(i, price: false),
                      numberField(i, price: true),
                      _DispatchFieldsButton(
                        key: ObjectKey(lines[i]),
                        stockLot: _stockLot(lines[i].stock),
                        stockDate: _lotExpiry(lines[i].stock),
                        fields: lines[i].fields,
                        onChanged: saving || loadingStock
                            ? null
                            : (value) =>
                                  setState(() => lines[i].fields = value),
                      ),
                      TextButton.icon(
                        onPressed: saving || loadingStock
                            ? null
                            : () => setState(() => lines.removeAt(i)),
                        icon: const Icon(Icons.remove_circle_outline),
                        label: const Text('Мөр хасах'),
                      ),
                    ],
                  ),
                ],
              const Divider(height: 24),
              if (editing)
                TextFormField(
                  initialValue: note,
                  enabled: !saving,
                  decoration: const InputDecoration(
                    labelText: 'Захиалгын тэмдэглэл',
                  ),
                  onChanged: (v) => note = v,
                )
              else if (note.isNotEmpty)
                Text(note),
              const SizedBox(height: 12),
              Text(
                'Захиалгын нийт дүн  ${_orderMoney(total)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (saving) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    ),
    actions: [
      if (!editing)
        TextButton.icon(
          onPressed: saving ? null : _exportPdf,
          icon: const Icon(Icons.picture_as_pdf_outlined),
          label: const Text('A4 PDF'),
        ),
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: Text(editing ? 'Болих' : 'Хаах'),
      ),
      if (!widget.readOnly &&
          (editingTransfer || status == 'ORDER_STATUS_RETURNED'))
        FilledButton(
          onPressed: saving || loadingStock || (editing && lines.isEmpty)
              ? null
              : editing
              ? save
              : () => setState(() => editing = true),
          child: Text(
            editing ? 'Өөрчлөлт хадгалах' : 'Буцаагдсан захиалгыг засах',
          ),
        ),
    ],
  );
}
