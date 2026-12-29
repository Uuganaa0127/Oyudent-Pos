part of '../main.dart';

String _receiptText(Iterable<dynamic> values) => values
    .where((v) => v is String || v is num)
    .map((v) => v.toString().trim())
    .firstWhere((s) => s.isNotEmpty, orElse: () => '');

String _receiptSeller(Map? branch) {
  final owner = branch?['company'];
  return _receiptText([
    branch?['name'],
    branch?['mn_name'],
    branch?['mnName'],
    branch?['branch_name'],
    branch?['branchName'],
    branch?['company_name'],
    branch?['companyName'],
    if (owner is Map) owner['name'],
    '—',
  ]);
}

Future<String> _buyerPhone(
  OyudentApi api, {
  Map? company,
  Map? order,
  Map? summary,
  String? buyerId,
}) async {
  final embedded = order?['company'];
  final phone = _receiptText([
    receiptPhone(order),
    if (embedded is Map) receiptPhone(embedded),
    receiptPhone(summary),
    receiptPhone(company),
  ]);
  if (phone.isNotEmpty) return phone;
  final id = _receiptText([
    buyerId,
    order?['company_id'],
    order?['companyId'],
    if (embedded is Map) embedded['id'],
    summary?['company_id'],
    company?['id'],
  ]);
  final register = _receiptText([
    order?['company_register_number'],
    summary?['company_register_number'],
    company?['register_number'],
  ]);
  if (id.isEmpty && register.isEmpty) return '';
  try {
    final key = id.isEmpty ? 'register_number' : 'id';
    final query = Uri(
      queryParameters: {
        'no_paginate': '1',
        '$key[eq]': id.isEmpty ? register : id,
      },
    ).query;
    final body = await api.get(
      '/company/list?$query',
      limit: const Duration(seconds: 6),
    );
    final matches = _asMapList(body)
        .where(
          (row) => id.isNotEmpty
              ? _receiptText([row['id'], row['company_id']]) == id
              : _receiptText([row['register_number'], row['registerNumber']]) ==
                    register,
        )
        .toList();
    if (matches.length == 1) return receiptPhone(matches.single);
  } on Exception {
    // The phone can also be entered in the receipt preview.
  }
  return '';
}

class _Receipt {
  const _Receipt({
    required this.includeVat,
    required String title,
    required this.number,
    required String seller,
    required this.buyer,
    required this.date,
    required this.lines,
    required this.tax,
    required this.total,
    String account = '',
    this.register = '',
    this.phone = '',
    this.note = '',
    this.discount = 0,
  }) : title = includeVat ? title : settlementSheetTitle,
       seller = includeVat ? seller : '',
       account = includeVat ? account : '';
  final bool includeVat;
  final String title,
      number,
      seller,
      buyer,
      date,
      account,
      register,
      phone,
      note;
  final List<Map<String, dynamic>> lines;
  final double tax, total, discount;
  StockRow toLocal(String? override) => {
    'includeVat': includeVat,
    'title': title,
    'number': number,
    'seller': seller,
    'buyer': buyer,
    'phone': override ?? phone,
    'date': date,
    'register': register,
    'account': account,
    'lines': lines,
    'tax': tax,
    'total': total,
    'note': note,
    'discount': discount,
  };
  factory _Receipt.local(StockRow row) => _Receipt(
    includeVat: row['includeVat'],
    title: row['title'],
    number: row['number'],
    seller: row['seller'],
    buyer: row['buyer'],
    phone: row['phone'],
    date: row['date'],
    register: row['register'],
    account: row['account'],
    lines: (row['lines'] as List).cast<StockRow>(),
    tax: (row['tax'] as num).toDouble(),
    total: (row['total'] as num).toDouble(),
    note: row['note'],
    discount: (row['discount'] as num).toDouble(),
  );
  String get heading =>
      '${includeVat ? 'ЗАРЛАГЫН БАРИМТ' : settlementSheetTitle} № $number';
  String get sellerBlock => includeVat ? '$seller\n$date' : 'Огноо: $date';
  String buyerBlock(String? override) => [
    'Худалдан авагч: $buyer',
    if (register.isNotEmpty) 'Регистрийн №: $register',
    'Утас: ${_receiptText([override, phone, '__________'])}',
  ].join('\n');
  factory _Receipt.saved(
    Map<String, dynamic> order, {
    required String seller,
    required String buyerPhone,
  }) {
    final tax = _orderNumber(order['tax']);
    return _Receipt(
      includeVat: receiptIncludesVat(order),
      title: 'Зарлагын баримт',
      number: (order['invoice_number'] ?? order['invoiceNumber'] ?? order['id'])
          .toString(),
      seller: seller,
      buyer: receiptBuyerName(order),
      date: _displayApiDate(order['invoice_date'] ?? order['invoiceDate']),
      phone: buyerPhone,
      register: receiptBuyerRegister(order),
      account: (order['vat_bank_account_number'] ?? '').toString(),
      note: (order['note'] ?? '').toString(),
      lines: [
        for (final r in _asMapList(order['items']))
          {
            'name': r['product_name'] ?? r['name'] ?? 'Бараа',
            'variant': _receiptVariant(r),
            'unit': r['unit_name'] ?? r['unit_of_measure'],
            'code': r['sku'] ?? r['variant_code'] ?? r['product_code'],
            'lot': _readDispatchNote(r['note']).fields.lot ?? _stockLot(r),
            'expiry':
                _readDispatchNote(r['note']).fields.expiry ?? _lotExpiry(r),
            'quantity': r['quantity'],
            'unitPrice':
                r['net_unit_price'] ??
                (_orderNumber(r['gross_unit_price'] ?? r['unit_price']) -
                    (_orderNumber(r['quantity']) > 0
                        ? _orderNumber(r['tax']) / _orderNumber(r['quantity'])
                        : 0)),
          },
      ],
      tax: tax,
      discount: _orderNumber(order['discount']),
      total: _orderNumber(
        order['total_gross'] ?? order['total_amount'] ?? order['total'],
      ),
    );
  }
}

String _receiptMoney(num value) {
  final parts = value.toStringAsFixed(2).split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ' ',
  );
  return parts.last == '00' ? whole : '$whole.${parts.last}';
}

class _ReceiptPage {
  const _ReceiptPage(this.png, this.rgb, this.width, this.height);
  final Uint8List png, rgb;
  final int width, height;
}

enum _PaperLayout {
  halfSheet('½ A4 · Дээд тал', 595, 842, 421),
  cutSheet('A5 · Хөндлөн', 595, 420, 420),
  portrait('A4 · Босоо', 595, 842, 842),
  landscape('A4 · Хөндлөн', 842, 595, 595);

  const _PaperLayout(this.label, this.width, this.height, this.formHeight);
  final String label;
  final double width, height, formHeight;
  bool get rotated => width > height;
}

String _receiptVariant(Map<String, dynamic> row) =>
    [row['variant_name'], row['color_name'], row['size_name'], row['weight']]
        .where((v) => v != null && v.toString().trim().isNotEmpty)
        .map((v) => v.toString())
        .toSet()
        .join(' · ');

Future<List<_ReceiptPage>> _renderReceipt(
  _Receipt doc,
  _PaperLayout paper, {
  String? phoneOverride,
}) async {
  const margin = 19.0, scale = 2.0;
  const black = Color(0xff171717), gray = Color(0xff4b4b4b);
  final width = paper.width - 2 * margin;
  final bottom = paper.formHeight - 20;
  final edges = <double>[margin];
  for (final share in [0.035, .244, .085, .069, .088, .128, .055, .137, .159]) {
    edges.add(edges.last + width * share);
  }
  final pages = <_ReceiptPage>[];
  late Canvas canvas;
  late ui.PictureRecorder recorder;
  double y = 0;
  TextPainter layout(
    String text,
    double w,
    double size, {
    bool bold = false,
    TextAlign align = TextAlign.left,
    Color color = black,
  }) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          height: 1.12,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(minWidth: w, maxWidth: w);
  }

  double write(
    String text,
    double x,
    double top,
    double w,
    double size, {
    bool bold = false,
    TextAlign align = TextAlign.left,
    Color color = black,
  }) {
    final p = layout(text, w, size, bold: bold, align: align, color: color);
    p.paint(canvas, Offset(x, top));
    final height = p.height;
    p.dispose();
    return height;
  }

  void line(double x1, double y1, double x2, double y2) {
    canvas.drawLine(
      Offset(x1, y1),
      Offset(x2, y2),
      Paint()
        ..color = gray
        ..strokeWidth = .55,
    );
  }

  void cell(
    int first,
    int end,
    double top,
    double h,
    String text, {
    bool heading = false,
    bool bold = false,
    TextAlign align = TextAlign.center,
  }) {
    final rect = Rect.fromLTRB(edges[first], top, edges[end], top + h);
    if (heading)
      canvas.drawRect(rect, Paint()..color = const Color(0xfff1f1f1));
    canvas.drawRect(
      rect,
      Paint()
        ..color = gray
        ..strokeWidth = .55
        ..style = PaintingStyle.stroke,
    );
    final p = layout(
      text,
      rect.width - 4,
      heading ? 7.5 : 8.5,
      bold: bold || heading,
      align: align,
    );
    canvas.save();
    canvas.clipRect(rect);
    p.paint(canvas, Offset(rect.left + 2, top + (h - p.height) / 2));
    canvas.restore();
    p.dispose();
  }

  void heading() {
    const labels = [
      '№',
      'Материал, үнэт зүйлийн нэр, зэрэг, дугаар',
      'Код / савлагаа',
      'Хэмжих нэгж',
      'Дуусах хугацаа',
      'Лот дугаар',
    ];
    for (var i = 0; i < labels.length; i++) {
      cell(i, i + 1, y, 30, labels[i], heading: true);
    }
    cell(6, 9, y, 14, 'Худалдах', heading: true);
    for (var i = 0; i < 3; i++) {
      cell(
        6 + i,
        7 + i,
        y + 14,
        16,
        ['Тоо', 'Нэгж үнэ', 'Нийт дүн'][i],
        heading: true,
      );
    }
    y += 30;
  }

  void start({required bool first}) {
    recorder = ui.PictureRecorder();
    canvas = Canvas(recorder)..scale(scale);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, paper.width, paper.height),
      Paint()..color = Colors.white,
    );
    y = margin;
    if (first && doc.includeVat)
      y +=
          write(
            'Сангийн сайдын 2017 оны 12 дугаар сарын 05-ны өдрийн 347 тоот тушаалын хавсралт',
            margin,
            y,
            width,
            7,
            align: TextAlign.center,
            color: gray,
          ) +
          6;
    y +=
        write(
          doc.heading,
          margin,
          y,
          width,
          13,
          bold: true,
          align: TextAlign.center,
        ) +
        4;
    if (first) {
      if (doc.includeVat && doc.title != 'Зарлагын баримт')
        y += write(doc.title, margin, y, width, 8, align: TextAlign.center) + 3;
      final half = (width - 14) / 2;
      final a = write(doc.sellerBlock, margin, y, half, 9, bold: true);
      final b = write(
        doc.buyerBlock(phoneOverride),
        margin + half + 14,
        y,
        half,
        9,
      );
      y += math.max(a, b) + 6;
    }
  }

  Future<void> finish() async {
    write(
      'Хуудас ${pages.length + 1}',
      margin,
      bottom + 3,
      width,
      7,
      align: TextAlign.right,
      color: gray,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (paper.width * scale).round(),
      (paper.height * scale).round(),
    );
    picture.dispose();
    try {
      final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
          .buffer
          .asUint8List();
      final rgb = Uint8List(raw.length ~/ 4 * 3);
      for (int i = 0, j = 0; i < raw.length; i += 4) {
        rgb[j++] = raw[i];
        rgb[j++] = raw[i + 1];
        rgb[j++] = raw[i + 2];
      }
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
      pages.add(
        _ReceiptPage(
          png,
          Uint8List.fromList(zlib.encode(rgb)),
          image.width,
          image.height,
        ),
      );
    } finally {
      image.dispose();
    }
  }

  Future<void> nextPage({bool table = false}) async {
    await finish();
    start(first: false);
    if (table) heading();
  }

  start(first: true);
  heading();
  int rowsOnPage = 0;
  for (final (index, row) in doc.lines.indexed) {
    final qty = _orderNumber(row['quantity']),
        price = _orderNumber(row['unitPrice']);
    final values = [
      '${index + 1}',
      [
        row['name'],
        row['variant'],
      ].where((v) => v != null && v.toString().trim().isNotEmpty).join(' · '),
      row['code'] ?? '',
      row['unit'] ?? '',
      row['expiry'] ?? '',
      row['lot'] ?? '',
      _receiptMoney(qty),
      _receiptMoney(price),
      _receiptMoney(qty * price),
    ];
    final painters = [
      for (var i = 0; i < 9; i++)
        layout(
          values[i].toString(),
          edges[i + 1] - edges[i] - 4,
          8.5,
          align: i >= 6
              ? TextAlign.right
              : i == 1
              ? TextAlign.left
              : TextAlign.center,
        ),
    ];
    final rowHeight = painters.fold(0.0, (h, p) => math.max(h, p.height));
    final lineHeight = painters.first.preferredLineHeight.ceilToDouble() + 1;
    if (y + rowHeight + 4 > bottom && rowsOnPage > 0) {
      await nextPage(table: true);
      rowsOnPage = 0;
    }
    double offset = 0;
    do {
      final available = bottom - y - 4;
      if (available < lineHeight) {
        await nextPage(table: true);
        rowsOnPage = 0;
        continue;
      }
      final remaining = rowHeight - offset;
      final slice = remaining <= available
          ? remaining
          : (available / lineHeight).floor() * lineHeight;
      final h = math.max(14.0, slice + 4);
      for (var i = 0; i < 9; i++) {
        final rect = Rect.fromLTRB(edges[i], y, edges[i + 1], y + h);
        canvas.drawRect(
          rect,
          Paint()
            ..color = gray
            ..strokeWidth = .55
            ..style = PaintingStyle.stroke,
        );
        canvas.save();
        canvas.clipRect(
          Rect.fromLTRB(rect.left, y + 2, rect.right, y + 2 + slice),
        );
        painters[i].paint(canvas, Offset(rect.left + 2, y + 2 - offset));
        canvas.restore();
      }
      y += h;
      rowsOnPage++;
      offset += slice;
    } while (offset < rowHeight);
    for (final p in painters) {
      p.dispose();
    }
  }
  final showTax = doc.includeVat && doc.tax != 0;
  final totalsHeight = 17.0 + (showTax ? 24 : 0) + (doc.discount != 0 ? 12 : 0);
  final signaturesHeight = doc.includeVat ? 52.0 : 26.0;
  if (pages.isEmpty) {
    while (rowsOnPage < 10 &&
        y + 14 + totalsHeight + signaturesHeight <= bottom) {
      for (var i = 0; i < 9; i++) {
        cell(i, i + 1, y, 14, i == 0 ? '${rowsOnPage + 1}' : '');
      }
      rowsOnPage++;
      y += 14;
    }
  }
  if (y + totalsHeight > bottom) await nextPage();
  void totalLine(String label, double amount, {bool grand = false}) {
    final h = grand ? 17.0 : 12.0;
    cell(0, 8, y, h, label, bold: grand, align: TextAlign.right);
    cell(
      8,
      9,
      y,
      h,
      _receiptMoney(amount),
      bold: grand,
      align: TextAlign.right,
    );
    y += h;
  }

  if (showTax) totalLine('Завсрын дүн', doc.total - doc.tax + doc.discount);
  if (doc.discount != 0) totalLine('Хөнгөлөлт', -doc.discount);
  if (showTax) totalLine('НӨАТ', doc.tax);
  totalLine('Нийт төлөх (₮)', doc.total, grand: true);
  if (y + signaturesHeight > bottom) await nextPage();
  y += 7;
  for (final label in [
    if (doc.includeVat) 'Хүлээлгэн өгсөн эд хариуцагч',
    'Хүлээн авагч',
    if (doc.includeVat) 'Шалгасан нягтлан бодогч',
  ]) {
    write(label, margin, y, width * .53, 8, align: TextAlign.right);
    line(margin + width * .55, y + 9, margin + width * .83, y + 9);
    y += 13;
  }
  for (final text in [
    if (doc.account.isNotEmpty) 'Төлбөр төлөх данс: ${doc.account}',
    if (doc.note.isNotEmpty) 'Тэмдэглэл: ${doc.note}',
  ]) {
    final p = layout(text, width, 8.5);
    double offset = 0;
    while (offset < p.height) {
      if (bottom - y < 15) await nextPage();
      final h = math.min(p.height - offset, bottom - y);
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(margin, y, width, h));
      p.paint(canvas, Offset(margin, y - offset));
      canvas.restore();
      offset += h;
      y += h + 3;
    }
    p.dispose();
  }
  await finish();
  return pages;
}

Uint8List _receiptPdf(List<_ReceiptPage> pages) {
  final out = BytesBuilder(copy: false), offsets = <int>[0];
  void text(String s) => out.add(ascii.encode(s));
  void object(int id, void Function() body) {
    offsets.add(out.length);
    text('$id 0 obj\n');
    body();
    text('\nendobj\n');
  }

  text('%PDF-1.4\n');
  object(1, () => text('<< /Type /Catalog /Pages 2 0 R >>'));
  object(
    2,
    () => text(
      '<< /Type /Pages /Count ${pages.length} /Kids [${[for (var i = 0; i < pages.length; i++) "${3 + 3 * i} 0 R"].join(" ")}] >>',
    ),
  );
  for (final (i, page) in pages.indexed) {
    final id = 3 + i * 3, w = page.width ~/ 2, h = page.height ~/ 2;
    object(
      id,
      () => text(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] /Resources << /XObject << /Im ${id + 1} 0 R >> >> /Contents ${id + 2} 0 R >>',
      ),
    );
    object(id + 1, () {
      text(
        '<< /Type /XObject /Subtype /Image /Width ${page.width} /Height ${page.height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Length ${page.rgb.length} >>\nstream\n',
      );
      out.add(page.rgb);
      text('\nendstream');
    });
    final draw = 'q $w 0 0 $h 0 0 cm /Im Do Q\n';
    object(
      id + 2,
      () => text('<< /Length ${draw.length} >>\nstream\n${draw}endstream'),
    );
  }
  final pos = out.length;
  text('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
  for (final n in offsets.skip(1)) {
    text('${n.toString().padLeft(10, "0")} 00000 n \n');
  }
  text(
    'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$pos\n%%EOF\n',
  );
  return out.toBytes();
}

class _ReceiptPreview extends StatefulWidget {
  const _ReceiptPreview(
    this.doc, {
    this.checkout = false,
    this.beforeOutput,
    this.onPhone,
  });
  final ValueChanged<String?>? onPhone;
  final _Receipt doc;
  final bool checkout;
  final Future<void> Function()? beforeOutput;
  @override
  State<_ReceiptPreview> createState() => _ReceiptPreviewState();
}

class _ReceiptPreviewState extends State<_ReceiptPreview> {
  var paper = _PaperLayout.halfSheet;
  bool busy = false;
  String? feedback;
  String? phoneOverride;
  late Future<List<_ReceiptPage>> pages = _renderReceipt(widget.doc, paper);
  Future<void> output(bool print, {bool saveOnly = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      feedback = null;
    });
    bool accepted = false;
    try {
      final rendered = await pages;
      if (!mounted) return;
      await widget.beforeOutput?.call();
      if (!mounted) return;
      if (saveOnly) {
        accepted = true;
      } else if (print) {
        accepted =
            await const MethodChannel('oyudent/printing')
                .invokeMethod<bool>('print', {
                  'title': widget.doc.title,
                  'landscape': paper.rotated,
                  'cutSheet': paper == _PaperLayout.cutSheet,
                  if (Platform.isMacOS)
                    'pdf': _receiptPdf(rendered)
                  else
                    'pages': [for (final p in rendered) p.png],
                }) ??
            false;
        if (!accepted) feedback = 'Хэвлэхийг цуцаллаа.';
      } else {
        final name = invoiceFileNumber(widget.doc.number);
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'PDF хадгалах',
          fileName: widget.doc.includeVat
              ? 'Zarlaga-$name.pdf'
              : '$settlementSheetTitle-$name.pdf',
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          bytes: _receiptPdf(rendered),
        );
        if (path != null) feedback = 'PDF хадгалагдлаа.';
      }
    } catch (e) {
      feedback = 'Баримт гаргаж чадсангүй: $e';
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (accepted) {
      widget.onPhone?.call(phoneOverride);
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Dialog(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  !widget.doc.includeVat
                      ? settlementSheetTitle
                      : widget.checkout
                      ? 'Баримтын ноорог'
                      : 'Зарлагын баримт',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (widget.doc.phone.isEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.phone_outlined),
                    label: Text(
                      phoneOverride ?? 'Худалдан авагчийн утас оруулах',
                    ),
                    onPressed: busy ? null : _enterPhone,
                  ),
                for (final size in _PaperLayout.values)
                  ChoiceChip(
                    label: Text(size.label),
                    selected: paper == size,
                    onSelected: busy ? null : (_) => selectPaper(size),
                  ),
              ],
            ),
          ),
          if (widget.checkout) _ShortageReview(widget.doc.lines),
          Expanded(
            child: Semantics(
              label: [
                if (!widget.doc.includeVat) widget.doc.heading,
                widget.doc.sellerBlock,
                widget.doc.buyerBlock(phoneOverride),
              ].join('\n'),
              child: FutureBuilder<List<_ReceiptPage>>(
                future: pages,
                builder: (_, s) {
                  if (s.hasError) return Center(child: Text('${s.error}'));
                  if (!s.hasData)
                    return const Center(child: CircularProgressIndicator());
                  return ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: s.data!.length,
                    itemBuilder: (_, i) => Center(
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        constraints: BoxConstraints(
                          maxWidth: paper.rotated ? 930 : 710,
                        ),
                        child: Image.memory(s.data![i].png),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (feedback != null) Text(feedback!),
          OverflowBar(
            children: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context, false),
                child: Text(widget.checkout ? 'Сагс руу буцах' : 'Хаах'),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => output(false),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('PDF хадгалах'),
              ),
              if (widget.checkout)
                OutlinedButton.icon(
                  key: const ValueKey('sale-save-offline'),
                  onPressed: busy ? null : () => output(false, saveOnly: true),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Хэвлэхгүй хадгалах'),
                ),
              FilledButton.icon(
                onPressed: busy ? null : () => output(true),
                icon: const Icon(Icons.print),
                label: Text(widget.checkout ? 'Хэвлээд хадгалах' : 'Хэвлэх'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  Future<void> _enterPhone() async {
    String value = phoneOverride ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Хэвлэх баримт дээрх утас'),
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Худалдан авагчийн утас',
          ),
          onChanged: (v) => value = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, value.trim()),
            child: const Text('Хэрэглэх'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      phoneOverride = result.isEmpty ? null : result;
      pages = _renderReceipt(widget.doc, paper, phoneOverride: phoneOverride);
    });
  }

  void selectPaper(_PaperLayout value) {
    if (value != paper)
      setState(() {
        paper = value;
        pages = _renderReceipt(widget.doc, value, phoneOverride: phoneOverride);
      });
  }
}
