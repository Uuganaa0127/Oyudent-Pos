part of '../main.dart';

/// Stock movements involving the current branch.
class BranchTransfersPage extends StatefulWidget {
  const BranchTransfersPage({
    super.key,
    required this.api,
    required this.accountId,
    required this.branchId,
    required this.branches,
    this.companies = const [],
    this.operatorName = '',
    this.mongolian = true,
    this.directory,
  });
  final OyudentApi? api;
  final String? accountId, branchId;
  final String operatorName;
  final List<StockRow> branches, companies;
  final Directory? directory;
  final bool mongolian;

  @override
  State<BranchTransfersPage> createState() => _BranchTransfersPageState();
}

class _BranchTransfersPageState extends State<BranchTransfersPage> {
  final search = TextEditingController();
  List<_BranchMove> docs = [];
  final pending = <String>{}, failed = <String>{};
  // Reused when the same receipt is sent again after a lost reply.
  final receiptIds = <String, String>{};
  int revision = 0;
  bool loading = false, saved = false, denied = false;
  bool busy = false;
  void repaint() => setState(() {});
  DateTime? updated;
  String query = '', direction = '', status = '', expanded = '';
  String? problem;

  String t(String mn, String en) => widget.mongolian ? mn : en;
  String label(String code) => widget.mongolian
      ? code == 'ORDER_STATUS_SHIPPING'
            ? 'Замд яваа'
            : _ZarlagaInvoicePageState.labels[code] ?? 'Тодорхойгүй'
      : const {
              'ORDER_STATUS_PENDING': 'Pending',
              'ORDER_STATUS_PROCESSING': 'Preparing',
              'ORDER_STATUS_SHIPPING': 'In transit',
              'ORDER_STATUS_DELIVERED': 'Delivered',
              'ORDER_STATUS_RETURNED': 'Returned',
              'ORDER_STATUS_CANCELLED': 'Cancelled',
              'ORDER_STATUS_FAILED_DELIVERY': 'Delivery failed',
            }[code] ??
            'Unknown';

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void didUpdateWidget(BranchTransfersPage old) {
    super.didUpdateWidget(old);
    if (widget.accountId != old.accountId ||
        widget.branchId != old.branchId ||
        widget.api?.token != old.api?.token ||
        widget.directory?.path != old.directory?.path) {
      search.clear();
      query = direction = status = '';
      reload();
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  File? get file {
    final account = widget.accountId, branch = widget.branchId;
    if (account == null || account.isEmpty || branch == null || branch.isEmpty)
      return null;
    return _posFile('branch-transfers', [
      account,
      branch,
    ], directory: widget.directory);
  }

  void save() {
    final target = file;
    if (target == null) return;
    try {
      _writeLocal(target, {
        'owner': widget.accountId,
        'branch': widget.branchId,
        'time': updated?.toIso8601String(),
        'transfers': docs,
      });
    } on FileSystemException {
      problem = t(
        'Офлайн хуулбарыг хадгалж чадсангүй.',
        'Could not save offline copy.',
      );
    }
  }

  void restore(String branch) {
    final target = file;
    if (target == null || !target.existsSync()) return;
    final data = jsonDecode(target.readAsStringSync());
    if (data is! StockRow ||
        data['owner'] != widget.accountId ||
        data['branch'] != branch)
      return;
    final rows = _asMapList(data['transfers'], requiredList: true);
    final stored = <_BranchMove>[];
    for (final row in rows) {
      if (row['branch_id'] != branch && row['to_branch_id'] != branch ||
          row['branch_id'] == row['to_branch_id'] ||
          const [
            'id',
            'branch_id',
            'to_branch_id',
            'status_code',
            'invoice_number',
          ].any((k) => row[k] is! String)) {
        throw const FormatException();
      }
      stored.add(
        _BranchMove(row, _asMapList(row.remove('items'), requiredList: true)),
      );
    }
    docs = stored;
    saved = true;
    updated = DateTime.tryParse('${data['time']}');
  }

  void hideRestricted() {
    revision++;
    denied = true;
    docs = [];
    pending.clear();
    loading = saved = false;
    updated = null;
    problem = t(
      'Шилжүүлэг харах эрхээ шалгана уу.',
      'Check your transfer access.',
    );
    try {
      final target = file;
      if (target != null) _writeLocal(target, null);
    } on FileSystemException {
      problem = t(
        'Эрх хүрэлцэхгүй. Хадгалсан хуулбарыг устгаж чадсангүй.',
        'Access denied. Could not remove the saved copy.',
      );
    }
  }

  Future<void> reload() async {
    final scope = ++revision;
    final branch = widget.branchId, api = widget.api;
    expanded = '';
    loading = api != null;
    saved = false;
    problem = null;
    updated = null;
    docs = [];
    pending.clear();
    failed.clear();
    if (branch == null ||
        branch.isEmpty ||
        !widget.branches.any((b) => '${b['id']}' == branch)) {
      problem = t('Салбараа сонгоно уу.', 'Choose a branch.');
      loading = false;
      return;
    }
    try {
      if (!denied) restore(branch);
    } on Exception {
      problem = t(
        'Хадгалсан хуулбарыг дахин татна уу.',
        'Download the saved copy again.',
      );
    }
    restoreJournal();
    if (api == null) return;
    setState(() {});
    try {
      final response = await api.get(_orderListPath(null));
      if (!mounted || revision != scope) return;
      final next = _matchingTransfers(
        _asMapList(response, requiredList: true),
        branch,
        widget.branches,
        widget.companies,
      );
      await _readTransferLines(api, next);
      if (!mounted || revision != scope) return;
      final prior = {for (final d in docs) d.id: d};
      for (final doc in next) {
        doc.retainIssuedLots(prior[doc.id]);
        doc.recordStatus(prior[doc.id]);
      }
      expanded = '';
      docs = next;
      denied = saved = false;
      updated = DateTime.now();
      problem = null;
      restoreJournal();
      save();
    } catch (e) {
      if (!mounted || revision != scope) return;
      if (e is OyudentApiException && (e.status == 401 || e.status == 403)) {
        hideRestricted();
      } else {
        problem = t(
          'Шилжүүлэг татаж чадсангүй. Холболтоо шалгана уу.',
          'Transfers could not be refreshed. Check your connection.',
        );
      }
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> toggle(_BranchMove doc) async {
    setState(() => expanded = expanded == doc.id ? '' : doc.id);
    final api = widget.api;
    if (api == null ||
        saved ||
        loading ||
        expanded.isEmpty ||
        (doc.items.isNotEmpty && !doc.shipped) ||
        !pending.add(doc.id))
      return;
    final scope = revision;
    failed.remove(doc.id);
    try {
      var items = doc.items;
      if (items.isEmpty || doc.state.isNotEmpty) {
        final details = await api.orderDetails(doc.id);
        if (!mounted || scope != revision) return;
        if ('${details['id']}' != doc.id ||
            '${details['branch_id']}' != doc.source) {
          throw const FormatException();
        }
        if (items.isEmpty)
          items = _asMapList(
            details['items'],
            requiredList: true,
          ).map(_transferLine).toList();
        if (doc.state.isNotEmpty) keepTransfer(doc, details['transfer']);
      }
      if (doc.shipped && items.any((i) => _issuedKey(i) != null)) {
        final posted = doc.state.isEmpty
            ? _postedTransfer(api, doc)
            : Future<StockRow?>.value();
        items = await _loadIssuedLots(
          api,
          orderId: doc.id,
          branchId: doc.source,
          items: items,
          onMovements: (rows) => doc.header['movements'] = rows,
        );
        final receipt = await posted;
        if (!mounted || scope != revision) return;
        if (receipt != null) {
          doc.header['receipt'] = receipt;
          doc.header['checkedAt'] = DateTime.now().toIso8601String();
        }
      }
      if (!mounted || scope != revision) return;
      doc.items = items;
      save();
    } catch (e) {
      if (!mounted || scope != revision) return;
      if (e is OyudentApiException && (e.status == 401 || e.status == 403)) {
        hideRestricted();
      } else {
        failed.add(doc.id);
      }
    }
    if (mounted) setState(() => pending.remove(doc.id));
  }

  @override
  Widget build(BuildContext context) {
    final branch = widget.branchId;
    final out = docs.where((d) => d.source == branch).length;
    final rows = docs
        .where(
          (d) =>
              (direction.isEmpty ||
                  (direction == 'out'
                      ? d.source == branch
                      : d.target == branch)) &&
              (status.isEmpty ||
                  d.status == status ||
                  status == 'overdue' && d.overdue) &&
              d.includes(query),
        )
        .toList();
    final compact = MediaQuery.sizeOf(context).width < 640;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.all(compact ? 12 : 20),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('Салбарын шилжүүлэг', 'Branch transfers'),
                        style: const TextStyle(
                          color: ink,
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (canCreateTransfer)
                      FilledButton.icon(
                        key: const ValueKey('transfer-create'),
                        onPressed: busy ? null : createTransfer,
                        icon: const Icon(Icons.add, size: 19),
                        label: Text(
                          compact
                              ? t('Шинэ', 'New')
                              : t('Шинэ шилжүүлэг', 'New transfer'),
                        ),
                      ),
                    if (widget.api != null)
                      IconButton(
                        key: const ValueKey('transfers-refresh'),
                        onPressed: loading || busy ? null : reload,
                        tooltip: t('Серверээс авах', 'Refresh'),
                        icon: const Icon(Icons.refresh, color: green),
                      ),
                  ],
                ),
                if (updated != null)
                  Text(
                    '${saved ? t("Хадгалсан", "Saved") : t("Шинэчилсэн", "Updated")} · ${_displayApiDate(updated)}',
                    style: TextStyle(
                      color: saved ? warningInk : muted,
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (key, text, n) in [
                      ('', t('Бүгд', 'All'), docs.length),
                      ('out', t('Гарах', 'Outgoing'), out),
                      ('in', t('Ирэх', 'Incoming'), docs.length - out),
                    ])
                      ChoiceChip(
                        key: ValueKey('transfers-$key'),
                        selectedColor: _rail,
                        showCheckmark: false,
                        side: BorderSide(
                          color: direction == key ? _rail : lineColor,
                        ),
                        label: Text(
                          '$text · $n',
                          style: TextStyle(
                            fontFamily: 'Segoe UI',
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: direction == key ? Colors.white : muted,
                          ),
                        ),
                        selected: direction == key,
                        onSelected: (_) => setState(() => direction = key),
                      ),
                    _PosSelect<String>(
                      key: const ValueKey('transfers-status'),
                      icon: Icons.local_shipping_outlined,
                      value: status,
                      highlight: status.isNotEmpty,
                      onChanged: (v) => setState(() => status = v),
                      options: {
                        '': t('Бүх төлөв', 'All statuses'),
                        'overdue': t('Хугацаа хэтэрсэн', 'Overdue'),
                        for (final s in _ZarlagaInvoicePageState.labels.keys)
                          s: label(s),
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('transfers-search'),
                  controller: search,
                  onChanged: (v) =>
                      setState(() => query = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search),
                    hintText: t(
                      'Падаан, салбар, бараа, лот дугаар',
                      'Invoice, branch, product, lot',
                    ),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              search.clear();
                              setState(() => query = '');
                            },
                          ),
                  ),
                ),
                if (loading) const LinearProgressIndicator(minHeight: 2),
                if (problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      problem!,
                      style: const TextStyle(color: warningInk),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (rows.isEmpty && !loading && problem == null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                widget.api == null && !saved
                    ? t(
                        'Онлайн үед шилжүүлгээ нээж хадгална уу.',
                        'Open transfers online to save them.',
                      )
                    : t('Тохирох шилжүүлэг алга.', 'No matching transfers.'),
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) => card(rows[i]),
          ),
        ),
      ],
    );
  }

  Widget card(_BranchMove doc) {
    final open = expanded == doc.id;
    final outgoing = doc.source == widget.branchId;
    final style = _dispatchStyle(doc.status);
    final items = doc.items;
    final preview =
        items
            .where(
              (line) => line.values.join(' ').toLowerCase().contains(query),
            )
            .firstOrNull ??
        items.firstOrNull;
    final custom = doc.header['status_name']?.toString() ?? '';
    final statusLabel =
        _ZarlagaInvoicePageState.labels.containsKey(doc.status) ||
            custom.isEmpty
        ? label(doc.status)
        : custom;
    final status = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: .085),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          Icon(style.icon, size: 16, color: style.color),
          Text(
            statusLabel,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: style.color,
            ),
          ),
        ],
      ),
    );
    final notices = Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (doc.overdue)
          Text(
            '${t("Хугацаа хэтэрсэн", "Overdue")} · ${_displayApiDate(doc.deadline).split(" ").first}',
            style: const TextStyle(
              color: errorInk,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        if (doc.hasIssue)
          Text(
            t('Зөрүүтэй', 'Discrepancy'),
            style: const TextStyle(
              color: errorInk,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        if (doc.checked)
          Text(
            doc.state.isEmpty
                ? t(
                    'Хүлээн авсан · Энэ компьютер',
                    'Receipt confirmed · This PC',
                  )
                : t('Бүрэн хүлээн авсан', 'Received in full'),
            style: const TextStyle(color: _checkoutGreen, fontSize: 13),
          ),
      ],
    );
    final directionMark = Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: outgoing ? activeSurface : _checkoutLight,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(
        outgoing ? Icons.north_east_rounded : Icons.south_west_rounded,
        size: 19,
        color: outgoing ? green : _checkoutGreen,
      ),
    );
    final route = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          doc.route,
          style: const TextStyle(
            color: ink,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 12,
          runSpacing: 2,
          children: [
            Text(
              doc.number,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: ink,
              ),
            ),
            Text(
              _displayApiDate(doc.header['invoice_date']),
              style: const TextStyle(color: muted, fontSize: 13),
            ),
          ],
        ),
      ],
    );
    final expand = AnimatedRotation(
      turns: open ? 0.5 : 0,
      duration: const Duration(milliseconds: 160),
      child: const Icon(Icons.keyboard_arrow_down_rounded, color: muted),
    );
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: open ? green : lineColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('transfer-${doc.id}'),
          onTap: busy ? null : () => toggle(doc),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    directionMark,
                    const SizedBox(width: 12),
                    Expanded(flex: 4, child: route),
                    if (wide && !open && preview != null) ...[
                      const SizedBox(width: 18),
                      Expanded(
                        flex: 5,
                        child: line(preview, extra: items.length - 1),
                      ),
                    ],
                    if (wide) ...[
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            status,
                            if (notices.children.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              notices,
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(width: 10),
                    expand,
                  ],
                ),
                if (!wide) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      status,
                      if (notices.children.isNotEmpty) notices,
                    ],
                  ),
                ],
                if (open || !wide) const Divider(height: 18),
                if (open && pending.contains(doc.id))
                  const LinearProgressIndicator(minHeight: 2),
                if (open && failed.contains(doc.id))
                  Text(
                    t(
                      'Барааны мэдээллийг татаж чадсангүй.',
                      'Could not load products.',
                    ),
                  ),
                if (!wide && !open && preview != null)
                  line(preview, extra: items.length - 1),
                if (open)
                  for (final item in items) line(item),
                if (items.isEmpty &&
                    !pending.contains(doc.id) &&
                    !failed.contains(doc.id))
                  Text(
                    !open && widget.api != null && !saved
                        ? t('Бараа харах', 'Show products')
                        : t(
                            'Барааны мөр олдсонгүй.',
                            'No product lines available.',
                          ),
                    style: const TextStyle(color: muted),
                  ),
                if (!open && doc.missingLots && widget.api != null && !saved)
                  Text(
                    t('Нээж лот шалгах', 'Open to check issued lots'),
                    style: const TextStyle(color: green, fontSize: 12),
                  ),
                if (open && !pending.contains(doc.id)) transferPanel(doc),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget line(StockRow row, {int extra = 0}) {
    final lot = _issuedLot(row);
    final qty = num.tryParse('${row['quantity']}');
    final unit = _field(row, const ['unit_name', 'unit']) ?? '';
    final name =
        _field(row, const [
          'product_name',
          'product_mn_name',
          'product_display_name',
        ]) ??
        '—';
    final variant = [
      for (final key in [
        'variant_name',
        'size_name',
        'color_name',
        'warehouse_name',
      ])
        if (_field(row, [key]) != null) row[key],
      '${t("Лот", "Lot")}: ${lot.isEmpty ? "—" : lot}',
      if (_lotExpiry(row).isNotEmpty)
        '${t("Дуусах", "Expiry")}: ${_lotExpiry(row)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                name,
                style: const TextStyle(color: ink, fontWeight: FontWeight.w600),
              ),
              Text(
                '× ${qty != null && qty.isFinite ? _stockText(qty) : "—"} $unit',
                style: const TextStyle(
                  color: green,
                  fontFeatures: _figures,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (extra > 0)
                Text(
                  t('+$extra мөр', '+$extra lines'),
                  style: const TextStyle(color: muted),
                ),
            ],
          ),
          Text(variant, style: const TextStyle(color: muted, fontSize: 13)),
        ],
      ),
    );
  }
}
