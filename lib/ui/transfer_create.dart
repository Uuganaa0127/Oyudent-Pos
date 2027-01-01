part of '../main.dart';

// The server resolves transfers from the sending branch and the billing
// company. It creates a pending order first. Only the separate Ship action
// moves stock. Never send an ordinary customer order as a fallback.
class _TransferChoices {
  const _TransferChoices(this.route, this.buyers, this.stock);
  final (String, String, String) route;
  final Map<String, String> buyers;
  final Map<String, StockRow> stock;

  static Future<_TransferChoices> load(
    OyudentApi api,
    String from,
    bool mn,
  ) async {
    Future<List<StockRow>> read(String path) async =>
        _asMapList(await api.get(path), requiredList: true);
    final branches = await read('/branch/ref');
    final sender = branches.where((b) => '${b['id']}' == from).singleOrNull;
    final destination = switch (sender == null
        ? ''
        : _transferName(_refName(sender))) {
      'oyudent' => 'centech',
      'centech' => 'oyudent',
      _ => '',
    };
    final other = branches
        .where(
          (b) =>
              _field(b, ['id']) != null &&
              '${b['id']}' != from &&
              _transferName(_refName(b)) == destination,
        )
        .singleOrNull;
    if (sender == null || destination.isEmpty || other == null) {
      throw FormatException(
        mn
            ? 'Илгээх болон хүлээн авах салбарын нэр, эрхээ шалгана уу.'
            : 'Check both sending and receiving branch names and access.',
      );
    }
    final target = '${other['id']}';
    final linked = _field(other, ['company_id', 'companyId']);
    final buyers = <String, String>{};
    for (final c in await read('/company/ref')) {
      final id = _field(c, ['id']);
      final name = _refName(c);
      if (id == null ||
          (linked != null && id != linked) ||
          _transferName(name) != destination)
        continue;
      if (_transferTarget({
            'branch_id': from,
            'company_id': id,
            'company_name': name,
          }, branches) !=
          target)
        continue;
      final reg = _field(c, ['register_number', 'registerNumber', 'reg_no']);
      buyers[id] = '$name · ${reg ?? id}';
    }
    if (buyers.isEmpty) {
      throw FormatException(
        mn
            ? 'Хүлээн авах салбарын харилцагч таарахгүй байна.'
            : 'No matching customer for the receiving branch.',
      );
    }
    final rows = await read(
      '/order/get-available-stocks?branch_id=${Uri.encodeQueryComponent(from)}&only_received=1&no_paginate=1',
    );
    final expiry = StockExpiry(DateTime.now());
    final stock = <String, StockRow>{};
    final duplicate = <String>{};
    for (final row in rows) {
      if ([
        'branch_id',
        'branchId',
      ].any((k) => row[k] != null && '${row[k]}' != from))
        continue;
      final item = <String, dynamic>{
        ...row,
        'stock_id':
            row['stock_id'] ?? row['stockId'] ?? row['stockID'] ?? row['id'],
        'in_invoice_id':
            row['in_invoice_id'] ?? row['inInvoiceId'] ?? row['invoice_id'],
        'variant_id':
            row['variant_id'] ?? row['product_variant_id'] ?? row['variantId'],
        'product_id': row['product_id'] ?? row['productId'],
        'warehouse_id': row['warehouse_id'] ?? row['warehouseId'],
        'warehouse_name': row['warehouse_name'] ?? row['warehouseName'],
        'product_name': row['product_name'] ?? row['productName'],
        'expiration_date': row['expiration_date'] ?? row['expirationDate'],
        'quantity': row['quantity'] ?? row['qty'],
      };
      final id = _orderStockId(item);
      if (id == null ||
          !_hasOrderIds(item) ||
          [
            'stock_id',
            'in_invoice_id',
            'product_id',
            'variant_id',
            'warehouse_id',
          ].any(
            (k) =>
                '${item[k]}'.trim().isEmpty ||
                item[k] == '00000000-0000-0000-0000-000000000000',
          ))
        continue;
      if (stock.containsKey(id)) duplicate.add(id);
      if ((_amount1000(item['quantity']) ?? 0) == 0 ||
          (_lotExpiry(item).isNotEmpty &&
              (expiry.days(Product.fromApi(item)) ?? -1) < 0))
        continue;
      stock[id] = item;
    }
    for (final id in duplicate) {
      stock.remove(id);
    }
    return _TransferChoices(
      (target, _refName(sender), _refName(other)),
      buyers,
      stock,
    );
  }
}

extension _CreateBranchTransfer on _BranchTransfersPageState {
  bool get canCreateTransfer =>
      widget.api != null &&
      updated != null &&
      !saved &&
      !denied &&
      !loading &&
      journal != null;

  Future<void> createTransfer() async {
    if (busy || !canCreateTransfer) return;
    final api = widget.api!;
    final from = widget.branchId!;
    final scope = revision;
    bool current() => mounted && scope == revision && canCreateTransfer;
    expanded = '';
    busy = true;
    repaint();
    try {
      final options = await _TransferChoices.load(api, from, widget.mongolian);
      if (!current()) return;
      if (options.stock.isEmpty) {
        throw FormatException(
          t(
            'Шилжүүлэх боломжтой үлдэгдэл алга. Орлогын падаан, хугацаа, үлдэгдлээ шалгана уу.',
            'No transferable stock. Check receipt IDs, expiry dates and quantities.',
          ),
        );
      }
      final number = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _TransferCreator(
          api: api,
          branch: from,
          options: options,
          mn: widget.mongolian,
          current: current,
          confirm: confirmChange,
        ),
      );
      if (!current() || number == null) return;
      search.clear();
      query = status = '';
      direction = 'out';
      await reload();
      if (!mounted || scope + 1 != revision) return;
      _notice(
        context,
        number.isEmpty
            ? t(
                'Илгээсэн эсэхийг шилжүүлгийн жагсаалтаас шалгана уу.',
                'Check the transfer list before entering the order again.',
              )
            : t(
                'Шилжүүлэг $number үүслээ. Бэлтгэж, илгээхэд бэлэн.',
                'Transfer $number saved. Ready to prepare and ship.',
              ),
        failed: number.isEmpty,
      );
    } catch (e) {
      if (!current()) return;
      if (e is OyudentApiException && (e.status == 401 || e.status == 403)) {
        _notice(
          context,
          t(
            'Шилжүүлэг үүсгэх эрхээ шалгана уу.',
            'Check your transfer access.',
          ),
          failed: true,
        );
      } else {
        _notice(
          context,
          e is FormatException
              ? e.message
              : t(
                  'Шилжүүлгийн мэдээлэл татаж чадсангүй. Дахин оролдоно уу.',
                  'Could not load transfer details. Please retry.',
                ),
          failed: true,
        );
      }
    } finally {
      if (mounted) {
        busy = false;
        repaint();
      }
    }
  }
}

class _TransferCreator extends StatefulWidget {
  const _TransferCreator({
    required this.api,
    required this.branch,
    required this.options,
    required this.mn,
    required this.current,
    required this.confirm,
  });

  final OyudentApi api;
  final String branch;
  final _TransferChoices options;
  final bool mn;
  final bool Function() current;
  final Future<bool> Function(String, String) confirm;

  @override
  State<_TransferCreator> createState() => _TransferCreatorState();
}

class _TransferDraftLine {
  _TransferDraftLine(this.row)
    : price = _productValue(row, [
        'unit_price',
        'net_unit_price',
        'base_unit_price',
        'price',
      ]);
  final StockRow row;
  String quantity = '1', price;
  String get id => _orderStockId(row)!;
  String get label => _dispatchNote('', (
    lot: _stockLot(row),
    expiry: _lotExpiry(row).isEmpty ? null : _lotExpiry(row),
  ));
  double get amount {
    final amount = _orderNumber(price) * _orderNumber(quantity);
    return amount.isFinite && amount > 0 ? amount : 0;
  }

  bool available(StockRow? live) =>
      live != null &&
      _issuedKey(row) == _issuedKey(live) &&
      _orderInvoiceId(row) == _orderInvoiceId(live) &&
      _stockLot(row) == _stockLot(live) &&
      _lotExpiry(row) == _lotExpiry(live) &&
      (_amount1000(live['quantity']) ?? 0) >= (_amount1000(quantity) ?? 1);

  StockRow get payload => {
    'productId': row['product_id'],
    'variantId': row['variant_id'],
    'warehouseId': row['warehouse_id'],
    'inInvoiceId': _orderInvoiceId(row),
    'stockId': id,
    'batchNumber': _stockLot(row),
    'expirationDate': _lotExpiry(row),
    'quantity': num.parse(quantity),
    'grossUnitPrice': num.parse(price),
    'netUnitPrice': num.parse(price),
    'tax': 0,
    'discount': 0,
    'note': label,
  };
}

class _TransferCreatorState extends State<_TransferCreator> {
  final form = GlobalKey<FormState>();
  final lines = <_TransferDraftLine>[];
  late String? buyer = widget.options.buyers.keys.singleOrNull;
  bool saving = false, waiting = false;
  String? error;
  String note = '';
  StockRow? uncertain;
  String t(String mn, String en) => widget.mn ? mn : en;
  bool get locked => saving || uncertain != null;
  String get route => '${widget.options.route.$2} → ${widget.options.route.$3}';
  double get total => lines.fold<double>(0, (a, line) => a + line.amount);

  Future<void> add() async {
    final stocks = widget.options.stock;
    final available = stocks.keys.toSet()..removeAll(lines.map((l) => l.id));
    final selection = await showDialog<StockRow>(
      context: context,
      builder: (_) =>
          _SaleStockPicker([for (final id in available) stocks[id]!]),
    );
    if (mounted && selection != null) {
      setState(() => lines.add(_TransferDraftLine(selection)));
    }
  }

  Future<void> submit() async {
    if (saving ||
        !widget.current() ||
        buyer == null ||
        lines.isEmpty ||
        !form.currentState!.validate())
      return;
    setState(() {
      saving = true;
      waiting = uncertain != null;
      error = null;
    });
    try {
      if (uncertain == null) {
        if (total < 0.005 || total > 1e12) {
          throw FormatException(
            t('Нийт дүнг шалгана уу.', 'Check the total amount.'),
          );
        }
        if (lines.any(
          (l) =>
              l.label.length > 512 ||
              _stockLot(l.row).contains(RegExp(r'[\r\n]')),
        )) {
          throw FormatException(
            t('Лотын мэдээллийг шалгана уу.', 'Check lot labels.'),
          );
        }
        if (!await widget.confirm(
              t('Шилжүүлэг үүсгэх үү?', 'Create transfer?'),
              [
                route,
                widget.options.buyers[buyer]!,
                for (final line in lines)
                  '${Product.fromApi(line.row).name} · ${_stockLot(line.row)} · ${_lotExpiry(line.row)} × ${line.quantity}',
                '₮${_money(total)}',
                t(
                  'Бэлтгэж, илгээсний дараа үлдэгдлээс хасагдана.',
                  'Stock moves only after you prepare and ship.',
                ),
              ].join('\n'),
            ) ||
            !mounted ||
            !widget.current())
          return;
        setState(() => waiting = true);
        final current = await _TransferChoices.load(
          widget.api,
          widget.branch,
          widget.mn,
        );
        if (!mounted || !widget.current()) return;
        if (current.route != widget.options.route ||
            current.buyers[buyer] != widget.options.buyers[buyer] ||
            lines.any((line) => !line.available(current.stock[line.id]))) {
          throw FormatException(
            t(
              'Салбар, харилцагч эсвэл үлдэгдэл өөрчлөгдсөн. Хаагаад дахин нээнэ үү.',
              'Branch, customer or stock changed. Close and reopen the form.',
            ),
          );
        }
        final day = loanDate(ulaanbaatarClock(DateTime.now()));
        uncertain = {
          'requestId': _loanRequestId(),
          'id': '',
          'invoiceNumber': '',
          'branchId': widget.branch,
          'companyId': buyer,
          'isVat': false,
          'isLoan': false,
          'invoiceDate': day,
          'dueDate': day,
          'tax': 0,
          'discount': 0,
          'total': double.parse(total.toStringAsFixed(2)),
          'items': [for (final line in lines) line.payload],
          'note': note.trim(),
        };
      }
      // An interrupted response can follow a successful commit. Retry only
      // the identical payload with the same server idempotency key.
      final data = (await widget.api.post('/order/', uncertain!))['data'];
      final number = data is StockRow
          ? _field(data, ['invoiceNumber', 'invoice_number'])
          : null;
      if (data is! StockRow ||
          data['id'] != uncertain!['requestId'] ||
          number == null) {
        throw const FormatException();
      }
      if (mounted) Navigator.pop(context, number);
    } catch (e) {
      if (!mounted) return;
      if (e is OyudentApiException &&
          [400, 401, 403, 409, 422].contains(e.status)) {
        uncertain = null;
        error = e.message;
      } else if (uncertain != null) {
        error = t(
          'Хариу тодорхойгүй. Ижил хүсэлтийг дахин илгээх эсвэл хааж жагсаалтаа шалгана уу.',
          'Result unconfirmed. Retry the same request or close to check the list.',
        );
      } else {
        error = e is FormatException
            ? e.message
            : t('Үлдэгдэл шалгаж чадсангүй.', 'Could not verify stock.');
      }
    } finally {
      if (mounted)
        setState(() {
          saving = false;
          waiting = false;
        });
    }
  }

  Widget fields(_TransferDraftLine line) => Column(
    key: ValueKey(line.id),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Divider(height: 24),
      Text(
        Product.fromApi(line.row).bothNames,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      Text(
        _optionDescription(Product.fromApi(line.row)),
        style: const TextStyle(color: muted, fontSize: 13),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 150,
            child: TextFormField(
              key: ValueKey('transfer-units-${line.id}'),
              enabled: !locked,
              initialValue: line.quantity,
              decoration: InputDecoration(
                labelText: '${t("Тоо", "Quantity")} / ${line.row['quantity']}',
              ),
              onChanged: (value) =>
                  setState(() => line.quantity = value.trim()),
              validator: (value) {
                final n = _amount1000(value);
                if (n == null ||
                    n <= 0 ||
                    _orderNumber(value) <= 0 ||
                    !line.available(line.row))
                  return t('Тоо шалгана уу.', 'Check quantity.');
                return null;
              },
            ),
          ),
          SizedBox(
            width: 160,
            child: TextFormField(
              key: ValueKey('transfer-price-${line.id}'),
              enabled: !locked,
              initialValue: line.price,
              decoration: InputDecoration(
                labelText: t('Нэгж үнэ (₮)', 'Unit price (₮)'),
              ),
              onChanged: (value) => setState(() => line.price = value.trim()),
              validator: (value) {
                final n = _amount1000(value);
                return n == null ||
                        n <= 0 ||
                        _orderNumber(value) <= 0 ||
                        n % 10 != 0
                    ? t('Үнэ шалгана уу.', 'Check price.')
                    : null;
              },
            ),
          ),
          Text('₮${_money(line.amount)}'),
          IconButton(
            tooltip: t('Хасах', 'Remove'),
            icon: const Icon(Icons.delete_outline),
            onPressed: locked ? null : () => setState(() => lines.remove(line)),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PopScope<String>(
    canPop: !saving,
    child: AlertDialog(
      title: Text(t('Шинэ шилжүүлэг', 'New transfer')),
      content: SizedBox(
        width: 610,
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  route,
                  style: const TextStyle(
                    color: ink,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
                const SizedBox(height: 10),
                _PosSelect<String>(
                  key: const ValueKey('transfer-buyer'),
                  expand: true,
                  icon: Icons.business_outlined,
                  value: buyer,
                  options: widget.options.buyers,
                  caption: buyer == null
                      ? t('Хүлээн авах харилцагч', 'Receiving customer')
                      : null,
                  onChanged: locked || widget.options.buyers.length == 1
                      ? null
                      : (v) => setState(() => buyer = v),
                ),
                for (final line in lines) fields(line),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('transfer-add'),
                  icon: const Icon(Icons.add),
                  label: Text(t('Бараа нэмэх', 'Add product')),
                  onPressed:
                      locked || lines.length == widget.options.stock.length
                      ? null
                      : add,
                ),
                const SizedBox(height: 10),
                TextField(
                  enabled: !locked,
                  maxLength: 512,
                  decoration: InputDecoration(
                    labelText: t('Тэмдэглэл', 'Note'),
                  ),
                  onChanged: (v) => note = v,
                ),
                Text(
                  '${t("Нийт", "Total")} · ₮${_money(total)}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: green,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (waiting) const LinearProgressIndicator(),
                if (error != null)
                  Text(error!, style: const TextStyle(color: errorInk)),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving
              ? null
              : () => Navigator.pop(context, uncertain == null ? null : ''),
          child: Text(t('Хаах', 'Close')),
        ),
        FilledButton(
          key: const ValueKey('transfer-submit'),
          onPressed: saving || lines.isEmpty || buyer == null ? null : submit,
          child: Text(
            uncertain != null
                ? t('Дахин илгээх', 'Retry')
                : t('Шалгах', 'Review'),
          ),
        ),
      ],
    ),
  );
}
