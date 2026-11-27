part of '../main.dart';

class _Receipt {
  const _Receipt({
    required this.title,
    required this.number,
    required this.seller,
    required this.buyer,
    required this.date,
    required this.lines,
    required this.tax,
    required this.total,
    this.account = '',
    this.register = '',
    this.warehouse = '',
    this.note = '',
    this.discount = 0,
  });
  final String title,
      number,
      seller,
      buyer,
      date,
      account,
      register,
      warehouse,
      note;
  final List<Map<String, dynamic>> lines;
  final double tax, total, discount;
  factory _Receipt.saved(Map<String, dynamic> order) {
    final tax = _orderNumber(order['tax']);
    return _Receipt(
      title: 'Зарлагын баримт',
      number: (order['invoice_number'] ?? order['id']).toString(),
      seller: (order['branch_name'] ?? 'Oyudent').toString(),
      buyer: (order['company_name'] ?? '—').toString(),
      date: _displayApiDate(order['invoice_date']),
      register: (order['company_register_number'] ?? '').toString(),
      account:
          ((order['is_vat'] == true || tax > 0)
                  ? order['vat_bank_account_number']
                  : order['no_vat_bank_account_number'])
              ?.toString() ??
          '',
      note: (order['note'] ?? '').toString(),
      lines: [
        for (final r in _asMapList(order['items']))
          {
            'name': r['product_name'] ?? r['name'] ?? 'Бараа',
            'variant': r['variant_name'] ?? r['variant_code'],
            'code': r['sku'] ?? r['product_code'],
            'lot': r['lot_no'] ?? r['lot_number'],
            'expiry': r['expiration_date'],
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

// Preview, PDF output and the system print dialog share the same A4 pages.
Future<List<_ReceiptPage>> _renderReceipt(_Receipt doc, bool landscape) async {
  final w = landscape ? 842.0 : 595.0, h = landscape ? 595.0 : 842.0;
  const margin = 32.0, scale = 2.0;
  final right = w - margin, priceX = right - 142, qtyX = right - 186;
  final pages = <_ReceiptPage>[];
  late ui.PictureRecorder recorder;
  late Canvas c;
  double y = 0;
  const navy = Color(0xff16313b),
      teal = Color(0xff086651),
      grey = Color(0xff52636a);
  TextPainter layout(
    String s,
    double width,
    double size, {
    bool bold = false,
    Color color = navy,
    TextAlign align = TextAlign.left,
  }) {
    return TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color,
          fontSize: size,
          height: 1.2,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(minWidth: width, maxWidth: width);
  }

  double txt(
    String s,
    double x,
    double top,
    double width,
    double size, {
    bool bold = false,
    Color color = navy,
    TextAlign align = TextAlign.left,
  }) {
    final p = layout(s, width, size, bold: bold, color: color, align: align);
    p.paint(c, Offset(x, top));
    final height = p.height;
    p.dispose();
    return height;
  }

  void rule(double top) => c.drawLine(
    Offset(margin, top),
    Offset(right, top),
    Paint()..color = const Color(0xffcfdcda),
  );
  void start({required bool first}) {
    recorder = ui.PictureRecorder();
    c = Canvas(recorder)..scale(scale);
    c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = Colors.white);
    txt('OYUDENT   /   POS', margin, 28, 220, 14, bold: true, color: teal);
    txt(
      doc.date,
      right - 190,
      29,
      190,
      10,
      align: TextAlign.right,
      color: grey,
    );
    y = 54;
    y += txt(
      'ЗАРЛАГЫН БАРИМТ',
      margin,
      y,
      right - margin,
      first ? 23 : 15,
      bold: true,
    );
    y += 4;
    y +=
        txt(
          doc.title == 'Зарлагын баримт'
              ? '№ ${doc.number}'
              : '№ ${doc.number}  ·  ${doc.title}',
          margin,
          y,
          right - margin,
          12,
          color: teal,
          bold: true,
        ) +
        12;
    if (first) {
      y +=
          txt(
            'Сангийн сайдын 2017 оны 12 дугаар сарын 05 өдрийн 347 тоот тушаалын хавсралт',
            margin,
            y,
            right - margin,
            8,
            color: grey,
          ) +
          8;
      rule(y);
      y += 10;
      final col = (w - 2 * margin - 18) / 2;
      txt('НИЙЛҮҮЛЭГЧ', margin, y, col, 8, color: grey, bold: true);
      txt(
        'ХУДАЛДАН АВАГЧ',
        margin + col + 18,
        y,
        col,
        8,
        color: grey,
        bold: true,
      );
      y += 14;
      final a = txt(
        [
          doc.seller,
          if (doc.warehouse.isNotEmpty && doc.warehouse != doc.seller)
            doc.warehouse,
          if (doc.account.isNotEmpty) 'Данс: ${doc.account}',
        ].join('\n'),
        margin,
        y,
        col,
        11,
      );
      final b = txt(
        [
          doc.buyer,
          if (doc.register.isNotEmpty) 'Регистр: ${doc.register}',
        ].join('\n'),
        margin + col + 18,
        y,
        col,
        11,
      );
      y += (a > b ? a : b) + 14;
    }
    c.drawRect(
      Rect.fromLTWH(margin, y, right - margin, 23),
      Paint()..color = const Color(0xffe9f3ef),
    );
    txt(
      '№   Бараа / хувилбар',
      margin + 6,
      y + 5,
      qtyX - margin - 8,
      10,
      bold: true,
    );
    txt('Тоо', qtyX, y + 5, 40, 10, bold: true, align: TextAlign.right);
    txt('Нэгж үнэ', priceX, y + 5, 67, 10, bold: true, align: TextAlign.right);
    txt('Дүн ₮', right - 72, y + 5, 68, 10, bold: true, align: TextAlign.right);
    y += 25;
  }

  Future<void> finish() async {
    rule(h - 34);
    txt('OYUDENT POS', margin, h - 26, 150, 8, color: grey);
    txt(
      'Хуудас ${pages.length + 1}',
      right - 100,
      h - 26,
      100,
      8,
      align: TextAlign.right,
      color: grey,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (w * scale).round(),
      (h * scale).round(),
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

  start(first: true);
  for (final (i, row) in doc.lines.indexed) {
    final width = qtyX - margin - 14;
    final name = '${i + 1}.  ${row['name'] ?? 'Бараа'}';
    final detail = [
      row['variant'],
      row['code'],
      if ((row['lot'] ?? '').toString().isNotEmpty) 'LOT ${row['lot']}',
      if ((row['expiry'] ?? '').toString().isNotEmpty)
        'Дуусах: ${row['expiry']}',
    ].where((v) => v != null && v.toString().isNotEmpty).join(' · ');
    final p = layout(name, width, 10, bold: true),
        q = layout(detail, width, 9, color: grey);
    final lineHeight = p.height + (detail.isEmpty ? 0 : q.height + 3) + 12;
    if (y + lineHeight > h - 45) {
      await finish();
      start(first: false);
    }
    p.paint(c, Offset(margin + 5, y + 5));
    if (detail.isNotEmpty) q.paint(c, Offset(margin + 5, y + 8 + p.height));
    p.dispose();
    q.dispose();
    final qty = _orderNumber(row['quantity']),
        price = _orderNumber(row['unitPrice']);
    txt(_receiptMoney(qty), qtyX, y + 5, 40, 10, align: TextAlign.right);
    txt(_receiptMoney(price), priceX, y + 5, 67, 10, align: TextAlign.right);
    txt(
      _receiptMoney(qty * price),
      right - 72,
      y + 5,
      68,
      10,
      bold: true,
      align: TextAlign.right,
    );
    y += lineHeight;
    rule(y);
  }
  if (y + 152 > h - 38) {
    await finish();
    start(first: false);
  }
  y += 10;
  for (final entry in [
    ('Завсрын дүн', doc.total - doc.tax + doc.discount),
    if (doc.discount != 0) ('Хөнгөлөлт', -doc.discount),
    ('НӨАТ', doc.tax),
    ('Нийт төлөх', doc.total),
  ]) {
    final last = entry.$1 == 'Нийт төлөх';
    txt(
      entry.$1,
      right - 220,
      y,
      110,
      last ? 13 : 10,
      bold: last,
      color: last ? teal : grey,
    );
    txt(
      '${_receiptMoney(entry.$2)} ₮',
      right - 112,
      y,
      112,
      last ? 13 : 10,
      bold: last,
      color: last ? teal : navy,
      align: TextAlign.right,
    );
    y += last ? 27 : 18;
  }
  if (doc.note.isNotEmpty) {
    final p = layout('Тэмдэглэл: ${doc.note}', right - margin, 10);
    if (y + p.height > h - 86) {
      await finish();
      start(first: false);
    }
    p.paint(c, Offset(margin, y));
    y += p.height + 9;
    p.dispose();
  }
  if (y + 52 > h - 34) {
    await finish();
    start(first: false);
  }
  y += 18;
  txt(
    'Хүлээлгэн өгсөн: __________________',
    margin,
    y,
    (right - margin) / 2,
    10,
  );
  txt('Хүлээн авсан: __________________', w / 2, y, right - w / 2, 10);
  y += 17;
  txt(
    'Шалгасан нягтлан бодогч: __________________',
    margin,
    y,
    right - margin,
    10,
  );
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
  const _ReceiptPreview(this.doc, {this.checkout = false});
  final _Receipt doc;
  final bool checkout;
  @override
  State<_ReceiptPreview> createState() => _ReceiptPreviewState();
}

class _ReceiptPreviewState extends State<_ReceiptPreview> {
  bool landscape = false, busy = false;
  String? feedback;
  late Future<List<_ReceiptPage>> pages = _renderReceipt(widget.doc, landscape);
  Future<void> output(bool print) async {
    if (busy) return;
    setState(() {
      busy = true;
      feedback = null;
    });
    bool accepted = false;
    try {
      final rendered = await pages;
      if (print) {
        accepted =
            await const MethodChannel('oyudent/printing')
                .invokeMethod<bool>('print', {
                  'title': widget.doc.title,
                  'landscape': landscape,
                  if (Platform.isMacOS)
                    'pdf': _receiptPdf(rendered)
                  else
                    'pages': [for (final p in rendered) p.png],
                }) ??
            false;
        if (!accepted) feedback = 'Хэвлэхийг цуцаллаа.';
      } else {
        final name = widget.doc.number.replaceAll(RegExp(r'[^\w.-]'), '_');
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'PDF хадгалах',
          fileName: 'Oyudent-$name.pdf',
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
    if (accepted) Navigator.pop(context, true);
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
                  widget.checkout ? 'Баримтын ноорог' : 'Зарлагын баримт',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                ChoiceChip(
                  label: const Text('Босоо'),
                  selected: !landscape,
                  onSelected: busy ? null : (_) => orient(false),
                ),
                ChoiceChip(
                  label: const Text('Хөндлөн'),
                  selected: landscape,
                  onSelected: busy ? null : (_) => orient(true),
                ),
              ],
            ),
          ),
          Expanded(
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
                        maxWidth: landscape ? 930 : 710,
                      ),
                      child: Image.memory(s.data![i].png),
                    ),
                  ),
                );
              },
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
              FilledButton.icon(
                onPressed: busy ? null : () => output(true),
                icon: const Icon(Icons.print),
                label: Text(
                  widget.checkout ? 'Хэвлээд захиалга хадгалах' : 'Хэвлэх',
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  void orient(bool value) {
    if (value != landscape)
      setState(() {
        landscape = value;
        pages = _renderReceipt(widget.doc, value);
      });
  }
}
