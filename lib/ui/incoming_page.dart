part of '../main.dart';

extension _IncomingHistory on _PosShellState {
  void _resetIncoming({bool session = false}) {
    _incomingGeneration++;
    _incomingBusy = false;
    _incoming = null;
    _incomingError = null;
    if (session) {
      _incomingGranted.clear();
      _incomingDenied.clear();
    }
  }

  bool get _canReadIncomingCache {
    final id = selectedBranchId;
    if (id == null || _incomingDenied.contains(id)) return false;
    if (localSession) {
      final grant = widget.offlineGrant!;
      return grant.includeIncoming &&
          grant.branches.contains(id) &&
          _sessionValid;
    }
    return _incomingGranted.contains(id) ||
        access?.can('GET_API_V1_IN_INVOICE_LIST') == true;
  }

  // Keep sign-in fast. Read the register on first visit, explicit stock
  // download and end-of-day sync. Incoming documents are always read-only.
  Future<void> _refreshKnownIncoming() async {
    if (page == _PosPage.incoming ||
        _incoming != null ||
        (widget.verifiedProfile && _canReadIncomingCache)) {
      await _loadIncoming();
    }
  }

  Future<void> _loadIncoming({bool refreshStock = false}) async {
    final account = activeDraftUser, branch = selectedBranchId;
    if (account == null || branch == null || !_sessionValid) return;
    if (refreshStock && !_offline && printedOrder == null) {
      // Reuse the cart-safe stock download. This also refreshes headers
      // after the matching warehouse snapshot has been installed.
      final previous = _incomingGeneration;
      await _downloadSales();
      if (!mounted ||
          previous != _incomingGeneration ||
          activeDraftUser != account ||
          selectedBranchId != branch)
        return;
    }
    final scope = ++_incomingGeneration;
    final offline = _offline;
    final client = _sessionApi;
    bool active() =>
        mounted &&
        scope == _incomingGeneration &&
        account == activeDraftUser &&
        branch == selectedBranchId &&
        identical(client, _sessionApi) &&
        offline == _offline &&
        _sessionValid;
    _updateRegister(() {
      _incomingBusy = true;
      _incomingError = null;
    });
    try {
      final store = IncomingInvoices(
        _posFile('incoming-invoices', [
          account,
          branch,
        ], directory: widget.draftDirectory),
        account,
        branch,
      );
      if (_incoming == null && _canReadIncomingCache) {
        try {
          final saved = await store.read();
          if (!active()) return;
          if (saved != null) _updateRegister(() => _incoming = saved);
        } catch (_) {
          if (offline) rethrow;
        }
      }
      if (!active()) return;
      if (offline || client == null) {
        if (_incoming == null) {
          _incomingError = _t(
            'Энэ салбарын орлогын падааныг онлайнаар татна уу.',
            'Download incoming invoices for this branch while online.',
          );
        }
        return;
      }
      final next = await store.refresh(client, active: active);
      if (!active() || next == null) return;
      _incomingGranted.add(branch);
      _incomingDenied.remove(branch);
      _incoming = next;
    } catch (e) {
      if (!active()) return;
      if (e is OyudentApiException && (e.status == 401 || e.status == 403)) {
        _incoming = null;
        _incomingGranted.remove(branch);
        _incomingDenied.add(branch);
        _incomingError = _t(
          'Орлогын падаан харах эрх болон нэвтрэлтийг шалгана уу.',
          'Check your sign-in and permission to view incoming invoices.',
        );
      } else {
        _incomingError = _incoming == null
            ? _t(
                'Орлогын падааныг татаж чадсангүй. Дахин оролдоно уу.',
                'Could not load incoming invoices. Please try again.',
              )
            : _t(
                'Шинэчилж чадсангүй. Хадгалсан жагсаалтыг харуулж байна.',
                'Refresh failed. Showing the last saved list.',
              );
      }
    } finally {
      if (mounted && scope == _incomingGeneration) {
        _updateRegister(() => _incomingBusy = false);
      }
    }
  }
}

// Header quantities are amounts at receipt. Balances below come only from
// the unadjusted stock download, joined by inbound ID in this branch.
// A supplier lot can also be below zero without being a NEG-STOCK invoice.
class _IncomingEntry {
  _IncomingEntry(this.header, this.stock);
  final IncomingInvoice header;
  final List<StockRow> stock;
  String get number => header.number.isEmpty ? header.id : header.number;
  String get date =>
      header.date.isEmpty ? '—' : header.date.split(RegExp('[T ]')).first;
  late final String description = header.summary.isNotEmpty
      ? header.summary
      : stock
            .map(_stockName)
            .where((s) => s.isNotEmpty)
            .toSet()
            .take(4)
            .join(' · ');
  late final String locations = header.warehouses.isNotEmpty
      ? header.warehouses
      : stock
            .map((r) => _field(r, ['warehouse_name']) ?? '')
            .where((s) => s.isNotEmpty)
            .toSet()
            .join(' · ');
  static String _stockName(StockRow row) =>
      _field(row, [
        'product_display_name',
        'product_mn_name',
        'product_name',
        'name',
      ]) ??
      '';
  static num? balance(StockRow row) {
    final value = num.tryParse('${row['quantity']}');
    return value != null && value.isFinite ? value : null;
  }

  late final int belowZero = stock.where((r) => (balance(r) ?? 0) < 0).length;
  late final String search = [
    number,
    description,
    locations,
    date,
    for (final row in stock) ...[
      _stockName(row),
      row['sku'],
      row['barcode'],
      row['color_name'],
      row['size_name'],
      _stockLot(row),
    ],
  ].whereType<String>().join(' ').toLowerCase();
}

class _IncomingPage extends StatefulWidget {
  const _IncomingPage({
    super.key,
    required this.data,
    required this.stock,
    required this.branchName,
    required this.mongolian,
    required this.offline,
    required this.busy,
    required this.error,
    required this.refresh,
  });
  final IncomingSnapshot? data;
  final _SaleSnapshot? stock;
  final String branchName;
  final bool mongolian, offline, busy;
  final String? error;
  final VoidCallback refresh;
  @override
  State<_IncomingPage> createState() => _IncomingPageState();
}

class _IncomingPageState extends State<_IncomingPage> {
  final query = TextEditingController();
  final scroll = ScrollController();
  void updateFilter(VoidCallback change) {
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(change);
  }

  bool negative = false;
  bool shortageOnly = false;
  final supplier = <_IncomingEntry>[], internal = <_IncomingEntry>[];

  String t(String mn, String en) => widget.mongolian ? mn : en;
  String stamp(DateTime time) {
    final local = time.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${pad(local.month)}-${pad(local.day)}  ${pad(local.hour)}:${pad(local.minute)}';
  }

  void index() {
    supplier.clear();
    internal.clear();
    final data = widget.data, snapshot = widget.stock;
    if (data == null || snapshot == null) return;
    final byId = <String, List<StockRow>>{};
    for (final row in snapshot.stock) {
      final id = _orderInvoiceId(row)?.toString().trim().toLowerCase();
      if (id == null ||
          id.isEmpty ||
          (row['branch_id'] != null &&
              row['branch_id'].toString() != snapshot.branch))
        continue;
      (byId[id] ??= []).add(row);
    }
    for (final invoice in data.invoices) {
      if (invoice.branch != snapshot.branch) continue;
      (invoice.isNegative ? internal : supplier).add(
        _IncomingEntry(invoice, byId[invoice.id] ?? const []),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    index();
  }

  @override
  void didUpdateWidget(_IncomingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data || oldWidget.stock != widget.stock)
      index();
  }

  @override
  void dispose() {
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  void select(bool next) {
    if (negative == next) return;
    updateFilter(() {
      negative = next;
      shortageOnly = false;
      query.clear();
    });
  }

  String balanceLabel(_IncomingEntry entry) {
    if (entry.stock.isEmpty) return '—';
    if (entry.stock.length == 1) {
      final qty = _IncomingEntry.balance(entry.stock.first);
      return qty == null ? '—' : _stockText(qty);
    }
    if (entry.belowZero > 0) {
      return t(
        '${entry.belowZero} мөр хасахтай',
        '${entry.belowZero} below zero',
      );
    }
    return t('${entry.stock.length} мөр', '${entry.stock.length} lines');
  }

  void details(_IncomingEntry entry) {
    final header = entry.header;
    final stock = widget.stock!;
    final warehouse =
        SalesWarehouse.forBranch(stock.selected)?.label ?? widget.branchName;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.all(18),
        title: Text(
          header.isNegative
              ? t('Сөрөг үлдэгдэл', 'Negative stock')
              : t('Нийлүүлэгчийн падаан', 'Supplier invoice'),
        ),
        content: SizedBox(
          width: 580,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: entry.stock.length + 1,
            itemBuilder: (_, i) {
              if (i == 0)
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      entry.number,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        entry.date,
                        widget.branchName,
                        entry.locations,
                      ].where((e) => e.isNotEmpty).join('  ·  '),
                    ),
                    if (entry.description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(entry.description),
                      ),
                    if (header.quantity != null && !header.isNegative)
                      Text(
                        t(
                          'Падааны тоо хэмжээ · ${_stockText(header.quantity!)}',
                          'Invoice quantity · ${_stockText(header.quantity!)}',
                        ),
                      ),
                    const Divider(height: 26),
                    Text(
                      t(
                        'Агуулахын үлдэгдэл · $warehouse',
                        'Warehouse balance · $warehouse',
                      ),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      t(
                        'Серверээс татсан · ${stamp(stock.downloaded)}',
                        'Server snapshot · ${stamp(stock.downloaded)}',
                      ),
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                    if (entry.stock.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          t(
                            'Энэ агуулахын татсан мэдээлэлд падаантай таарах мөр алга.',
                            'No matching line in the stock downloaded for this warehouse.',
                          ),
                        ),
                      ),
                  ],
                );
              final row = entry.stock[i - 1];
              final qty = _IncomingEntry.balance(row);
              final lot = _stockLot(row);
              final code = _field(row, ['sku', 'barcode']);
              final info =
                  [
                        code,
                        row['color_name'],
                        row['size_name'],
                        row['warehouse_name'],
                        if (lot.isNotEmpty) t('Лот $lot', 'Lot $lot'),
                      ]
                      .whereType<String>()
                      .where((s) => s.trim().isNotEmpty)
                      .join(' · ');
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_IncomingEntry._stockName(row)),
                subtitle: info.isEmpty ? null : Text(info),
                trailing: Text(
                  qty == null ? '—' : _stockText(qty),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: (qty ?? 0) < 0 ? errorInk : ink,
                    fontFeatures: _figures,
                  ),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Хаах', 'Close')),
          ),
        ],
      ),
    );
  }

  Widget tab(bool isNegative, String name, int count) {
    final active = negative == isNegative;
    final tint = isNegative ? warningInk : green;
    return ChoiceChip(
      key: ValueKey(isNegative ? 'negative-invoices' : 'supplier-invoices'),
      selected: active,
      showCheckmark: false,
      selectedColor: isNegative ? warningSurface : activeSurface,
      side: BorderSide(color: active ? tint.withValues(alpha: .45) : lineColor),
      avatar: Icon(
        isNegative ? Icons.inventory_2_outlined : Icons.local_shipping_outlined,
        color: active ? tint : muted,
        size: 17,
      ),
      label: Text(
        '$name · $count',
        style: TextStyle(
          color: active ? tint : muted,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      onSelected: (_) => select(isNegative),
    );
  }

  Widget item(_IncomingEntry entry, bool narrow) {
    final isBelow = entry.belowZero > 0;
    final detail = [
      entry.date,
      entry.locations,
      if (narrow) entry.description,
    ].where((s) => s.isNotEmpty).join('  ·  ');
    final info = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry.number,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: ink,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          detail,
          maxLines: narrow ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: muted),
        ),
      ],
    );
    final count = entry.header.lineCount;
    return Material(
      key: ValueKey('incoming-${entry.header.id}'),
      color: panelColor,
      child: InkWell(
        onTap: () => details(entry),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: lineColor)),
          ),
          child: Row(
            children: [
              Expanded(flex: 5, child: info),
              if (!narrow)
                Expanded(
                  flex: 4,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      entry.description.isNotEmpty
                          ? entry.description
                          : count == null
                          ? '—'
                          : t('$count мөр', '$count lines'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
              const SizedBox(width: 6),
              Container(
                constraints: BoxConstraints(maxWidth: narrow ? 108 : 146),
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 9),
                decoration: BoxDecoration(
                  color: isBelow ? errorSurface : inputSurface,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  balanceLabel(entry),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isBelow ? errorInk : ink,
                    fontSize: 13,
                    fontFeatures: _figures,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              const Icon(Icons.chevron_right, color: muted, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final terms = _searchTerms(query.text);
    final source = negative ? internal : supplier;
    final rows = terms.isEmpty && !shortageOnly
        ? source
        : source
              .where(
                (e) =>
                    (!shortageOnly || e.belowZero > 0) &&
                    terms.every(e.search.contains),
              )
              .toList();
    final place = widget.stock == null
        ? null
        : SalesWarehouse.forBranch(widget.stock!.selected)?.label;
    final title = t('Орлогын падаан', 'Incoming invoices');
    final subtitle = [
      widget.branchName,
      if (widget.offline) t('Офлайн', 'Offline'),
      if (data != null) stamp(data.downloaded),
    ].join('  ·  ');
    return LayoutBuilder(
      builder: (ctx, bounds) {
        final narrow = bounds.maxWidth < 700;
        final spacing = narrow ? 12.0 : 20.0;
        return Column(
          children: [
            _TopBar(
              title: title,
              subtitle: subtitle,
              trailing: widget.offline
                  ? null
                  : OutlinedButton.icon(
                      key: const ValueKey('incoming-refresh'),
                      onPressed: widget.busy ? null : widget.refresh,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(t('Серверээс авах', 'Get from backend')),
                    ),
            ),
            if (widget.busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(spacing, 14, spacing, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 9,
                            runSpacing: 4,
                            children: [
                              tab(
                                false,
                                t('Нийлүүлэгчийн падаан', 'Supplier invoices'),
                                supplier.length,
                              ),
                              tab(
                                true,
                                t('Сөрөг үлдэгдэл', 'Negative stock'),
                                internal.length,
                              ),
                            ],
                          ),
                          if (negative || widget.error != null)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(top: 10),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 13,
                                vertical: 11,
                              ),
                              decoration: BoxDecoration(
                                color: warningSurface,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                widget.error ??
                                    t(
                                      'NEG-STOCK нь анхны орлогоос өмнө захиалга хадгалахад үүсдэг дотоод падаан. Үлдэгдэл нь тэг байж болно.',
                                      'NEG-STOCK is an internal invoice created when an order precedes the first receipt. Its balance can be zero.',
                                    ),
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: warningInk,
                                ),
                              ),
                            ),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: spacing),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('incoming-search'),
                              controller: query,
                              onChanged: (_) => updateFilter(() {}),
                              decoration: InputDecoration(
                                hintText: t(
                                  'Падаан, бараа, баркод, лот',
                                  'Invoice, product, barcode or lot',
                                ),
                                filled: true,
                                fillColor: panelColor,
                                prefixIcon: const Icon(Icons.search, size: 20),
                                suffixIcon: query.text.isEmpty
                                    ? null
                                    : IconButton(
                                        icon: const Icon(Icons.close, size: 18),
                                        onPressed: () =>
                                            updateFilter(query.clear),
                                      ),
                              ),
                            ),
                          ),
                          if (negative) ...[
                            const SizedBox(width: 8),
                            FilterChip(
                              label: Text(
                                narrow
                                    ? '< 0'
                                    : t('Зөвхөн хасахтай', 'Below zero only'),
                              ),
                              selected: shortageOnly,
                              onSelected: (v) =>
                                  updateFilter(() => shortageOnly = v),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        spacing + 4,
                        18,
                        spacing + 4,
                        8,
                      ),
                      child: Row(
                        children: [
                          Text(
                            t(
                              '${rows.length} падаан',
                              '${rows.length} invoices',
                            ),
                            style: const TextStyle(
                              color: muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              [
                                if (place != null) place,
                                t('Серверийн үлдэгдэл', 'Server balance'),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (rows.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            widget.busy
                                ? t('Уншиж байна…', 'Loading…')
                                : widget.error != null && data == null
                                ? ''
                                : terms.isNotEmpty || shortageOnly
                                ? t(
                                    'Тохирох падаан олдсонгүй.',
                                    'No matching invoices.',
                                  )
                                : negative
                                ? t(
                                    'Энэ салбарт NEG-STOCK падаан алга.',
                                    'No NEG-STOCK invoices in this branch.',
                                  )
                                : t(
                                    'Нийлүүлэгчийн падаан алга.',
                                    'No supplier invoices.',
                                  ),
                            style: const TextStyle(color: muted),
                          ),
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(spacing, 0, spacing, 16),
                    sliver: SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, index) => item(rows[index], narrow),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
