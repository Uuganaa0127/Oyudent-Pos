part of '../main.dart';

class _LoanDraftList extends StatefulWidget {
  const _LoanDraftList({
    required this.drafts,
    required this.source,
    required this.enabled,
    required this.onOpen,
  });
  final List<LoanDraft> drafts;
  final _PosLoans source;
  final bool enabled;
  final ValueChanged<LoanDraft> onOpen;

  @override
  State<_LoanDraftList> createState() => _LoanDraftListState();
}

class _LoanDraftListState extends State<_LoanDraftList> {
  String query = '';
  bool showAll = false;

  @override
  Widget build(BuildContext context) {
    final matches = widget.drafts
        .where(
          (d) =>
              '${d.source} ${d.seller} ${d.phone} ${d.description} ${d.productText}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 18),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Зээлийн ноорог (${widget.drafts.length})',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const Text(
              'Баталгаажуулсан гэрээ л төлөлт, үлдэгдлийн тооцоонд орно.',
              style: TextStyle(color: muted, fontSize: 13),
            ),
            if (widget.drafts.length > 4) ...[
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) =>
                    setState(() => query = v.trim().toLowerCase()),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText:
                      'Нэр, гэрээний дугаар, утас, бараа эсвэл серийн дугаар',
                ),
              ),
            ],
            if (matches.isEmpty) const Text('Илэрц олдсонгүй.'),
            for (final draft in matches.take(showAll ? matches.length : 4)) ...[
              ListTile(
                key: ValueKey(draft.id),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined, color: green),
                title: Text(
                  draft.source,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    loanDate(draft.agreementDate),
                    if (draft.seller.isNotEmpty) draft.seller,
                    if (draft.products.isNotEmpty)
                      '${draft.products.length} бараа',
                    if (draft.principal > 0) _loanMoney(draft.principal),
                  ].join('   ·   '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.enabled ? () => widget.onOpen(draft) : null,
              ),
              if (widget.source.book.originals[draft.id] case final ref?)
                widget.source.originalActions(ref),
            ],
            if (matches.length > 4)
              TextButton(
                onPressed: () => setState(() => showAll = !showAll),
                child: Text(
                  showAll ? 'Хураах' : 'Бүгдийг харах (${matches.length})',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LoanItemPicker extends StatefulWidget {
  const _LoanItemPicker({
    required this.catalog,
    required this.initial,
    required this.used,
  });
  final List<Product> catalog;
  final LoanProduct? initial;
  final Set<String> used;

  @override
  State<_LoanItemPicker> createState() => _LoanItemPickerState();
}

class _LoanItemPickerState extends State<_LoanItemPicker> {
  final name = TextEditingController(),
      serial = TextEditingController(),
      quantity = TextEditingController(),
      search = TextEditingController();
  late bool browsing = widget.initial == null && widget.catalog.isNotEmpty;
  LoanProduct? picked;
  String? error;

  // Search one row per known serial so a click selects exactly that device.
  late final choices = [
    for (final product in widget.catalog) ...options(product),
  ];
  Iterable<({Product product, String serial, String search})> options(
    Product p,
  ) sync* {
    final serials = loanStockSerials(p.apiStock);
    final text = p.searchText;
    for (final s in serials.isEmpty ? const [''] : serials) {
      yield (product: p, serial: s, search: '$text ${s.toLowerCase()}');
    }
  }

  @override
  void initState() {
    super.initState();
    fill(widget.initial);
  }

  void fill(LoanProduct? item) {
    picked = item;
    name.text = item?.name ?? '';
    serial.text = item?.serial ?? '';
    quantity.text = '${item?.quantity ?? 1}';
    error = null;
  }

  @override
  void dispose() {
    for (final c in [name, serial, quantity, search]) {
      c.dispose();
    }
    super.dispose();
  }

  void choose(Product p, String sn) {
    final stock = p.apiStock;
    setState(() {
      fill(
        LoanProduct(
          name: p.name,
          serial: sn,
          reference: p.reference,
          variant: _receiptVariant(stock),
          productId: (stock['product_id'] ?? stock['productId'] ?? stock['id'])
              ?.toString(),
          variantId: (stock['variant_id'] ?? stock['variantId'])?.toString(),
        ),
      );
      browsing = false;
    });
  }

  void save() {
    final item = LoanProduct(
      name: name.text.trim(),
      serial: serial.text.trim(),
      quantity: int.tryParse(quantity.text.trim()) ?? 0,
      productId: picked?.productId,
      variantId: picked?.variantId,
      reference: picked?.reference ?? '',
      variant: picked?.variant ?? '',
    );
    try {
      item.validate();
      if (widget.used.contains(item.serial.toUpperCase())) {
        throw const FormatException(
          'Энэ серийн дугаар гэрээнд бүртгэлтэй байна.',
        );
      }
      Navigator.pop(context, item);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  List<({Product product, String serial, String search})> matching(
    String query,
  ) {
    final terms = _searchTerms(query);
    return terms.isEmpty
        ? choices
        : choices.where((c) => terms.every(c.search.contains)).toList();
  }

  Widget browse() {
    final matches = matching(search.text);
    return SizedBox(
      height: 386,
      child: Column(
        children: [
          TextField(
            key: const ValueKey('loan-product-search'),
            controller: search,
            autofocus: true,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Барааны нэр, код, баркод, серийн дугаар',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (query) {
              final results = matching(query);
              if (results.length == 1) {
                choose(results.first.product, results.first.serial);
              }
            },
          ),
          const SizedBox(height: 8),
          Expanded(
            child: matches.isEmpty
                ? const Center(
                    child: Text('Илэрц алга. Барааг гараар оруулж болно.'),
                  )
                : ListView.separated(
                    key: ValueKey(search.text),
                    itemCount: matches.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = matches[i], p = c.product;
                      final detail = [
                        p.reference,
                        _receiptVariant(p.apiStock),
                        p.apiStock['warehouse_name']?.toString() ?? '',
                        if (p.apiStock['lot_number'] != null ||
                            p.apiStock['lot_no'] != null)
                          'LOT ${p.apiStock['lot_number'] ?? p.apiStock['lot_no']}',
                        'Үлдэгдэл ${_stockText(p.quantity)}',
                      ].where((s) => s.trim().isNotEmpty).join('  ·  ');
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                        ),
                        onTap: () => choose(p, c.serial),
                        title: Text(
                          p.name,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              detail,
                              style: const TextStyle(
                                fontSize: 12,
                                color: muted,
                              ),
                            ),
                            if (c.serial.isNotEmpty)
                              Text(
                                'S/N  ${c.serial}',
                                style: const TextStyle(
                                  color: violet,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: violet,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget details() => SingleChildScrollView(
    padding: const EdgeInsets.only(top: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        if (picked?.productId != null)
          Text(
            picked!.label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          )
        else
          TextField(
            key: const ValueKey('loan-product-name'),
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Барааны нэр, загвар'),
          ),
        TextField(
          key: const ValueKey('loan-product-serial'),
          controller: serial,
          autofocus: picked?.productId != null,
          decoration: const InputDecoration(
            labelText: 'Серийн дугаар',
            hintText: 'Гараар оруулах эсвэл сканнердах',
            prefixIcon: Icon(Icons.qr_code_scanner_rounded),
          ),
        ),
        TextField(
          key: const ValueKey('loan-product-quantity'),
          controller: quantity,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Тоо хэмжээ',
            suffixText: 'ш',
          ),
        ),
        const Text(
          'Серийн дугааргүй бол хоосон үлдээнэ. Серийн дугаартай төхөөрөмж бүрийг тусад нь нэмнэ.',
          style: TextStyle(fontSize: 12, color: muted),
        ),
        if (error != null)
          Text(error!, style: const TextStyle(color: errorInk)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      browsing
          ? 'Агуулахаас сонгох'
          : widget.initial == null
          ? 'Бараа нэмэх'
          : 'Бараа засах',
    ),
    content: SizedBox(width: 550, child: browsing ? browse() : details()),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Болих'),
      ),
      if (browsing)
        FilledButton.icon(
          onPressed: () => setState(() {
            fill(null);
            browsing = false;
          }),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Гараар оруулах'),
        )
      else ...[
        if (widget.catalog.isNotEmpty)
          OutlinedButton.icon(
            onPressed: () => setState(() => browsing = true),
            icon: const Icon(Icons.search, size: 18),
            label: const Text('Агуулахаас сонгох'),
          ),
        FilledButton(
          key: const ValueKey('loan-product-save'),
          onPressed: save,
          child: Text(widget.initial == null ? 'Нэмэх' : 'Хадгалах'),
        ),
      ],
    ],
  );
}

class _LoanDraftEditor extends StatefulWidget {
  const _LoanDraftEditor({
    required this.draft,
    this.products = const [],
    required this.seller,
    required this.companies,
    required this.initialCompany,
    required this.chooseCompany,
    required this.save,
  });

  final LoanDraft? draft;
  final List<Product> products;
  final String seller;
  final String? initialCompany;
  final List<Map<String, dynamic>> companies;
  final Future<String?> Function(String?) chooseCompany;
  final bool Function(LoanDraft, bool) save;

  @override
  State<_LoanDraftEditor> createState() => _LoanDraftEditorState();
}

class _LoanDraftEditorState extends State<_LoanDraftEditor> {
  late final String id =
      widget.draft?.id ?? 'local-${DateTime.now().microsecondsSinceEpoch}';
  late String? companyId = widget.draft == null
      ? widget.initialCompany
      : widget.draft!.companyId;
  final number = TextEditingController(),
      buyer = TextEditingController(),
      phone = TextEditingController(),
      seller = TextEditingController(),
      description = TextEditingController(),
      total = TextEditingController(),
      downPayment = TextEditingController(),
      months = TextEditingController();
  late DateTime signed, first;
  List<Installment>? custom;
  late final List<LoanProduct> items = [...?widget.draft?.products];
  LoanDraft? review;
  String? error;
  bool printing = false;

  Map<String, dynamic>? get company => widget.companies
      .where((row) => row['id']?.toString() == companyId)
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    final d = widget.draft;
    number.text = d?.contractNumber ?? '';
    buyer.text = d?.borrower ?? (company == null ? '' : _refName(company!));
    phone.text = d?.phone ?? receiptPhone(company);
    seller.text = d?.seller ?? widget.seller;
    description.text = d?.description ?? '';
    total.text = d == null || d.total == 0 ? '' : loanAmountText(d.total);
    downPayment.text = loanAmountText(d?.downPayment ?? 0);
    months.text = (d?.months ?? 6).toString();
    custom = d?.customRows == null ? null : d!.rows;
    signed = d?.agreementDate ?? loanToday();
    first = d?.firstDue ?? LoanDraft.monthAfter(signed, 1);
  }

  @override
  void dispose() {
    for (final c in [
      number,
      buyer,
      phone,
      seller,
      description,
      total,
      downPayment,
      months,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  LoanDraft read() {
    final amount = loanMinorUnits(total.text);
    final down = downPayment.text.trim().isEmpty
        ? 0
        : loanMinorUnits(downPayment.text);
    if (amount == null || down == null)
      throw const FormatException('Нийт үнэ, урьдчилгааны дүнг шалгана уу.');
    final d = LoanDraft(
      id: id,
      contractNumber: number.text.trim(),
      borrower: buyer.text.trim(),
      trackerSource:
          widget.draft?.contractNumber == number.text.trim() &&
              widget.draft?.borrower == buyer.text.trim()
          ? widget.draft?.trackerSource
          : null,
      companyId: companyId,
      phone: phone.text.trim(),
      seller: seller.text.trim(),
      description: description.text.trim(),
      products: List.unmodifiable(items),
      agreementDate: signed,
      total: amount,
      downPayment: down,
      months: int.tryParse(months.text.trim()) ?? 0,
      firstDue: first,
      customRows: custom,
    );
    d.validate();
    return d;
  }

  void act({bool confirm = false, bool preview = false}) {
    try {
      final draft = read();
      if (preview) {
        setState(() {
          review = draft;
          error = null;
        });
      } else if (widget.save(draft, confirm)) {
        Navigator.of(context).pop(confirm);
      } else {
        setState(() => error = 'Хадгалж чадсангүй. Дахин оролдоно уу.');
      }
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> printDraft() async {
    setState(() => printing = true);
    try {
      await _printLoanDraft(context, review!);
    } catch (_) {
      if (mounted) setState(() => error = 'Нооргийг хэвлэж чадсангүй.');
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  Widget field(
    TextEditingController c,
    String label, {
    bool numeric = false,
    bool long = false,
    bool locked = false,
  }) => TextField(
    key: ValueKey(label),
    controller: c,
    readOnly: locked,
    maxLines: long ? 4 : 1,
    minLines: 1,
    keyboardType: numeric
        ? const TextInputType.numberWithOptions(decimal: true)
        : long
        ? TextInputType.multiline
        : TextInputType.text,
    decoration: InputDecoration(labelText: label, alignLabelWithHint: long),
  );

  Widget pair(Widget a, Widget b) => LayoutBuilder(
    builder: (context, box) => box.maxWidth < 460
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [a, b],
          )
        : Row(
            spacing: 12,
            children: [
              Expanded(child: a),
              Expanded(child: b),
            ],
          ),
  );

  Widget dateField(bool agreement) {
    final value = loanDate(agreement ? signed : first);
    return OutlinedButton.icon(
      icon: const Icon(Icons.event_outlined, size: 18),
      label: Text('${agreement ? "Гэрээний огноо" : "Эхний төлөлт"}  $value'),
      onPressed: !agreement && custom != null
          ? null
          : () async {
              final picked = await _chooseLoanDate(context, value);
              if (!mounted || picked == null) return;
              setState(() {
                if (agreement) {
                  if (custom == null &&
                      first == LoanDraft.monthAfter(signed, 1)) {
                    first = LoanDraft.monthAfter(parseLoanDate(picked)!, 1);
                  }
                  signed = parseLoanDate(picked)!;
                } else {
                  first = parseLoanDate(picked)!;
                }
              });
            },
    );
  }

  Future<void> link() async {
    final id = await widget.chooseCompany(companyId);
    if (!mounted || id == null) return;
    final changingBuyer = companyId != null && companyId != id;
    setState(() {
      companyId = id;
      if (company != null) {
        buyer.text = _refName(company!);
        final contact = receiptPhone(company);
        if (contact.isNotEmpty || changingBuyer) phone.text = contact;
      }
    });
  }

  Future<void> editItem([int? index]) async {
    final item = await showDialog<LoanProduct>(
      context: context,
      builder: (_) => _LoanItemPicker(
        catalog: widget.products,
        initial: index == null ? null : items[index],
        used: {
          for (final (i, item) in items.indexed)
            if (i != index && item.serial.isNotEmpty)
              item.serial.trim().toUpperCase(),
        },
      ),
    );
    if (!mounted || item == null) return;
    setState(() {
      if (index == null) {
        items.add(item);
      } else {
        items[index] = item;
      }
      error = null;
    });
  }

  Widget productPanel({bool editable = true}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFFF5F4FC),
      border: Border.all(color: const Color(0xFFE0DCF0)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            Text(
              'Гэрээний бараа (${items.length})',
              style: const TextStyle(
                color: violet,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (editable)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: violet),
                onPressed: editItem,
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text('Бараа нэмэх'),
              ),
          ],
        ),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Агуулахаас сонгох эсвэл нэр, серийн дугаарыг гараар оруулах',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
        for (final (index, item) in items.indexed) ...[
          const Divider(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${index + 1}.  ${item.label}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      [
                        '${item.quantity} ш',
                        if (item.serial.isNotEmpty)
                          'Серийн дугаар  ${item.serial}',
                      ].join('  ·  '),
                      style: const TextStyle(fontSize: 13, color: muted),
                    ),
                  ],
                ),
              ),
              if (editable) ...[
                IconButton(
                  tooltip: 'Бараа засах',
                  icon: const Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: violet,
                  ),
                  onPressed: () => editItem(index),
                ),
                IconButton(
                  tooltip: 'Бараа хасах',
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: errorInk,
                  ),
                  onPressed: () => setState(() => items.removeAt(index)),
                ),
              ],
            ],
          ),
        ],
      ],
    ),
  );

  Widget form() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      pair(
        field(number, 'Гэрээний дугаар'),
        field(seller, 'Салбар / худалдагч'),
      ),
      pair(field(buyer, 'Зээлдэгчийн нэр'), field(phone, 'Холбоо барих утас')),
      if (widget.companies.isNotEmpty || companyId != null)
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.companies.isNotEmpty)
              TextButton.icon(
                onPressed: link,
                icon: const Icon(Icons.link),
                label: Text(
                  companyId == null
                      ? 'Байгууллага сонгох'
                      : 'Байгууллага солих',
                ),
              ),
            if (companyId != null)
              InputChip(
                label: Text(
                  company == null ? '#$companyId' : _refName(company!),
                ),
                onDeleted: () => setState(() => companyId = null),
              ),
          ],
        ),
      productPanel(),
      pair(
        field(total, 'Нийт үнэ (₮)', numeric: true),
        field(downPayment, 'Урьдчилгаа (₮)', numeric: true),
      ),
      pair(dateField(true), dateField(false)),
      pair(
        field(
          months,
          'Хугацаа (1–60 сар)',
          numeric: true,
          locked: custom != null,
        ),
        custom != null
            ? OutlinedButton(
                onPressed: () => setState(() => custom = null),
                child: const Text('Тэнцүү хуваарьт шилжих'),
              )
            : Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                children: [
                  for (final n in [4, 6, 12])
                    ActionChip(
                      label: Text('$n сар'),
                      onPressed: () => months.text = '$n',
                    ),
                ],
              ),
      ),
      field(description, 'Нэмэлт тайлбар', long: true),
      if (custom case final rows?) ...[
        const Text(
          'Гэрээний хуваарийг хадгална. Тэнцүү хуваарьт шилжвэл анхны хуваарь өөрчлөгдөнө.',
          style: TextStyle(color: warningInk),
        ),
        for (final (index, row) in rows.indexed)
          pair(
            OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text('${index + 1}.   ${loanDate(row.due)}'),
              onPressed: () async {
                final picked = await _chooseLoanDate(
                  context,
                  loanDate(row.due),
                );
                if (!mounted || picked == null) return;
                final due = parseLoanDate(picked)!;
                setState(() {
                  final old = rows[index];
                  rows[index] = Installment(
                    due,
                    old.amount,
                    note: old.note,
                    received: old.received,
                    paidDate: old.paidDate,
                  );
                  if (index == 0) first = due;
                });
              },
            ),
            TextFormField(
              key: ValueKey('loan-payment-$index'),
              initialValue: loanAmountText(row.amount),
              decoration: InputDecoration(
                labelText: '${index + 1}-р төлөлт (₮)',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (value) {
                rows[index] = Installment(
                  row.due,
                  loanMinorUnits(value) ?? 0,
                  note: row.note,
                  received: row.received,
                  paidDate: row.paidDate,
                );
              },
            ),
          ),
      ],
    ],
  );

  Widget summary(LoanDraft draft) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      Text(
        draft.source,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      if (company != null)
        Text(
          'Байгууллага · ${_refName(company!)}',
          style: const TextStyle(color: green),
        ),
      Text(
        [
          loanDate(draft.agreementDate),
          draft.seller,
          draft.phone,
        ].where((s) => s.isNotEmpty).join('   ·   '),
      ),
      if (items.isNotEmpty) productPanel(editable: false),
      if (draft.description.isNotEmpty) Text(draft.description),
      Container(
        decoration: BoxDecoration(
          color: activeSurface,
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.all(14),
        child: Wrap(
          spacing: 24,
          runSpacing: 8,
          children: [
            Text('Үнэ  ${_loanMoney(draft.total)}'),
            Text('Урьдчилгаа  ${_loanMoney(draft.downPayment)}'),
            Text(
              'Үлдэгдэл  ${_loanMoney(draft.rows.fold<int>(0, (n, r) => n + r.open))}',
              style: const TextStyle(color: green, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Төлөх хуваарь  ·  ${draft.months} сар',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          TextButton.icon(
            onPressed: printing
                ? null
                : () => setState(() {
                    custom = draft.rows;
                    review = null;
                    error = null;
                  }),
            icon: const Icon(Icons.edit_calendar_outlined, size: 18),
            label: const Text('Хуваарь засах'),
          ),
        ],
      ),
      for (final (index, row) in draft.rows.indexed)
        Row(
          children: [
            SizedBox(
              width: 40,
              child: Text(
                '${index + 1}.',
                style: const TextStyle(color: muted),
              ),
            ),
            Expanded(child: Text(loanDate(row.due))),
            if (row.received != null)
              Flexible(
                child: Text(
                  'Төлсөн ${_loanMoney(row.received!)}${row.paidDate == null ? '' : ' · ${loanDate(row.paidDate!)}'}',
                ),
              ),
            Text(
              _loanMoney(row.amount),
              style: const TextStyle(
                fontFeatures: _figures,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final draft = review;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 720,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                draft != null
                    ? 'Гэрээ хянах'
                    : widget.draft == null
                    ? 'Шинэ зээлийн гэрээ'
                    : 'Ноорог засах',
                style: const TextStyle(
                  color: ink,
                  fontWeight: FontWeight.w800,
                  fontSize: 21,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Энэ компьютерт хадгална. Серверт илгээхгүй.',
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(draft == null),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: draft == null ? form() : summary(draft),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(error!, style: const TextStyle(color: errorInk)),
                ),
              const Divider(height: 20),
              if (draft != null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Батлахад хуваарь төлөлтийн жагсаалт болон үлдэгдэлд орно.',
                    style: TextStyle(color: warningInk),
                  ),
                ),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: printing
                        ? null
                        : () {
                            if (draft == null) {
                              Navigator.pop(context);
                              return;
                            }
                            setState(() {
                              review = null;
                              error = null;
                            });
                          },
                    child: Text(draft == null ? 'Болих' : 'Засах'),
                  ),
                  if (draft != null)
                    OutlinedButton.icon(
                      onPressed: printing ? null : printDraft,
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('Ноорог хэвлэх'),
                    ),
                  OutlinedButton(
                    onPressed: printing ? null : () => act(),
                    child: const Text('Ноорог хадгалах'),
                  ),
                  FilledButton(
                    onPressed: printing
                        ? null
                        : () => act(
                            confirm: draft != null,
                            preview: draft == null,
                          ),
                    child: Text(
                      draft == null ? 'Хуваарь хянах' : 'Баталж бүртгэх',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
