part of '../main.dart';

extension _ProductText on Product {
  String get secondName {
    final seen = {name.trim().toLowerCase()};
    return [
      englishName,
      mongolianName,
    ].where((s) => s.isNotEmpty && seen.add(s.toLowerCase())).join(' · ');
  }

  String get bothNames =>
      [name, if (secondName.isNotEmpty) secondName].join(' · ');
  String get categoryLabel =>
      categoryName.isNotEmpty ? categoryName : categoryCode;
  String location({bool mn = true}) => [
    warehouseName,
    if (sectionName.isNotEmpty) '${mn ? "Хэсэг" : "Section"} $sectionName',
    if (shelfLabel.isNotEmpty) '${mn ? "Тавиур" : "Shelf"} $shelfLabel',
  ].where((s) => s.isNotEmpty).join(' · ');
}

String _productSummary(Iterable<Object?> parts) => parts
    .map((p) => p?.toString().trim() ?? '')
    .where((s) => s.isNotEmpty)
    .toSet()
    .join(' · ');

class _ProductCard extends StatelessWidget {
  final _ProductGroup group;
  Product get product => group.product;
  num get stock => group.branchQuantity;
  final VoidCallback onTap;
  final bool mongolian;
  final int inCart;
  final bool listMode;
  const _ProductCard({
    this.mongolian = true,
    this.inCart = 0,
    this.listMode = false,
    required this.group,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final selected = inCart > 0;
    final shell = context.findAncestorStateOfType<_PosShellState>();
    final expiry = StockExpiry(shell?._stockClock ?? DateTime.now());
    final nearest = expiry.nearest(group.lines);
    final warning = nearest == null
        ? null
        : _ExpiryWarning(expiry, nearest, mn: mongolian);
    final category = product.categoryLabel;
    final code = product.reference.isNotEmpty
        ? product.reference
        : product.barcode;
    final lots = group.lines
        .map((p) => p.lotNumber)
        .where((v) => v.isNotEmpty)
        .toSet();
    final locations = group.lines.map((p) => p.location(mn: mongolian)).toSet();
    final detail = group.multiple
        ? group.optionsLabel
        : _productSummary(['LOT ${lots.firstOrNull ?? "—"}', code]);
    final place = locations.length == 1
        ? locations.first
        : (mongolian
              ? '${locations.length} байршил'
              : '${locations.length} locations');
    final sub = product.secondName;
    final stockColor = stock <= 0
        ? errorInk
        : stock <= 5
        ? warningInk
        : _checkoutGreen;
    final amount = group.multiple
        ? (mongolian ? 'Сонгох' : 'Select')
        : '₮${_money(product.price.toDouble())}';
    final price = Text(
      amount,
      maxLines: 1,
      style: const TextStyle(
        fontSize: 16,
        color: ink,
        fontWeight: FontWeight.w800,
        fontFeatures: _figures,
      ),
    );
    final stockLabel = Text(
      '${mongolian ? "Үлдэгдэл" : "Stock"}: ${_stockText(stock)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: stockColor,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );
    final label = Text(
      product.name,
      maxLines: listMode ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: ink,
        height: 1.22,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
    );
    Widget line(String value, {Color color = muted, bool bold = false}) =>
        Tooltip(
          message: value,
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              height: 1.32,
              fontSize: 11.5,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        );
    final metadata = [
      if (sub.isNotEmpty) line(sub, color: ink),
      if (category.isNotEmpty) line(category, color: violet, bold: true),
      if (detail.isNotEmpty) line(detail, bold: true),
      if (group.multiple && lots.isNotEmpty)
        line(
          'LOT ${lots.take(3).join(", ")}${lots.length > 3 ? " +${lots.length - 3}" : ""}',
        ),
      if (place.isNotEmpty)
        Tooltip(
          message: locations.where((v) => v.isNotEmpty).join('\n'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.location_on_outlined, size: 13, color: green),
              const SizedBox(width: 3),
              Expanded(
                child: Text(
                  place,
                  overflow: TextOverflow.ellipsis,
                  maxLines: listMode ? 1 : 2,
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                    height: 1.27,
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
    final media = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFFF2F6F9),
        borderRadius: BorderRadius.circular(7),
      ),
      child: _ProductImage(
        imageUrl: StockPhotos.url(product),
        radius: 7,
        zoom: true,
      ),
    );
    final action = Container(
      height: 30,
      constraints: const BoxConstraints(minWidth: 30),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: selected ? green : activeSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected)
            Text(
              '$inCart',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          Icon(
            group.multiple ? Icons.chevron_right : Icons.add_rounded,
            color: selected ? Colors.white : green,
            size: 19,
          ),
        ],
      ),
    );
    return Material(
      color: panelColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(
          color: selected ? green : lineColor,
          width: selected ? 1.6 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: const Color(0x0F009775),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: listMode
              ? Row(
                  children: [
                    SizedBox.square(dimension: 54, child: media),
                    const SizedBox(width: 11),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          label,
                          ...metadata,
                          Row(
                            children: [
                              Flexible(child: stockLabel),
                              if (warning != null) ...[
                                const SizedBox(width: 6),
                                Flexible(child: warning),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(fit: BoxFit.scaleDown, child: price),
                      ),
                    ),
                    const SizedBox(width: 10),
                    action,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          media,
                          if (warning != null)
                            Positioned(
                              left: 5,
                              right: 5,
                              bottom: 4,
                              child: Align(
                                alignment: Alignment.bottomLeft,
                                child: warning,
                              ),
                            ),
                          Positioned(
                            left: 5,
                            top: 5,
                            right: product.imageUrl == null ? 5 : 30,
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: stock <= 0
                                      ? errorSurface
                                      : stock <= 5
                                      ? warningSurface
                                      : _checkoutLight,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  child: stockLabel,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    label,
                    ...metadata,
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: price,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        action,
                      ],
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

String _stockText(num quantity) => quantity == quantity.truncate()
    ? quantity.truncate().toString()
    : quantity.toString();

String _optionDescription(Product p) {
  final row = p.apiStock;
  return [
    row['color_name'],
    row['size_name'],
    row['weight'],
    row['unit_name'],
    p.categoryLabel,
    p.location(),
    if (p.barcode.isNotEmpty) p.barcode,
    if (p.lotNumber.isNotEmpty) 'Лот: ${p.lotNumber}',
    if (row['expiration_date'] != null)
      'Дуусах: ${_displayApiDate(row['expiration_date'])}',
  ].where((v) => v != null && v.toString().trim().isNotEmpty).join(' · ');
}

class _StockOptions extends StatefulWidget {
  const _StockOptions({required this.group, required this.query, this.shell});
  final _ProductGroup group;
  final String query;
  final _PosShellState? shell;
  @override
  State<_StockOptions> createState() => _StockOptionsState();
}

class _StockOptionsState extends State<_StockOptions> {
  late final search = TextEditingController(text: widget.query);
  bool stocked = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final matches = group.choices(search.text);
    final shell = widget.shell;
    final expiry = StockExpiry(shell?._stockClock ?? DateTime.now());
    final suggested = expiry.suggestions(
      matches,
      reserved: {
        if (shell != null)
          for (final item in shell.cart.entries)
            if (item.key >= 0 && item.key < shell.products.length)
              shell.products[item.key]: item.value,
      },
    );
    final options = [
      ...suggested,
      ...matches.where((p) => p.quantity > 0 && !suggested.contains(p)),
      if (!stocked) ...matches.where((p) => p.quantity <= 0),
    ];
    final product = group.product;
    final compact = MediaQuery.sizeOf(context).width < 740;
    final edge = compact ? 12.0 : 20.0;
    final stockFilter = FilterChip(
      label: const Text('Үлдэгдэлтэй'),
      selected: stocked,
      selectedColor: _checkoutLight,
      checkmarkColor: _checkoutGreen,
      labelStyle: TextStyle(
        color: stocked ? _checkoutGreen : muted,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      onSelected: (v) => setState(() => stocked = v),
    );
    final field = TextFormField(
      controller: search,
      autofocus: true,
      selectAllOnFocus: true,
      decoration: InputDecoration(
        isDense: true,
        hintText: compact
            ? 'Хувилбар, лот, код'
            : 'Хувилбар, агуулах, лот, баркодоор хайх',
        prefixIcon: _ScanButton(
          key: const ValueKey('scan-variant'),
          onCode: (code) => setState(() => search.text = code),
        ),
        suffixIcon: search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Хайлт арилгах',
                onPressed: () => setState(search.clear),
                icon: const Icon(Icons.close, size: 18),
              ),
      ),
      onChanged: (_) => setState(() {}),
      onFieldSubmitted: (value) {
        final choices = group
            .choices(value)
            .where((p) => !stocked || p.quantity > 0);
        if (choices.length == 1) Navigator.pop(context, choices.single);
      },
    );
    return AlertDialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: 860,
        height: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: _rail,
              child: Padding(
                padding: EdgeInsets.fromLTRB(edge, 14, 8, 14),
                child: Row(
                  children: [
                    if (!compact) ...[
                      Container(
                        width: 50,
                        height: 50,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: panelColor,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: _ProductImage(
                          imageUrl: StockPhotos.url(product),
                          shell: shell,
                          zoom: true,
                        ),
                      ),
                      const SizedBox(width: 13),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (product.secondName.isNotEmpty ||
                              product.categoryLabel.isNotEmpty)
                            Text(
                              _productSummary([
                                product.secondName,
                                product.categoryLabel,
                              ]),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          const SizedBox(height: 3),
                          Text(
                            '${group.optionsLabel}  ·  Нийт ${_stockText(group.branchQuantity)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _salesTint,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      tooltip: 'Хаах',
                      color: Colors.white,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(edge, 12, edge, 12),
              child: Row(
                children: [
                  Expanded(child: field),
                  if (!compact) ...[const SizedBox(width: 12), stockFilter],
                ],
              ),
            ),
            ColoredBox(
              color: deepSpaceMid,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: edge,
                  vertical: compact ? 1 : 9,
                ),
                child: DefaultTextStyle(
                  style: const TextStyle(
                    fontFamily: 'Segoe UI',
                    color: muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 5,
                        child: Text('Сонголт (${options.length})'),
                      ),
                      if (compact)
                        stockFilter
                      else ...[
                        const Expanded(
                          flex: 6,
                          child: Text('Агуулах · Хэсэг · Тавиур · Лот'),
                        ),
                        const SizedBox(
                          width: 92,
                          child: Text('Үлдэгдэл', textAlign: TextAlign.center),
                        ),
                        const SizedBox(
                          width: 118,
                          child: Text('Нэгж үнэ', textAlign: TextAlign.right),
                        ),
                        const SizedBox(width: 44),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: options.isEmpty
                  ? const Center(child: Text('Тохирох сонголт олдсонгүй.'))
                  : ListView.separated(
                      key: ValueKey((stocked, search.text)),
                      itemCount: options.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => _StockChoice(
                        product: options[i],
                        compact: compact,
                        suggested: suggested.contains(options[i]),
                        expiry: expiry,
                        shell: shell,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row always points to exactly one warehouse and one incoming invoice.
/// Two lots of the same variant stay independently selectable.
class _StockChoice extends StatelessWidget {
  const _StockChoice({
    required this.product,
    required this.compact,
    required this.suggested,
    required this.expiry,
    required this.shell,
  });
  final Product product;
  final bool compact;
  final bool suggested;
  final StockExpiry expiry;
  final _PosShellState? shell;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final row = p.apiStock;
    String combine(List<Object?> values) => values
        .map((v) => v?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toSet()
        .join(' · ');
    final variant = combine([
      row['variant_name'] ?? row['variantName'],
      row['color_name'] ?? row['color'],
      row['size_name'] ?? row['size'],
      row['weight'],
      row['unit_name'],
    ]);
    final codes = combine([
      row['variant_code'] ?? row['variantCode'],
      p.reference,
      p.barcode,
    ]);
    final label = variant.isNotEmpty
        ? variant
        : codes.isNotEmpty
        ? codes
        : (row['variant_id'] ?? p.name).toString();
    final location = combine([
      row['branch_name'],
      p.location().isEmpty ? row['warehouse_id'] : p.location(),
    ]);
    final lot = _stockLot(row).trim();
    final printed = _lotExpiry(row);
    final receipt = row['invoice_number'] ?? _orderInvoiceId(row);
    final available = p.quantity > 0;
    Widget info(String title, String detail, {bool secondary = false}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: secondary ? 13 : 14,
                color: ink,
                fontWeight: secondary ? FontWeight.w500 : FontWeight.w700,
              ),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                detail,
                style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
              ),
            ],
          ],
        );
    final photo = StockPhotos.url(p);
    final name = Row(
      children: [
        if (photo != null) ...[
          SizedBox.square(
            dimension: 44,
            child: _ProductImage(imageUrl: photo, shell: shell, zoom: true),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: info(label, variant.isEmpty || variant == codes ? '' : codes),
        ),
      ],
    );
    final warehouse = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        info(
          location.isEmpty ? 'Агуулах тодорхойгүй' : location,
          combine([
            'Лот: ${lot.isEmpty ? "—" : lot}',
            if (p.shelfLabel.isEmpty) 'Тавиур —',
            if (printed.isNotEmpty) 'Дуусах: $printed',
            if (receipt != null && receipt.toString().isNotEmpty) '№ $receipt',
          ]),
          secondary: true,
        ),
        if (suggested || StockExpiry.window(expiry.days(p)) != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 5,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (suggested)
                  const Tooltip(
                    message: 'Энэ хувилбарын үлдэгдэлтэй, хамгийн түрүүнд хугацаа дуусах лот',
                    child: Text(
                      'Эхэлж сонгох · FEFO',
                      style: TextStyle(
                        color: _checkoutGreen,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                _ExpiryWarning(expiry, p),
              ],
            ),
          ),
      ],
    );
    final stock = Container(
      constraints: const BoxConstraints(minWidth: 52, maxWidth: 85),
      decoration: BoxDecoration(
        color: available ? _checkoutLight : errorSurface,
        borderRadius: BorderRadius.circular(6),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          _stockText(p.quantity),
          semanticsLabel: 'Үлдэгдэл ${_stockText(p.quantity)}',
          style: TextStyle(
            color: available ? _checkoutGreen : errorInk,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            fontFeatures: _figures,
          ),
        ),
      ),
    );
    final price = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        '₮${_money(p.price.toDouble())}',
        style: const TextStyle(
          color: ink,
          fontSize: 14,
          fontWeight: FontWeight.w700,
          fontFeatures: _figures,
        ),
      ),
    );
    return Material(
      color: available ? panelColor : inputSurface,
      child: InkWell(
        onTap: () => Navigator.pop(context, p),
        hoverColor: activeSurface,
        focusColor: activeSurface,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 20,
            vertical: 14,
          ),
          child: Row(
            children: [
              if (compact) ...[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, const SizedBox(height: 6), warehouse],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 80,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [price, const SizedBox(height: 7), stock],
                  ),
                ),
              ] else ...[
                Expanded(
                  flex: 5,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 13),
                    child: name,
                  ),
                ),
                Expanded(flex: 6, child: warehouse),
                SizedBox(width: 92, child: Center(child: stock)),
                SizedBox(width: 118, child: price),
              ],
              Padding(
                padding: EdgeInsets.only(left: compact ? 6 : 15),
                child: Container(
                  width: 29,
                  height: 29,
                  decoration: BoxDecoration(
                    color: available ? activeSurface : lineColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.add_rounded,
                    size: 19,
                    color: available ? green : muted,
                    semanticLabel: 'Сонгох',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductImage extends StatelessWidget {
  final String? imageUrl;
  static const _placeholder = Center(
    child: Icon(Icons.inventory_2_outlined, color: Color(0xFF97AEBB), size: 29),
  );
  final double radius;
  final bool zoom;
  final _PosShellState? shell;
  const _ProductImage({
    required this.imageUrl,
    this.radius = 9,
    this.zoom = false,
    this.shell,
  });

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;
    if (url == null || !PhotoCatalog.allowed(url)) return _placeholder;
    final host = shell ?? context.findAncestorStateOfType<_PosShellState>();
    final directory = host?._imageDirectory;
    final offline = host?._offline ?? false;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: _StockPhotoView(
        key: ValueKey((url, offline, directory?.path)),
        url: url,
        offline: offline,
        directory: directory,
        zoom: zoom,
      ),
    );
  }
}

// The two prices are alternative offers. Only the active offer contributes
// to this invoice. Its tax breakdown never changes the other offer.
class _SalePrices {
  const _SalePrices({required this.withVat, required this.withoutVat});

  final double withVat;
  final double withoutVat;

  factory _SalePrices.catalog(Product product) {
    final base = product.price.toDouble();
    return _SalePrices(
      withVat: product.vatExempt
          ? base
          : double.parse((base * 1.1).toStringAsFixed(2)),
      withoutVat: base,
    );
  }

  static _SalePrices? fromDraft(Map line) {
    double? valid(dynamic value) =>
        value is num && value.isFinite && value >= 0 ? value.toDouble() : null;
    final gross = valid(line['priceWithVat']);
    final plain = valid(line['priceWithoutVat']);
    if (gross != null && plain != null) {
      return _SalePrices(withVat: gross, withoutVat: plain);
    }
    // Older drafts stored one net price, including fractional cents for
    // a manually entered VAT-inclusive price. Keep both historic choices.
    final old = valid(line['price']);
    if (old == null) return null;
    return _SalePrices(
      withVat: double.parse((old * 1.1).toStringAsFixed(2)),
      withoutVat: old,
    );
  }

  double charged(bool taxable) => taxable ? withVat : withoutVat;
  double net(bool taxable) => taxable ? withVat / 1.1 : withoutVat;
}

class _SalePriceDialog extends StatefulWidget {
  const _SalePriceDialog({
    required this.product,
    required this.prices,
    required this.withVat,
  });
  final Product product;
  final _SalePrices prices;
  final bool withVat;
  @override
  State<_SalePriceDialog> createState() => _SalePriceDialogState();
}

class _SalePriceDialogState extends State<_SalePriceDialog> {
  final form = GlobalKey<FormState>();
  late final gross = TextEditingController(
    text: widget.prices.withVat.toStringAsFixed(2),
  );
  late final plain = TextEditingController(
    text: widget.prices.withoutVat.toStringAsFixed(2),
  );

  String? validate(String? value) {
    final text = value?.trim() ?? '';
    final number = double.tryParse(text);
    return RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text) &&
            number != null &&
            number.isFinite
        ? null
        : 'Үнийг хоёр хүртэл орны нарийвчлалтай оруулна уу.';
  }

  void submit() {
    if (!form.currentState!.validate()) return;
    Navigator.pop(
      context,
      _SalePrices(
        withVat: widget.product.vatExempt
            ? widget.prices.withVat
            : double.parse(gross.text.trim()),
        withoutVat:
            plain.text.trim() == widget.prices.withoutVat.toStringAsFixed(2)
            ? widget.prices.withoutVat
            : double.parse(plain.text.trim()),
      ),
    );
  }

  @override
  void dispose() {
    gross.dispose();
    plain.dispose();
    super.dispose();
  }

  Widget priceField(bool taxable) {
    final active = taxable == widget.withVat;
    return TextFormField(
      controller: taxable ? gross : plain,
      autofocus: active,
      selectAllOnFocus: true,
      decoration: InputDecoration(
        labelText: taxable ? 'НӨАТ-тай нэгж үнэ (₮)' : 'НӨАТ-гүй нэгж үнэ (₮)',
        suffixIcon: active
            ? const Tooltip(
                message: 'Энэ баримтад ашиглах үнэ',
                child: Icon(Icons.check_circle_rounded, color: green, size: 20),
              )
            : null,
      ),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onFieldSubmitted: (_) => submit(),
      validator: validate,
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Борлуулах үнэ засах'),
    scrollable: true,
    content: SizedBox(
      width: 390,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.product.name),
            const SizedBox(height: 8),
            Text(
              widget.product.vatExempt ? 'Энэ бараа НӨАТ-аас чөлөөлөгдсөн.' : 'Хоёр үнийг тусад нь оруулна уу. Зөв тэмдэгтэй үнэ энэ баримтад үйлчилнэ.',
              style: const TextStyle(color: muted, fontSize: 13),
            ),
            if (!widget.product.vatExempt) ...[
              const SizedBox(height: 18),
              priceField(true),
            ],
            const SizedBox(height: 18),
            priceField(false),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Болих'),
      ),
      TextButton(
        onPressed: () {
          final initial = _SalePrices.catalog(widget.product);
          gross.text = initial.withVat.toStringAsFixed(2);
          plain.text = initial.withoutVat.toStringAsFixed(2);
        },
        child: const Text('Үндсэн үнэ'),
      ),
      FilledButton(onPressed: submit, child: const Text('Хэрэглэх')),
    ],
  );
}

class _CartLine extends StatelessWidget {
  final Product product;
  final bool highlighted, withVat;
  final int quantity;
  num get stock => product.quantity;
  final double price;
  final VoidCallback? editPrice;
  final VoidCallback onMinus, onPlus;
  final _DispatchFields? fields;
  final ValueChanged<_DispatchFields>? editFields;
  final String note;
  final ValueChanged<String> onNoteChanged;
  const _CartLine({
    super.key,
    required this.highlighted,
    required this.withVat,
    required this.product,
    required this.quantity,
    required this.price,
    required this.editPrice,
    required this.onMinus,
    required this.onPlus,
    required this.note,
    required this.fields,
    required this.editFields,
    required this.onNoteChanged,
  });
  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 180),
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: highlighted ? activeSurface : panelColor,
      border: Border.all(color: highlighted ? green : lineColor),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: deepSpaceMid,
                borderRadius: BorderRadius.circular(9),
              ),
              child: _ProductImage(
                imageUrl: StockPhotos.url(product),
                radius: 9,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: const TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  if (product.secondName.isNotEmpty)
                    Text(
                      product.secondName,
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  Text(
                    _productSummary([
                      product.categoryLabel,
                      _receiptVariant(product.apiStock),
                    ]),
                    style: const TextStyle(color: muted, fontSize: 10),
                  ),
                  if (product.locationLabel.isNotEmpty)
                    Text(
                      product.location(),
                      style: const TextStyle(color: green, fontSize: 11),
                    ),
                  _ExpiryWarning(
                    StockExpiry(
                      context
                              .findAncestorStateOfType<_PosShellState>()
                              ?._stockClock ??
                          DateTime.now(),
                    ),
                    product,
                    printedDate: fields?.expiry,
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            IconButton(
              onPressed: onMinus,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              icon: const Icon(
                Icons.remove_circle_outline,
                size: 22,
                color: muted,
              ),
            ),
            Text(
              '$quantity',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                fontFeatures: _figures,
              ),
            ),
            IconButton(
              onPressed: onPlus,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              icon: const Icon(
                Icons.add_circle_outline,
                size: 22,
                color: green,
              ),
            ),
          ],
        ),
        if (quantity > stock)
          Container(
            margin: const EdgeInsets.only(top: 5),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: warningSurface,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: warningInk,
                  size: 17,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Сөрөг үлдэгдэл · ${_stockText(stock)} → ${_stockText(stock - quantity)}',
                        style: const TextStyle(
                          color: warningInk,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if ((_orderInvoiceId(product.apiStock)?.toString() ?? '')
                          .isEmpty)
                        const Text(
                          'Синк хийхэд NEG-STOCK падаан үүсэж болно.',
                          style: TextStyle(color: warningInk, fontSize: 11),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: editPrice,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label: Text(
                    '${withVat ? 'НӨАТ-тай' : 'НӨАТ-гүй'} ₮${_receiptMoney(price)}',
                  ),
                ),
              ),
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '₮${_receiptMoney(price * quantity)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: ink,
                    fontSize: 16,
                    fontFeatures: _figures,
                  ),
                ),
              ),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: _DispatchFieldsButton(
            stockLot: _stockLot(product.apiStock),
            stockDate: _lotExpiry(product.apiStock),
            fields: fields,
            onChanged: editFields,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          key: ValueKey(_stockLineKey(product.apiStock)),
          initialValue: note,
          style: const TextStyle(fontSize: 13),
          onChanged: onNoteChanged,
          decoration: const InputDecoration(
            isDense: true,
            hintText: 'Мөрийн тэмдэглэл',
            hintStyle: TextStyle(fontSize: 12, color: muted),
            prefixIconConstraints: BoxConstraints(minWidth: 28, minHeight: 30),
            prefixIcon: Icon(Icons.notes_outlined, size: 15),
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          ),
        ),
      ],
    ),
  );
}
