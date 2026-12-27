part of '../main.dart';

enum _BuyerGroup {
  all('Бүгд', _rail),
  due('Үлдэгдэлтэй', errorInk),
  partial('Хэсэгчлэн', warningInk),
  settled('Төлсөн', _checkoutGreen),
  review('Тулгах', green),
  credit('Зээлээр авсан', violet),
  repeat('Давтан', _rail);

  const _BuyerGroup(this.label, this.color);
  final String label;
  final Color color;
}

enum _BuyerSort {
  due('Үлдэгдэл их'),
  recent('Сүүлд авсан'),
  value('Худалдан авалт их'),
  count('Олон удаа авсан'),
  name('Нэрээр');

  const _BuyerSort(this.label);
  final String label;
}

class _BuyerInvoice {
  _BuyerInvoice(this.row, this.payment)
    : total = invoiceTotal(row),
      date = _field(row, ['invoice_date', 'created_at']),
      number = _field(row, ['invoice_number', 'id']) ?? '—';

  final RecordRow row;
  final InvoicePayment payment;
  final String? date;
  final String number;
  final int? total;

  // Local paid/unpaid notes have no explicit remaining amount. An unknown
  // payment or a partial payment without a balance must never imply zero due.
  int? get due => switch (payment.state) {
    PaymentState.paid => 0,
    PaymentState.unpaid => payment.remaining ?? total,
    PaymentState.partial => payment.remaining,
    PaymentState.unknown => null,
  };
}

class _BuyerAccount {
  _BuyerAccount(this.key, this.invoices, RecordRow? company) {
    invoices.sort((a, b) => (b.date ?? '').compareTo(a.date ?? ''));
    String? first(List<String> fields) {
      for (final invoice in invoices) {
        final value = _field(invoice.row, fields);
        if (value != null) return value;
      }
      return null;
    }

    final companyInfo = company ?? <String, dynamic>{};
    buyer = company?['id']?.toString();
    name =
        _field(companyInfo, ['name']) ??
        first(['company_name', 'buyer_name', 'customer_name']) ??
        'Нэргүй · ${invoices.first.number}';
    registration =
        _field(companyInfo, ['register_number', 'registerNumber']) ??
        first(['company_register_number']);
    contact = _field(companyInfo, ['contact_name']) ?? first(['contact_name']);
    phone =
        _field(companyInfo, [
          'contact_phone_number',
          'phone_number',
          'phone',
        ]) ??
        first(['company_phone', 'contact_phone_number', 'contact_phone']);
    email =
        _field(companyInfo, ['email']) ??
        first(['company_email', 'contact_email']);

    final terms = [name, registration, contact, phone, email];
    var settled = true;
    for (final invoice in invoices) {
      final row = invoice.row;
      terms.addAll([
        invoice.number,
        for (final field in const [
          'company_name',
          'company_register_number',
          'buyer_name',
          'customer_name',
          'contact_name',
          'company_phone',
          'contact_phone_number',
          'contact_phone',
          'company_email',
          'contact_email',
        ])
          row[field]?.toString(),
      ]);
      if (invoice.total != null) {
        total = (total ?? 0) + invoice.total!;
      } else {
        missingTotals++;
      }
      if (invoice.due != null) {
        balance = (balance ?? 0) + invoice.due!;
      } else {
        review++;
      }
      if (invoice.payment.state != PaymentState.paid) settled = false;
      if (invoice.payment.state == PaymentState.partial)
        groups.add(_BuyerGroup.partial);
      if (row['is_loan'] == true) groups.add(_BuyerGroup.credit);
    }
    search = terms.whereType<String>().join('\n').toLowerCase();
    if ((balance ?? 0) > 0) groups.add(_BuyerGroup.due);
    if (review > 0) groups.add(_BuyerGroup.review);
    if (settled) groups.add(_BuyerGroup.settled);
    if (invoices.length > 1) groups.add(_BuyerGroup.repeat);
  }

  final String key;
  final List<_BuyerInvoice> invoices;
  final groups = {_BuyerGroup.all};
  late final String name, search;
  late final String? registration, contact, phone, email, buyer;
  int? total, balance;
  int review = 0, missingTotals = 0;
  int? get paid => review == 0 && missingTotals == 0 ? total! - balance! : null;
  String get last => invoices.first.date ?? '';

  static List<_BuyerAccount> collect(_CustomerAccounts data) {
    final companies = {
      for (final company in data.companies)
        if (company['id'] != null) 'id:${company['id']}': company,
    };
    final groups = <String, List<_BuyerInvoice>>{};
    for (final row in data.sales) {
      final id = _field(row, ['company_id', 'companyId']);
      final reg = _field(row, ['company_register_number']);
      // Never merge unrelated walk-in buyers by name or phone.
      final key = id != null
          ? 'id:$id'
          : reg != null
          ? 'reg:$reg'
          : 'order:${_field(row, ['id']) ?? 'missing-${groups.length}'}';
      groups
          .putIfAbsent(key, () => [])
          .add(_BuyerInvoice(row, data.paymentFor(row)));
    }
    return [
      for (final entry in groups.entries)
        _BuyerAccount(entry.key, entry.value, companies[entry.key]),
    ];
  }
}

class _CustomerAccounts extends StatefulWidget {
  const _CustomerAccounts({
    required this.sales,
    required this.companies,
    required this.register,
    required this.paymentFor,
    required this.query,
    required this.onCustomer,
    required this.onInvoice,
  });
  final List<RecordRow> sales, companies;
  final RegisterSnapshot register;
  final InvoicePayment Function(RecordRow) paymentFor;
  final String query;
  final ValueChanged<String> onCustomer;
  final ValueChanged<RecordRow> onInvoice;

  @override
  State<_CustomerAccounts> createState() => _CustomerAccountsState();
}

class _CustomerAccountsState extends State<_CustomerAccounts> {
  late List<_BuyerAccount> accounts = _BuyerAccount.collect(widget);
  _BuyerGroup group = _BuyerGroup.all;
  _BuyerSort sort = _BuyerSort.due;
  String? selected;

  @override
  void didUpdateWidget(_CustomerAccounts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sales != widget.sales ||
        oldWidget.register != widget.register ||
        oldWidget.companies != widget.companies) {
      accounts = _BuyerAccount.collect(widget);
    }
    if (oldWidget.query != widget.query) selected = null;
  }

  int compare(_BuyerAccount a, _BuyerAccount b) {
    final result = switch (sort) {
      _BuyerSort.due => (b.balance ?? -1).compareTo(a.balance ?? -1),
      _BuyerSort.recent => b.last.compareTo(a.last),
      _BuyerSort.value => (b.total ?? -1).compareTo(a.total ?? -1),
      _BuyerSort.count => b.invoices.length.compareTo(a.invoices.length),
      _BuyerSort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };
    return result == 0 ? a.key.compareTo(b.key) : result;
  }

  Widget summary(List<_BuyerAccount> visible) {
    int? due, sales;
    var receipts = 0, unknown = 0, missingTotals = 0;
    for (final account in visible) {
      receipts += account.invoices.length;
      unknown += account.review;
      missingTotals += account.missingTotals;
      if (account.balance != null) due = (due ?? 0) + account.balance!;
      if (account.total != null) sales = (sales ?? 0) + account.total!;
    }
    return Container(
      decoration: BoxDecoration(
        color: _rail,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Wrap(
        spacing: 24,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${visible.length} харилцагч · $receipts хүргэгдсэн баримт',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            'Борлуулалт ${_mnt(sales)}',
            style: const TextStyle(
              color: _mint,
              fontWeight: FontWeight.w700,
              fontFeatures: _figures,
            ),
          ),
          Text(
            'Үлдэгдэл ${_mnt(due)}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontFeatures: _figures,
            ),
          ),
          if (unknown > 0)
            Text(
              '$unknown баримтын үлдэгдлийг тулгана · Авлагад ороогүй',
              style: const TextStyle(color: Color(0xFFFFDB9F), fontSize: 12),
            ),
          if (missingTotals > 0)
            Text(
              '$missingTotals баримтын дүн борлуулалтын нийлбэрт ороогүй',
              style: const TextStyle(color: Color(0xFFFFDB9F), fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget filters(List<_BuyerAccount> matches) => Wrap(
    spacing: 6,
    runSpacing: 5,
    children: [
      for (final category in _BuyerGroup.values)
        ChoiceChip(
          key: ValueKey('buyer-filter-${category.name}'),
          label: Text(
            '${category.label} · ${matches.where((a) => a.groups.contains(category)).length}',
          ),
          showCheckmark: false,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          selected: group == category,
          selectedColor: category.color,
          backgroundColor: panelColor,
          labelStyle: TextStyle(
            color: group == category ? Colors.white : category.color,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
          onSelected: (_) => setState(() {
            group = category;
            selected = null;
          }),
        ),
    ],
  );

  Widget sortMenu() => Row(
    children: [
      const Expanded(
        child: Text(
          'Худалдан авагч',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: ink, fontWeight: FontWeight.w700),
        ),
      ),
      PopupMenuButton<_BuyerSort>(
        tooltip: 'Эрэмбэлэх',
        initialValue: sort,
        onSelected: (value) => setState(() {
          sort = value;
          selected = null;
        }),
        itemBuilder: (_) => [
          for (final option in _BuyerSort.values)
            PopupMenuItem(value: option, child: Text(option.label)),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.sort_rounded, size: 17, color: green),
              const SizedBox(width: 5),
              Text(
                sort.label,
                style: const TextStyle(
                  color: green,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget buyerRow(_BuyerAccount account, bool active) {
    return Material(
      color: active ? activeSurface : panelColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: active ? green : lineColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('buyer-${account.key}'),
        onTap: () => setState(() => selected = account.key),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      account.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ink,
                      ),
                    ),
                  ),
                  if (account.groups.contains(_BuyerGroup.credit))
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.credit_score_outlined,
                        size: 18,
                        color: violet,
                      ),
                    ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: active ? green : muted,
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (account.registration != null)
                    'РД ${account.registration}',
                  '${account.invoices.length} баримт',
                  _displayApiDate(account.last).split(' ').first,
                ].join(' · '),
                style: const TextStyle(fontSize: 12, color: muted),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Нийт ${_mnt(account.total)}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: ink,
                      fontFeatures: _figures,
                    ),
                  ),
                  if (account.groups.contains(_BuyerGroup.settled))
                    const Text(
                      'Бүрэн төлсөн',
                      style: TextStyle(
                        fontSize: 13,
                        color: _checkoutGreen,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (account.groups.contains(_BuyerGroup.due))
                    Text(
                      'Дутуу ${_mnt(account.balance)}',
                      style: const TextStyle(
                        fontSize: 13,
                        color: errorInk,
                        fontWeight: FontWeight.w700,
                        fontFeatures: _figures,
                      ),
                    ),
                  if (account.review > 0)
                    Text(
                      'Тулгах ${account.review}',
                      style: const TextStyle(
                        fontSize: 13,
                        color: warningInk,
                        fontWeight: FontWeight.w700,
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

  @override
  Widget build(BuildContext context) {
    final matches = accounts
        .where((a) => a.search.contains(widget.query))
        .toList();
    final visible = matches.where((a) => a.groups.contains(group)).toList()
      ..sort(compare);
    final current = visible.where((a) => a.key == selected).firstOrNull;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        summary(visible),
        const SizedBox(height: 10),
        filters(matches),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final split =
            constraints.maxWidth >= 820 && constraints.maxHeight >= 420;
        if (!split && current != null) return details(current, back: true);
        final active = split ? current ?? visible.firstOrNull : null;
        final list = ListView.builder(
          primary: false,
          key: ValueKey((widget.query, group, sort)),
          itemCount: visible.length + 1,
          itemBuilder: (context, i) {
            if (i == 0)
              return Column(
                children: [
                  if (!split) header,
                  sortMenu(),
                  if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        accounts.isEmpty
                            ? 'Энэ салбарт хүргэгдсэн борлуулалт алга.'
                            : 'Хайлт болон ангилалд тохирох харилцагч алга.',
                        style: const TextStyle(color: muted),
                      ),
                    ),
                ],
              );
            final account = visible[i - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: buyerRow(account, active == account),
            );
          },
        );
        if (!split) return list;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 10),
            Expanded(
              child: Row(
                children: [
                  Expanded(flex: 4, child: list),
                  if (active != null) ...[
                    const SizedBox(width: 14),
                    Expanded(flex: 6, child: details(active, back: false)),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget contactField(String label, String value, IconData icon) => Tooltip(
    message: '$label хуулах',
    child: TextButton.icon(
      onPressed: () async {
        try {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) _notice(context, '$label хууллаа.');
        } catch (_) {
          if (mounted) _notice(context, 'Хуулж чадсангүй.', failed: true);
        }
      },
      icon: Icon(icon, size: 16),
      label: Text(value),
      style: TextButton.styleFrom(
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        backgroundColor: inputSurface,
        minimumSize: const Size(36, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
  );

  Widget profile(_BuyerAccount account, bool back) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (back)
          TextButton.icon(
            onPressed: () => setState(() => selected = null),
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Жагсаалт руу буцах'),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                account.name,
                style: const TextStyle(
                  color: ink,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (account.buyer != null) ...[
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: () => widget.onCustomer(account.buyer!),
                icon: const Icon(Icons.add_shopping_cart, size: 18),
                label: const Text('Борлуулах'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Сүүлийн худалдан авалт · ${_displayApiDate(account.last)}',
          style: const TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (account.contact != null)
              contactField(
                'Холбоо барих хүний нэр',
                account.contact!,
                Icons.person_outline,
              ),
            if (account.phone != null)
              contactField(
                'Утасны дугаар',
                account.phone!,
                Icons.phone_outlined,
              ),
            if (account.email != null)
              contactField('Имэйл', account.email!, Icons.mail_outline),
            if (account.registration != null)
              contactField(
                'Регистрийн дугаар',
                account.registration!,
                Icons.badge_outlined,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: [
            Text(
              'Худалдан авалт ${_mnt(account.total)}',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: ink,
                fontFeatures: _figures,
              ),
            ),
            if (account.paid != null)
              Text(
                'Төлсөн ${_mnt(account.paid)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _checkoutGreen,
                  fontFeatures: _figures,
                ),
              ),
            Text(
              'Авлага ${_mnt(account.balance)}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: account.groups.contains(_BuyerGroup.due)
                    ? errorInk
                    : muted,
                fontFeatures: _figures,
              ),
            ),
            if (account.review > 0)
              Text(
                '${account.review} баримтын үлдэгдлийг тулгана',
                style: const TextStyle(color: warningInk, fontSize: 13),
              ),
            if (account.missingTotals > 0)
              Text(
                '${account.missingTotals} баримтын дүн тодорхойгүй',
                style: const TextStyle(color: warningInk, fontSize: 13),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Баримтын түүх · ${account.invoices.length}',
          style: const TextStyle(fontWeight: FontWeight.w700, color: ink),
        ),
      ],
    ),
  );

  Widget details(_BuyerAccount account, {required bool back}) => Material(
    color: panelColor,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: lineColor),
    ),
    clipBehavior: Clip.antiAlias,
    child: ListView.separated(
      primary: false,
      key: ValueKey('history-${account.key}'),
      itemCount: account.invoices.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        if (i == 0) return profile(account, back);
        final invoice = account.invoices[i - 1];
        final linked = _field(invoice.row, ['id']) != null;
        return InkWell(
          onTap: linked ? () => widget.onInvoice(invoice.row) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        invoice.number,
                        style: TextStyle(
                          color: linked ? green : ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      _mnt(invoice.total),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontFeatures: _figures,
                      ),
                    ),
                    if (linked)
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: muted,
                        size: 18,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _displayApiDate(invoice.date),
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                    _PaymentBadge(invoice.payment),
                    if (invoice.row['is_loan'] == true)
                      const Text(
                        'Зээл',
                        style: TextStyle(
                          color: violet,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (invoice.payment.state != PaymentState.paid)
                      Text(
                        'Дутуу ${_mnt(invoice.due)}',
                        style: TextStyle(
                          color: invoice.due == null ? muted : errorInk,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
