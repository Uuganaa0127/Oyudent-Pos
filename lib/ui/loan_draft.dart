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
            decoration: InputDecoration(
              prefixIcon: _ScanButton(
                key: const ValueKey('scan-loan-product'),
                onCode: (code) => setState(() => search.text = code),
              ),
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
          decoration: InputDecoration(
            labelText: 'Серийн дугаар',
            hintText: 'Гараар оруулах эсвэл сканнердах',
            prefixIcon: _ScanButton(
              key: const ValueKey('scan-loan-serial'),
              serial: true,
              onCode: (code) => setState(() {
                serial.text = code;
                error = null;
              }),
            ),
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
    required this.templateBase,
    required this.api,
    required this.companies,
    required this.initialCompany,
    required this.chooseCompany,
    required this.source,
    required this.save,
  });

  final LoanDraft? draft;
  final List<Product> products;
  final String seller;
  final File? templateBase;
  final OyudentApi api;
  final String? initialCompany;
  final List<Map<String, dynamic>> companies;
  final Future<String?> Function(String?) chooseCompany;
  final _PosLoans source;
  final Future<bool> Function(LoanDraft, bool) save;

  @override
  State<_LoanDraftEditor> createState() => _LoanDraftEditorState();
}

enum _LoanPlan { equal, regular, custom }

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
      director = TextEditingController(),
      bank = TextEditingController(),
      account = TextEditingController(),
      wordTitle = TextEditingController(),
      register = TextEditingController(),
      address = TextEditingController(),
      description = TextEditingController(),
      total = TextEditingController(),
      downPayment = TextEditingController(),
      months = TextEditingController(),
      monthly = TextEditingController();
  _LoanPlan plan = _LoanPlan.equal;
  bool get manual => plan == _LoanPlan.custom;
  late DateTime signed, first;
  List<Installment>? custom;
  late final List<LoanProduct> items = [...?widget.draft?.products];
  LoanDraft? review;
  String? error;
  bool printing = false, saving = false;
  static const brands = ['Oyudent', 'Centech'];
  String? brand, templateStatus;

  String? brandFor(String name) =>
      switch (SalesWarehouse.forBranch({'name': name})) {
        SalesWarehouse.oimon => brands.first,
        SalesWarehouse.riverGarden => brands.last,
        null => null,
      };

  // Use a separate account-scoped file for each supplier. Only reusable
  // supplier fields go into it, never a previous buyer, order or schedule.
  File? templateFile(String key) => widget.templateBase == null
      ? null
      : File('${widget.templateBase!.path}.$key.word.json');

  void selectTemplate(String key) {
    brand = key;
    templateStatus = null;
    seller.text = brandFor(widget.seller) == key ? widget.seller : key;
    director.clear();
    bank.clear();
    account.clear();
    wordTitle.text = loanWordTitle;
    final file = templateFile(key);
    if (file == null) return;
    try {
      if (!file.existsSync()) return;
      final profile = jsonDecode(file.readAsStringSync());
      if (profile is! Map ||
          profile['company'] != key ||
          [
            'seller',
            'director',
            'bank',
            'account',
            'title',
          ].any((k) => profile[k] is! String)) {
        throw const FormatException();
      }
      seller.text = profile['seller'];
      director.text = profile['director'];
      bank.text = profile['bank'];
      account.text = profile['account'];
      wordTitle.text = profile['title'];
      templateStatus = '$key загвар';
    } catch (_) {
      templateStatus = '$key загварыг уншиж чадсангүй. Мэдээллээ шалгана уу.';
    }
  }

  void saveTemplate() {
    final key = brand;
    if (key == null) return;
    final file = templateFile(key);
    if (file == null) return;
    final detected = brandFor(seller.text);
    if (seller.text.trim().isEmpty || (detected != null && detected != key)) {
      setState(
        () => templateStatus = '$key загварын худалдагчийн нэрийг шалгана уу.',
      );
      return;
    }
    try {
      _writeLocal(file, {
        'company': key,
        'seller': seller.text.trim(),
        'director': director.text.trim(),
        'bank': bank.text.trim(),
        'account': account.text.trim(),
        'title': wordTitle.text.trim(),
      });
      setState(
        () => templateStatus = '$key загварыг энэ компьютерт хадгаллаа.',
      );
    } on FileSystemException {
      setState(() => templateStatus = 'Загварыг хадгалж чадсангүй.');
    }
  }

  String get transferDetails =>
      [bank.text, account.text].where((s) => s.isNotEmpty).join(' · ');

  Widget templateEditor() => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    leading: const Icon(Icons.description_outlined),
    title: Text('Word загвар · ${brand ?? "Сонгох"}'),
    subtitle: Text(
      transferDetails.isEmpty
          ? 'Захирал, банк, данс, гэрээний гарчиг'
          : transferDetails,
    ),
    childrenPadding: const EdgeInsets.only(bottom: 12),
    children: [
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final key in brands)
            ChoiceChip(
              key: ValueKey('word-template-$key'),
              selected: key == brand,
              label: Text(key),
              onSelected: (selected) {
                if (selected) setState(() => selectTemplate(key));
              },
            ),
          if (brand != null)
            TextButton(
              onPressed: () => setState(() => selectTemplate(brand!)),
              child: const Text('Дахин ачаалах'),
            ),
        ],
      ),
      const SizedBox(height: 12),
      pair(field(bank, 'Банкны нэр'), field(account, 'Дансны дугаар / IBAN')),
      const SizedBox(height: 12),
      field(wordTitle, 'Гэрээний гарчиг', long: true),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        key: const ValueKey('word-template-save'),
        icon: const Icon(Icons.save_outlined),
        onPressed: brand == null || widget.templateBase == null
            ? null
            : saveTemplate,
        label: const Text('Word загвар хадгалах'),
      ),
      if (templateStatus != null) Text(templateStatus!),
    ],
  );

  String buyerRegister(Map? c) => _receiptText([
    receiptBuyerRegister({'company': c}),
    c?['company_register_number'],
    c?['companyRegisterNumber'],
    c?['registrationNumber'],
  ]);
  String buyerAddress(Map? c) => _receiptText([
    c?['address'],
    c?['company_address'],
    c?['companyAddress'],
    c?['contact_address'],
    c?['contactAddress'],
  ]);

  // The reference list may only contain names. Fill gaps in the background
  // for a selected company. Never replace a staff edit or a reviewed draft.
  Future<void> fillBuyerDetails() async {
    final id = companyId;
    if (widget.api.token.isEmpty ||
        id == null ||
        company == null ||
        [phone, register, address].every((field) => field.text.isNotEmpty))
      return;
    final name = buyer.text;
    final query = Uri(queryParameters: {'no_paginate': '1', 'id[eq]': id})
        .query;
    try {
      final result = await widget.api.get(
        '/company/list?$query',
        limit: const Duration(seconds: 6),
      );
      if (!mounted || companyId != id || buyer.text != name || review != null)
        return;
      final rows = _asMapList(result).where((r) => r['id']?.toString() == id);
      if (rows.length != 1) return;
      final detail = rows.single;
      if (phone.text.isEmpty) phone.text = receiptPhone(detail);
      if (register.text.isEmpty) register.text = buyerRegister(detail);
      if (address.text.isEmpty) address.text = buyerAddress(detail);
    } on Exception {
      // Offline edits still work with the cached fields.
    }
  }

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
    register.text = d?.borrowerRegister ?? buyerRegister(company);
    address.text = d?.borrowerAddress ?? buyerAddress(company);
    if (d == null) unawaited(fillBuyerDetails());
    seller.text = d?.seller ?? widget.seller;
    director.text = d?.lenderDirector ?? '';
    bank.text = d?.lenderBank ?? '';
    account.text = d?.lenderAccount ?? '';
    wordTitle.text = d == null || d.wordTitle.isEmpty
        ? loanWordTitle
        : d.wordTitle;
    brand = brandFor(seller.text);
    // Saved agreements keep their original details if a template changes.
    if (d == null && brand != null) selectTemplate(brand!);
    description.text = d?.description ?? '';
    total.text = d == null || d.total == 0 ? '' : loanAmountText(d.total);
    downPayment.text = loanAmountText(d?.downPayment ?? 0);
    months.text = (d?.months ?? 6).toString();
    if (d?.editableMonthly case final amount?) {
      monthly.text = loanAmountText(amount);
      plan = _LoanPlan.regular;
    } else if (d?.customRows != null) {
      custom = d!.rows;
      plan = _LoanPlan.custom;
    }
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
      director,
      bank,
      account,
      wordTitle,
      register,
      address,
      description,
      total,
      downPayment,
      months,
      monthly,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  List<Installment> regularRows() {
    final price = loanMinorUnits(total.text);
    final advance = downPayment.text.trim().isEmpty
        ? 0
        : loanMinorUnits(downPayment.text);
    if (price == null || advance == null) {
      throw const FormatException('Нийт үнэ, урьдчилгааны дүнг шалгана уу.');
    }
    return LoanDraft.regularSchedule(
      principal: price - advance,
      months: int.tryParse(months.text.trim()) ?? 0,
      monthly: loanMinorUnits(monthly.text) ?? 0,
      firstDue: first,
    );
  }

  LoanDraft read() {
    final detected = brandFor(seller.text);
    if (detected != null &&
        brand != null &&
        detected != brand &&
        [director, bank, account].any((c) => c.text.trim().isNotEmpty)) {
      throw FormatException(
        'Худалдагчид тохирох $detected Word загварыг сонгоно уу.',
      );
    }
    final amount = loanMinorUnits(total.text);
    final down = downPayment.text.trim().isEmpty
        ? 0
        : loanMinorUnits(downPayment.text);
    if (amount == null || down == null)
      throw const FormatException('Нийт үнэ, урьдчилгааны дүнг шалгана уу.');
    final d = LoanDraft(
      id: id,
      contractNumber: loanEntryNumber(number.text),
      borrower: buyer.text.trim(),
      trackerSource:
          widget.draft?.contractNumber == number.text.trim() &&
              widget.draft?.borrower == buyer.text.trim()
          ? widget.draft?.trackerSource
          : null,
      companyId: companyId,
      phone: phone.text.trim(),
      seller: seller.text.trim(),
      lenderDirector: director.text.trim(),
      lenderBank: bank.text.trim(),
      lenderAccount: account.text.trim(),
      wordTitle: wordTitle.text.trim() == loanWordTitle
          ? ''
          : wordTitle.text.trim(),
      borrowerRegister: register.text.trim(),
      borrowerAddress: address.text.trim(),
      description: description.text.trim(),
      products: List.unmodifiable(items),
      agreementDate: signed,
      total: amount,
      downPayment: down,
      months: int.tryParse(months.text.trim()) ?? 0,
      firstDue: first,
      regularPlan: plan == _LoanPlan.regular,
      customRows: switch (plan) {
        _LoanPlan.equal => null,
        _LoanPlan.regular => regularRows(),
        _LoanPlan.custom => custom,
      },
    );
    d.validate();
    return d;
  }

  Future<void> act({bool confirm = false, bool preview = false}) async {
    if (saving) return;
    try {
      final draft = read();
      if (preview) {
        widget.source.latestBook.checkNewNumber(draft.contractNumber);
        setState(() {
          review = draft;
          error = null;
        });
        return;
      }
      setState(() => saving = true);
      final saved = await widget.save(draft, confirm);
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop(confirm);
      } else {
        setState(() => error = 'Хадгалж чадсангүй. Дахин оролдоно уу.');
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted && saving) setState(() => saving = false);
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
    onChanged: numeric || c == number
        ? (_) {
            if (error != null) setState(() => error = null);
          }
        : null,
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
      key: ValueKey(agreement ? 'agreement-date' : 'loan-first-due'),
      icon: const Icon(Icons.event_outlined, size: 18),
      label: Text('${agreement ? "Гэрээний огноо" : "Эхний төлөлт"}  $value'),
      onPressed: !agreement && manual
          ? null
          : () async {
              final picked = await _chooseLoanDate(context, value);
              if (!mounted || picked == null) return;
              setState(() {
                if (agreement) {
                  if (!manual && first == LoanDraft.monthAfter(signed, 1)) {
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
    final changingBuyer = companyId != id;
    setState(() {
      companyId = id;
      if (company != null) {
        buyer.text = _refName(company!);
        final contact = receiptPhone(company);
        if (contact.isNotEmpty || changingBuyer) phone.text = contact;
        if (buyerRegister(company).isNotEmpty || changingBuyer)
          register.text = buyerRegister(company);
        if (buyerAddress(company).isNotEmpty || changingBuyer)
          address.text = buyerAddress(company);
      }
    });
    await fillBuyerDetails();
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

  void selectPlan(_LoanPlan next) {
    if (plan == next) return;
    setState(() {
      // Retain a manually edited schedule until another one is saved.
      final previous = custom;
      if (previous != null && previous.isNotEmpty) {
        if (next == _LoanPlan.regular && monthly.text.isEmpty) {
          monthly.text = loanAmountText(previous.first.amount);
        }
        if (next == _LoanPlan.custom) {
          months.text = previous.length.toString();
          first = previous.first.due;
        }
      }
      plan = next;
      error = null;
    });
  }

  Widget planPicker() {
    final recorded =
        custom?.any(
          (row) =>
              row.received != null ||
              row.paidDate != null ||
              row.note.isNotEmpty,
        ) ??
        false;
    if (recorded) {
      return const Text(
        'Төлөлт эсвэл тэмдэглэлтэй хуваарийн мөр бүрийг тусад нь засна уу.',
        style: TextStyle(color: muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Text(
          'Төлөлтийн хэлбэр',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final (mode, label) in [
              (_LoanPlan.equal, 'Тэнцүү төлөлт'),
              (_LoanPlan.regular, 'Сарын дүнг тохируулах'),
              if (custom != null) (_LoanPlan.custom, 'Гараар зассан хуваарь'),
            ])
              ChoiceChip(
                key: ValueKey('loan-mode-${mode.name}'),
                label: Text(label),
                selected: plan == mode,
                onSelected: (_) => selectPlan(mode),
              ),
          ],
        ),
        if (custom != null && !manual)
          const Text(
            'Хадгалбал гараар зассан хуваарийг шинэ хуваариар солино.',
            style: TextStyle(color: warningInk),
          ),
      ],
    );
  }

  Widget regularPanel() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: activeSurface,
      borderRadius: BorderRadius.circular(10),
    ),
    child: pair(
      field(monthly, 'Сар бүр төлөх дүн (₮)', numeric: true),
      ListenableBuilder(
        listenable: Listenable.merge([total, downPayment, months, monthly]),
        builder: (context, _) {
          if (monthly.text.trim().isEmpty) {
            return const Text(
              'Сүүлийн сард үлдэгдлийг автоматаар тооцно.',
              style: TextStyle(color: muted),
            );
          }
          try {
            final rows = regularRows();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  '${rows.length - 1} сар × ${_loanMoney(rows.first.amount)}',
                ),
                Text(
                  '${rows.length}-р сар · ${_loanMoney(rows.last.amount)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: green,
                  ),
                ),
              ],
            );
          } on FormatException catch (e) {
            return Text(e.message, style: const TextStyle(color: errorInk));
          }
        },
      ),
    ),
  );

  Widget form() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      pair(field(number, 'Гэрээний дугаар'), dateField(true)),
      pair(
        field(seller, 'Салбар / худалдагч'),
        field(director, 'Зээлдүүлэгчийн захирлын нэр (монголоор)'),
      ),
      templateEditor(),
      pair(field(buyer, 'Зээлдэгчийн нэр'), field(phone, 'Холбоо барих утас')),
      pair(
        field(register, 'Зээлдэгчийн РД'),
        field(address, 'Зээлдэгчийн хаяг'),
      ),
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
      planPicker(),
      dateField(false),
      pair(
        field(months, 'Хугацаа (1–60 сар)', numeric: true, locked: manual),
        manual
            ? const Text(
                'Огноо, дүнг доорх мөр бүрд засна уу.',
                style: TextStyle(color: muted),
              )
            : Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                children: [
                  for (final n in [4, 6, 12])
                    ActionChip(
                      label: Text('$n сар'),
                      onPressed: () => setState(() {
                        months.text = '$n';
                        error = null;
                      }),
                    ),
                ],
              ),
      ),
      if (plan == _LoanPlan.regular) regularPanel(),
      field(description, 'Нэмэлт тайлбар', long: true),
      if (manual && custom != null) ...[
        for (final (index, row) in custom!.indexed)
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
                  final old = custom![index];
                  custom![index] = Installment(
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
                custom![index] = Installment(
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
      if (draft.lenderDirector.isNotEmpty)
        Text('Зээлдүүлэгчийн захирал · ${draft.lenderDirector}'),
      if (draft.lenderBank.isNotEmpty || draft.lenderAccount.isNotEmpty)
        Text('Төлбөр төлөх данс · ${draft.lenderBank} ${draft.lenderAccount}'),
      if (draft.borrowerRegister.isNotEmpty || draft.borrowerAddress.isNotEmpty)
        Text(
          [
            draft.borrowerRegister,
            draft.borrowerAddress,
          ].where((v) => v.isNotEmpty).join(' · '),
        ),
      if (draft.description.isNotEmpty) Text(draft.description),
      const Text(
        LoanTerms.heading,
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      Text(LoanTerms(draft).repayment),
      const Text(
        'Гэрээнд хугацаа сунгасан үеийн хүү, хоцролтын алданги болон бусад нийтлэг заалт орно.',
        style: TextStyle(color: muted, fontSize: 13),
      ),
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
            'Төлөх хуваарь  ·  ${draft.months} төлөлт',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          TextButton.icon(
            onPressed: printing
                ? null
                : () => setState(() {
                    custom = draft.rows;
                    plan = _LoanPlan.custom;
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
    final canVerify = widget.source.numberServer != null;
    final dialog = Dialog(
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
              Text(
                !canVerify
                    ? 'Зөвхөн ноорог хадгална. Батлахын тулд гэрээ харах эрхтэй бүртгэлээр онлайнаар нэвтэрнэ үү.'
                    : 'Батлахдаа дугаарыг серверээс шалгаж, гэрээг энэ компьютерт хадгална.',
                style: const TextStyle(color: muted),
              ),
              if (saving) const LinearProgressIndicator(),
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
                    _LoanWordButton(draft, isDraft: true, enabled: !printing),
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
                    onPressed: printing || (draft != null && !canVerify)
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
    return AbsorbPointer(absorbing: saving, child: dialog);
  }
}
