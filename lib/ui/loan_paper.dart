part of '../main.dart';

/// Source clauses remain on the owner's computer. Always preview them before
/// printing; they are never used to accrue fees or change a customer's balance.
Future<List<String>> _readLoanClauses() async {
  try {
    final file = _loanSidecar('loan-clauses.txt');
    if (await file.exists() && await file.length() < 32000) {
      return (await file.readAsLines())
          .where((s) => s.trim().isNotEmpty)
          .toList();
    }
  } on FileSystemException {
    // The optional terms file is local to this installation.
  } on FormatException {
    // Ignore a malformed sidecar. Never insert undecodable text.
  }
  return const [];
}

Future<void> _printLoanDraft(BuildContext context, LoanDraft draft) async {
  draft.validate();
  final clauses = await _readLoanClauses();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _LoanPrintPreview(draft, clauses),
  );
}

class _LoanPrintPreview extends StatefulWidget {
  const _LoanPrintPreview(this.draft, this.clauses);
  final LoanDraft draft;
  final List<String> clauses;
  @override
  State<_LoanPrintPreview> createState() => _LoanPrintPreviewState();
}

class _LoanPrintPreviewState extends State<_LoanPrintPreview> {
  bool printing = false, terms = false;
  late Future<List<_ReceiptPage>> pages = _loanPages(widget.draft, const []);
  String message = '';
  Future<void> output(bool print) async {
    if (printing) return;
    setState(() {
      printing = true;
      message = '';
    });
    try {
      final rendered = await pages;
      if (!mounted) return;
      if (print) {
        final result = await const MethodChannel('oyudent/printing')
            .invokeMethod<bool>('print', {
              'title': 'Зээлийн гэрээ · Ноорог',
              'landscape': false,
              'cutSheet': false,
              if (Platform.isMacOS)
                'pdf': _receiptPdf(rendered)
              else
                'pages': [for (final p in rendered) p.png],
            });
        message = result == true
            ? 'Хэвлэлт рүү илгээсэн.'
            : 'Хэвлэхийг цуцалсан.';
      } else {
        final name = widget.draft.contractNumber.replaceAll(
          RegExp(r'[^a-zA-Z0-9_-]'),
          '-',
        );
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Зээлийн ноорог хадгалах',
          fileName: 'Loan-$name.pdf',
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          bytes: _receiptPdf(rendered),
        );
        if (path != null) message = 'PDF хадгалагдлаа.';
      }
    } catch (_) {
      message = 'Хэвлэгч эсвэл хадгалах хавтсыг шалгана уу.';
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Зээлийн гэрээ · Ноорог'),
    content: SizedBox(
      width: 740,
      height: 770,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.clauses.isNotEmpty)
            CheckboxListTile(
              title: const Text(
                'Эх гэрээнүүдийн нийтлэг заалтыг оруулах',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: const Text(
                'Хүү, алданги, хугацааны заалтыг хэвлэхийн өмнө нягтална уу.',
                style: TextStyle(fontSize: 12),
              ),
              value: terms,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: printing
                  ? null
                  : (v) => setState(() {
                      terms = v == true;
                      pages = _loanPages(
                        widget.draft,
                        terms ? widget.clauses : const [],
                      );
                      message = '';
                    }),
            ),
          Expanded(
            child: ColoredBox(
              color: canvas,
              child: FutureBuilder<List<_ReceiptPage>>(
                future: pages,
                builder: (_, s) {
                  if (s.hasError)
                    return const Center(
                      child: Text('Нооргийг бэлтгэж чадсангүй.'),
                    );
                  if (s.connectionState != ConnectionState.done)
                    return const Center(child: CircularProgressIndicator());
                  return ListView.builder(
                    key: ValueKey(terms),
                    padding: const EdgeInsets.all(16),
                    itemCount: s.data!.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Image.memory(s.data![i].png, fit: BoxFit.fitWidth),
                    ),
                  );
                },
              ),
            ),
          ),
          if (message.isNotEmpty) Text(message),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: printing ? null : () => Navigator.pop(context),
        child: const Text('Хаах'),
      ),
      OutlinedButton.icon(
        onPressed: printing ? null : () => output(false),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: const Text('PDF хадгалах'),
      ),
      if (Platform.isWindows || Platform.isMacOS)
        FilledButton.icon(
          onPressed: printing ? null : () => output(true),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Хэвлэх'),
        ),
    ],
  );
}

Future<List<_ReceiptPage>> _loanPages(LoanDraft d, List<String> clauses) async {
  final pages = <_ReceiptPage>[];
  late ui.PictureRecorder recorder;
  late Canvas canvas;
  double y = 0;
  const side = 38.0, width = 519.0, bottom = 793.0;
  double text(
    String label,
    double x,
    double top,
    double w, {
    double size = 10,
    bool bold = false,
    Color color = ink,
    TextAlign align = TextAlign.left,
    bool measure = false,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: size,
          height: 1.32,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(minWidth: w, maxWidth: w);
    if (!measure) p.paint(canvas, Offset(x, top));
    final h = p.height;
    p.dispose();
    return h;
  }

  void rule(double top) => canvas.drawLine(
    Offset(side, top),
    Offset(side + width, top),
    Paint()
      ..color = lineColor
      ..strokeWidth = .7,
  );
  void start() {
    recorder = ui.PictureRecorder();
    canvas = Canvas(recorder)
      ..scale(2)
      ..drawColor(Colors.white, BlendMode.src);
    text('ГЭРЭЭНИЙ НООРОГ', side, 23, 190, bold: true, size: 9, color: green);
    text(
      '№ ${d.contractNumber}    ·    ${loanDate(d.agreementDate)}',
      230,
      23,
      327,
      size: 9,
      align: TextAlign.right,
    );
    rule(42);
    y = 55;
  }

  Future<void> finish() async {
    rule(803);
    text('Баталгаажаагүй ноорог', side, 811, 250, color: muted, size: 8);
    text(
      'Хуудас ${pages.length + 1}',
      345,
      811,
      212,
      size: 8,
      align: TextAlign.right,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(1190, 1684);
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

  Future<void> space(double h) async {
    if (y + h > bottom) {
      await finish();
      start();
    }
  }

  Future<void> paragraph(String label, {bool title = false}) async {
    final size = title ? 11.0 : 9.5;
    for (final segment in label.split('\n')) {
      final h = text(
        segment,
        side,
        y,
        width,
        size: size,
        bold: title,
        measure: true,
      );
      if (h > bottom - 58) throw const FormatException('Хэт урт мөр');
      await space(h + (title ? 25 : 4));
      y +=
          text(
            segment,
            side,
            y,
            width,
            size: size,
            bold: title,
            color: title ? green : ink,
          ) +
          5;
    }
  }

  void columns(List<String> labels, {bool heading = false}) {
    const at = [38.0, 75.0, 201.0, 319.0, 432.0, 557.0];
    if (heading)
      canvas.drawRect(
        Rect.fromLTWH(side, y, width, 24),
        Paint()..color = deepSpaceMid,
      );
    for (int i = 0; i < labels.length; i++) {
      text(
        labels[i],
        at[i] + 4,
        y + 5,
        at[i + 1] - at[i] - 8,
        bold: heading,
        size: 9,
        align: i > 1 ? TextAlign.right : TextAlign.left,
      );
    }
    y += 24;
    rule(y);
  }

  start();
  y +=
      text(
        d.wordTitle.trim().isEmpty ? loanWordTitle : d.wordTitle.trim(),
        side,
        y,
        width,
        size: 14,
        bold: true,
        align: TextAlign.center,
      ) +
      16;
  await paragraph('Нэг. Ерөнхий зүйл', title: true);
  await paragraph(
    'Ханган нийлүүлэгч     ${d.seller.isEmpty ? "________________________" : d.seller}',
  );
  if (d.lenderDirector.isNotEmpty)
    await paragraph('Зээлдүүлэгчийн захирал     ${d.lenderDirector}');
  await paragraph(
    'Захиалагч     ${d.borrower}      Утас     ${d.phone.isEmpty ? "_______________" : d.phone}',
  );
  if (d.borrowerRegister.isNotEmpty)
    await paragraph('Захиалагчийн РД     ${d.borrowerRegister}');
  if (d.borrowerAddress.isNotEmpty)
    await paragraph('Захиалагчийн хаяг     ${d.borrowerAddress}');
  if (d.products.isEmpty) {
    await paragraph(
      'Бараа, материал, тоо хэмжээ     ${d.description.isEmpty ? "________________________________" : d.description}',
    );
  } else {
    await paragraph('Бараа, тоо хэмжээ, серийн дугаар', title: true);
    for (final (index, item) in d.products.indexed) {
      await paragraph('${index + 1}.  ${item.summary}');
    }
    if (d.description.isNotEmpty)
      await paragraph('Тайлбар     ${d.description}');
  }
  Future<void> block(List<String> prefixes) async {
    for (final p in clauses.where((p) => prefixes.any(p.startsWith))) {
      await paragraph(p, title: !RegExp(r'^\d').hasMatch(p));
    }
  }

  if (clauses.isNotEmpty) await block(['Хоёр.', '2.']);
  await paragraph(
    clauses.isEmpty ? 'Үнэ, төлбөр тооцоо' : 'Гурав. Үнэ, төлбөр тооцоо',
    title: true,
  );
  await paragraph(
    '${clauses.isEmpty ? "" : "3.1 "}Нийт үнэ  ${_loanMoney(d.total)}    Урьдчилгаа  ${_loanMoney(d.downPayment)}    Үлдэгдэл  ${_loanMoney(d.principal)}',
  );
  if (d.regularPaymentText case final terms?) await paragraph(terms);
  if (d.lenderBank.isNotEmpty || d.lenderAccount.isNotEmpty)
    await paragraph(
      'Төлбөр төлөх данс     ${d.lenderBank}  ${d.lenderAccount}',
    );
  await block(['3.']);
  if (clauses.isNotEmpty) await paragraph('Дөрөв. Хугацаа', title: true);
  await paragraph(
    '${clauses.isEmpty ? "" : "4.1 "}Гэрээний огноо  ${loanDate(d.agreementDate)}      Сүүлийн төлөлт  ${loanDate(d.rows.last.due)}',
  );
  await block([
    '4.',
    'Тав.',
    '5.',
    'Зургаа.',
    '6.',
    'Долоо.',
    '7.',
    'Найм.',
    '8.',
  ]);
  await space(76);
  await paragraph('Хавсралт  ·  Төлбөрийн хуваарь', title: true);
  void header() => columns([
    '№',
    'Төлбөр төлөх хугацаа',
    'Төлөх дүн (₮)',
    'Төлсөн огноо',
    'Төлсөн дүн (₮)',
  ], heading: true);
  header();
  for (final row in d.rows.indexed) {
    if (y + 24 > bottom) {
      await finish();
      start();
      header();
    }
    columns([
      '${row.$1 + 1}',
      loanDate(row.$2.due),
      _receiptMoney(row.$2.amount / 100),
      '',
      '',
    ]);
  }
  await space(100);
  columns([
    '',
    'Нийт',
    _receiptMoney(d.principal / 100),
    '',
    '',
  ], heading: true);
  y += 14;
  await paragraph('Гэрээг байгуулсан', title: true);
  text('Ханган нийлүүлэгч  ____________________', side, y + 8, 255);
  text(
    'Захиалагч  ____________________',
    310,
    y + 8,
    244,
    align: TextAlign.right,
  );
  await finish();
  return pages;
}
