part of '../main.dart';

extension _InvoiceFilters on _ZarlagaInvoicePageState {
  bool withinDates(StockRow row) {
    final range = dateRange;
    if (range == null) return true;
    final day = reportInvoiceDay(row);
    return day != null &&
        day.compareTo(loanDate(range.start)) >= 0 &&
        day.compareTo(loanDate(range.end)) <= 0;
  }

  InvoicePayment paymentFor(StockRow row) {
    if (_delivered(row)) return payments.payment(row);
    return payments.register?.payment(row, shared: payments.shared) ??
        InvoicePayment.read(row);
  }

  Future<void> _choosePeriod(String id) async {
    final scope = revision;
    final now = loanToday();
    final today = DateTime(now.year, now.month, now.day);
    DateTimeRange? next;
    if (id == 'custom') {
      next = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
        initialDateRange: dateRange,
        currentDate: today,
        helpText: 'Баримтын огноо',
        saveText: 'Шүүх',
        cancelText: 'Болих',
        confirmText: 'Шүүх',
      );
      if (next == null || !mounted || scope != revision) return;
    } else if (id != 'all') {
      final end = id == 'yesterday'
          ? DateTime(today.year, today.month, today.day - 1)
          : today;
      final days = int.tryParse(id) ?? 1;
      next = DateTimeRange(
        start: DateTime(end.year, end.month, end.day - days + 1),
        end: end,
      );
    }
    changeProducts(() {
      dateRange = next;
      rangePreset = id;
    });
  }

  List<Widget> invoiceFilterControls() {
    final period = dateRange;
    final categories = invoiceCategories.options;
    final categoryTitle = switch (selectedCategory) {
      final String id => categories[id] ?? 'Сонгосон ангилал',
      _ when productIndex.busy => 'Ангилал татаж байна…',
      _ when categories.length == 1 => 'Ангиллын мэдээлэл алга',
      _ => 'Ангилал',
    };
    final dates = period == null
        ? 'Огноо'
        : period.start == period.end
        ? loanDate(period.start)
        : '${loanDate(period.start)} – ${loanDate(period.end)}';
    Widget menu(
      String key,
      IconData icon,
      String title,
      Map<String, String> options,
      ValueChanged<String> action, {
      required bool selected,
    }) => _PosSelect<String>(
      key: ValueKey('invoice-$key'),
      icon: icon,
      caption: title,
      options: options,
      value: switch (key) {
        'status' => selectedStatus ?? 'all',
        'payment' => filter?.name ?? 'all',
        'category' => selectedCategory ?? 'all',
        _ => period == null ? 'all' : rangePreset,
      },
      optionKey: (v) => ValueKey('invoice-$key-$v'),
      highlight: selected,
      onChanged: options.length > 1 || selected ? action : null,
    );
    const statuses = {
      'all': 'Бүх төлөв',
      ..._ZarlagaInvoicePageState.labels,
      'LOCAL': 'Энэ компьютер',
    };
    return [
      if (!deliveredOnly)
        menu(
          'status',
          Icons.local_shipping_outlined,
          statuses[selectedStatus] ?? 'Төлөв',
          statuses,
          (v) => changeProducts(() => selectedStatus = v == 'all' ? null : v),
          selected: selectedStatus != null,
        ),
      menu(
        'dates',
        Icons.date_range_outlined,
        dates,
        const {
          'all': 'Бүх огноо',
          '1': 'Өнөөдөр',
          'yesterday': 'Өчигдөр',
          '7': 'Сүүлийн 7 хоног',
          '30': 'Сүүлийн 30 хоног',
          'custom': 'Хугацаа сонгох…',
        },
        _choosePeriod,
        selected: period != null,
      ),
      if (!deliveredOnly)
        menu(
          'payment',
          Icons.payments_outlined,
          filter?.label ?? 'Төлбөр',
          {
            'all': 'Бүх төлбөр',
            for (final p in PaymentState.values) p.name: p.label,
          },
          (v) => changeProducts(
            () => filter = v == 'all' ? null : PaymentState.values.byName(v),
          ),
          selected: filter != null,
        ),
      if (categories.length > 1 ||
          selectedCategory != null ||
          productIndex.busy ||
          productIndex.partial)
        menu(
          'category',
          Icons.category_outlined,
          categoryTitle,
          categories,
          (v) => changeProducts(() {
            selectedCategory = v == 'all' ? null : v;
          }),
          selected: selectedCategory != null,
        ),
      if (selectedStatus != null ||
          selectedCategory != null ||
          period != null ||
          filter != null ||
          search.isNotEmpty)
        IconButton(
          key: const ValueKey('invoice-reset'),
          tooltip: 'Шүүлтүүр арилгах',
          icon: const Icon(Icons.filter_alt_off_outlined),
          onPressed: () => changeProducts(() {
            dateRange = null;
            rangePreset = 'all';
            selectedStatus = null;
            selectedCategory = null;
            filter = null;
            searchController.clear();
            search = '';
          }),
        ),
    ];
  }
}
