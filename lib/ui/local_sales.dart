part of '../main.dart';

File _posFile(String collection, List<String> key, {Directory? directory}) {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'];
  final root = Platform.isWindows
      ? env['LOCALAPPDATA']
      : Platform.isMacOS
      ? (home == null ? null : '$home/Library/Application Support')
      : env['XDG_DATA_HOME'] ?? (home == null ? null : '$home/.local/share');
  if (root == null)
    throw const FileSystemException('Хадгалах хавтас олдсонгүй');
  final name = base64Url.encode(utf8.encode(jsonEncode(key)));
  final storage = directory?.path ?? '$root/Oyudent POS';
  return File('$storage/$collection/$name.json');
}

void _writeLocal(File file, Map<String, dynamic>? data) {
  if (data == null) {
    if (file.existsSync()) file.deleteSync();
    return;
  }
  file.parent.createSync(recursive: true);
  final temp = File('${file.path}.$pid.tmp');
  temp.writeAsStringSync(jsonEncode(data), flush: true);
  temp.renameSync(file.path);
}

extension _SalesRecovery on _PosShellState {
  File? get _draftFile => activeDraftUser == null || selectedBranchId == null
      ? null
      : _posFile('drafts', [
          activeDraftUser!,
          selectedBranchId!,
        ], directory: widget.draftDirectory);

  void _saveDraft({bool strict = false}) {
    if (!draftReady || !mounted || !_hasSales) {
      if (strict) throw StateError('Ноорог хадгалахад бэлэн биш байна.');
      return;
    }
    try {
      final file = _draftFile;
      if (file == null) {
        if (strict)
          throw StateError('Ноорог хадгалахын тулд дахин нэвтэрнэ үү.');
        return;
      }
      _writeLocal(
        file,
        cart.isEmpty && printedOrder == null
            ? null
            : {
                'company': selectedApiCompanyId,
                'loanMonths': orderMonths,
                'loanStart': orderStart,
                'printedOrder': printedOrder,
                if (printedReceipt != null) 'printedReceipt': printedReceipt,
                'vatAccount': vatAccountController.text,
                'noVatAccount': noVatAccountController.text,
                'note': noteController.text,
                'vat': withVat,
                'invoiceDocument': invoiceDocument,
                'date': invoiceDate.toIso8601String(),
                'lines': [
                  for (final e in cart.entries)
                    {
                      'stock': _stockLineKey(products[e.key].apiStock),
                      'quantity': e.value,
                      'catalogPrice': products[e.key].price,
                      if (salePrices[e.key] case final prices?) ...{
                        'priceWithVat': prices.withVat,
                        'priceWithoutVat': prices.withoutVat,
                      },
                      'note': lineNotes[e.key],
                      if (lineDispatchFields[e.key]?.expiry != null)
                        'expiry': lineDispatchFields[e.key]!.expiry,
                      if (lineDispatchFields[e.key]?.lot != null)
                        'lotOverride': lineDispatchFields[e.key]!.lot,
                      'name': products[e.key].name,
                    },
                ],
              },
      );
    } catch (_) {
      if (strict) rethrow;
      _notice(context, 'Нооргийг төхөөрөмжид хадгалж чадсангүй.', failed: true);
    }
  }

  Future<void> _offerDraft() async {
    draftReady = false;
    recoveredDraft = false;
    printedOrder = null;
    printedReceipt = null;
    final branch = selectedBranchId;
    try {
      final file = _draftFile;
      if (file == null || !file.existsSync()) return;
      final data = jsonDecode(file.readAsStringSync()) as Map;
      final lines = data['lines'] as List;
      printedOrder = data['printedOrder'] as Map<String, dynamic>?;
      printedReceipt = data['printedReceipt'] as StockRow?;
      if (printedReceipt != null && printedOrder != null) {
        // A power failure between queue write and draft cleanup must not
        // print or enqueue another receipt with a new number.
        final committed = _queue(
          activeDraftUser!,
          branch!,
        ).enqueue(printedOrder!, printedReceipt!);
        _refreshLocalStock(committed);
        _writeLocal(file, null);
        printedOrder = null;
        printedReceipt = null;
        return;
      }
      final restore = printedOrder != null
          ? true
          : await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (ctx) => AlertDialog(
                title: const Text('Дуусаагүй борлуулалт'),
                content: Text('$currentWarehouse · ${lines.length} мөр'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Ноорог устгах'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Ноорог сэргээх'),
                  ),
                ],
              ),
            );
      if (!mounted || branch != selectedBranchId) return;
      if (restore == false) {
        _writeLocal(file, null);
        return;
      }
      if (restore != true) return;
      final changes = <String>[];
      final indices = <String, List<int>>{};
      for (var i = 0; i < products.length; i++) {
        final row = products[i].apiStock;
        if (_hasOrderIds(row)) (indices[_stockLineKey(row)] ??= []).add(i);
      }
      for (final line in lines.whereType<Map>()) {
        final hits = indices[line['stock']];
        final qty = line['quantity'];
        if (hits == null || hits.length != 1 || qty is! int || qty <= 0) {
          changes.add('${line['name']}: мөр олдсонгүй');
          continue;
        }
        final i = hits.single;
        final available = products[i].quantity.floor().clamp(0, qty).toInt();
        if (available != qty)
          changes.add('${products[i].name}: $qty → $available');
        if (available == 0) continue;
        cart[i] = available;
        if (line['catalogPrice'] == products[i].price) {
          final saved = _SalePrices.fromDraft(line);
          if (saved != null) salePrices[i] = saved;
        } else {
          changes.add('${products[i].name}: шинэ үнэ ${products[i].price} ₮');
        }
        final expiry = _normalizedExpiry(line['expiry']?.toString() ?? '');
        final lot = line['lotOverride'] as String?;
        if (expiry != null || lot != null)
          lineDispatchFields[i] = (lot: lot, expiry: expiry);
        lineNotes[i] = line['note']?.toString() ?? '';
      }
      final buyer = data['company'];
      selectedApiCompanyId =
          apiCompanies.any((r) => r['id'].toString() == buyer) ? buyer : null;
      vatAccountController.text =
          data['vatAccount']?.toString() ?? vatAccountController.text;
      noVatAccountController.text =
          data['noVatAccount']?.toString() ?? noVatAccountController.text;
      withVat = data['vat'] == true;
      orderMonths = _asInt(data['loanMonths']);
      orderStart = data['loanStart']?.toString() ?? '';
      invoiceDocument = data['invoiceDocument'] == true;
      invoiceDate = DateTime.tryParse('${data['date']}') ?? DateTime.now();
      noteController.text = data['note']?.toString() ?? '';
      recoveredDraft = true;
      if (changes.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Нооргийн өөрчлөлт'),
            content: SingleChildScrollView(child: Text(changes.join('\n'))),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Хаах'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted)
        _notice(context, 'Ноорог сэргээж чадсангүй: $e', failed: true);
    } finally {
      if (mounted && branch == selectedBranchId)
        _updateRegister(() => draftReady = true);
    }
  }

  Future<void> _scanSale(String input) async {
    final code = input.trim();
    if (!mounted ||
        _scanning ||
        !_hasSales ||
        code.isEmpty ||
        page != _PosPage.sales ||
        apiBusy ||
        checkoutBusy ||
        printedOrder != null)
      return;
    _searchDebounce?.cancel();
    final branch = selectedBranchId;
    final stock = products;
    _scanning = true;
    try {
      final indices = _saleIndex.matchBarcode(code);
      if (indices == null) {
        if (_previewScan(code)) {
          _resetSaleSearch();
          await _showScanText(context, code, mn: _mongolian);
          return;
        }
        searchController.text = code;
        _applySearch(code);
        _notice(
          context,
          _t(
            'Код уншигдлаа. Баркод олдсонгүй: $code',
            'Code read. No matching product for $code',
          ),
        );
        searchController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: searchController.text.length,
        );
        return;
      }
      _resetSaleSearch();
      final available = [
        for (final i in indices)
          if (_hasOrderIds(stock[i].apiStock) &&
              stock[i].quantity >= (cart[i] ?? 0) + 1)
            i,
      ];
      if (available.isEmpty) {
        _notice(context, 'Энэ баркодын борлуулах үлдэгдэл хүрэлцэхгүй.');
        return;
      }
      // A lot and a barcode can coincide. Never silently substitute the
      // last available lot for a sold-out label of a different item.
      final ambiguousLabel =
          indices.length > 1 &&
          indices.any(
            (i) =>
                stock[i].barcode != code && stock[i].labelCodes.contains(code),
          );
      final selected = available.length == 1 && !ambiguousLabel
          ? available.single
          : await showDialog<int>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Баркодын бараа сонгох'),
                content: SizedBox(
                  width: 480,
                  height: math.min(360.0, available.length * 88.0),
                  child: ListView.builder(
                    itemCount: available.length,
                    itemBuilder: (_, i) {
                      final p = stock[available[i]];
                      return ListTile(
                        title: Text(p.name),
                        subtitle: Text(
                          [
                                p.secondName,
                                _optionDescription(p),
                                'Үлдэгдэл: ${p.quantity}',
                              ]
                              .whereType<String>()
                              .where((s) => s.isNotEmpty)
                              .join(' · '),
                        ),
                        onTap: () => Navigator.pop(ctx, available[i]),
                      );
                    },
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Болих'),
                  ),
                ],
              ),
            );
      if (!mounted ||
          selected == null ||
          page != _PosPage.sales ||
          selectedBranchId != branch ||
          !identical(stock, products) ||
          apiBusy ||
          checkoutBusy ||
          printedOrder != null)
        return;
      if (stock[selected].quantity < (cart[selected] ?? 0) + 1) return;
      _addToCart(selected);
      _highlightScan(selected);
    } catch (error, stack) {
      debugPrint('Barcode scan failed: $error\n$stack');
      if (mounted)
        _notice(
          context,
          'Баркод уншиж чадсангүй. Сагсаа шалгана уу.',
          failed: true,
        );
    } finally {
      _scanning = false;
      if (mounted &&
          page == _PosPage.sales &&
          scanFocus.context != null &&
          ModalRoute.of(context)?.isCurrent == true)
        scanFocus.requestFocus();
    }
  }
}
