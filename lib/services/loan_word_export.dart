import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'loans.dart';

const loanWordTitle =
    'ШҮДНИЙ ЭМНЭЛГИЙН ТОНОГ ТӨХӨӨРӨМЖИЙГ\n'
    'ЗЭЭЛЭЭР ХУДАЛДАХ, ХУДАЛДАН АВАХ ГЭРЭЭ';

/// Generate an editable MNT agreement in the layout of the supplied forms.
/// Never package another customer's DOCX, their notes, or tracker metadata.
Uint8List exportLoanWord(
  LoanDraft draft, {
  required String lenderDirector,
  List<String> clauses = const [],
  bool isDraft = false,
}) {
  draft.validate();
  final director = lenderDirector.trim();
  if (director.isEmpty || director.contains(RegExp(r'[\r\n\t]'))) {
    throw const FormatException('Зээлдүүлэгчийн захирлын нэрийг оруулна уу.');
  }
  final body = StringBuffer();
  final seller = _orBlank(draft.seller);
  final bank = [
    draft.lenderBank.trim(),
    draft.lenderAccount.trim(),
  ].where((s) => s.isNotEmpty).join(' · ');
  if (isDraft) {
    body.write(_p('ГЭРЭЭНИЙ НООРОГ', bold: true, align: 'right', keep: true));
  }
  body
    ..write(
      _pair(
        ['БАТЛАВ.', '', seller, 'ЗАХИРАЛ', director, _signature],
        ['БАТЛАВ.', '', draft.borrower, 'ЗАХИРАЛ', _blank, _signature],
        heading: true,
      ),
    )
    ..write(
      _p(
        draft.wordTitle.trim().isEmpty ? loanWordTitle : draft.wordTitle.trim(),
        align: 'center',
        bold: true,
        before: 220,
        after: 200,
        keep: true,
      ),
    )
    ..write(
      _p(
        '${_date(draft.agreementDate)}\t№${draft.contractNumber}\tУлаанбаатар хот',
        tabs: true,
        keep: true,
      ),
    )
    ..write(_heading('Нэг. Ерөнхий зүйл'))
    ..write(_p('Ханган нийлүүлэгч: $seller'))
    ..write(_p('Захиалагч: ${draft.borrower}'));
  if (draft.borrowerRegister.trim().isNotEmpty) {
    body.write(_p('Захиалагчийн РД: ${draft.borrowerRegister.trim()}'));
  }
  body
    ..write(_p('Захиалагчийн утас: ${_orBlank(draft.phone)}', keep: true))
    ..write(_goods(draft));
  if (draft.description.trim().isNotEmpty && draft.products.isNotEmpty) {
    body.write(_p(draft.description, before: 80));
  }

  // Include only reviewed, reusable sections of the local sidecar. Contract
  // amounts and dates (3.1 and 4.1) must always come from this draft.
  void insertClauses(List<String> prefixes) {
    for (final row in clauses) {
      final s = row.trim();
      if (!prefixes.any(s.startsWith)) continue;
      body.write(
        RegExp(r'^\d').hasMatch(s) ? _p(s, indent: true) : _heading(s),
      );
    }
  }

  insertClauses(['Хоёр.', '2.']);
  body
    ..write(
      _heading(
        clauses.isEmpty ? 'Үнэ, төлбөр тооцоо' : 'Гурав. Үнэ, төлбөр тооцоо',
      ),
    )
    ..write(
      _p(
        '${clauses.isEmpty ? "" : "3.1 "}Нийт үнэ ${loanAmountText(draft.total)} төгрөг. '
        'Урьдчилгаа төлбөр ${loanAmountText(draft.downPayment)} төгрөг. '
        'Үлдэгдэл ${loanAmountText(draft.principal)} төгрөг.',
        indent: true,
      ),
    );
  if (draft.regularPaymentText case final terms?) {
    body.write(_p(terms, indent: true));
  }
  body
    ..write(
      _p('Төлбөр төлөх данс: ${bank.isEmpty ? _signature : bank}', keep: true),
    )
    ..write(_schedule(draft));
  insertClauses(['3.2', '3.3', '3.4']);
  final rows = draft.rows;
  body
    ..write(_heading(clauses.isEmpty ? 'Хугацаа' : 'Дөрөв. Хугацаа'))
    ..write(
      _p(
        '${clauses.isEmpty ? "" : "4.1 "}Эхний төлөлт ${_date(rows.first.due)}. '
        'Сүүлийн төлөлт ${_date(rows.last.due)}.',
        indent: true,
      ),
    );
  insertClauses([
    '4.2',
    '4.3',
    'Тав.',
    '5.',
    'Зургаа.',
    '6.',
    'Долоо.',
    '7.',
    'Найм.',
    '8.',
  ]);
  body
    ..write(
      _p('Гэрээг байгуулсан', bold: true, before: 240, after: 160, keep: true),
    )
    ..write(
      _pair(
        [
          'Ханган нийлүүлэгч талыг төлөөлж',
          seller,
          _signature,
          director,
          'Утас: $_blank',
          'Хаяг: $_blank',
        ],
        [
          'Захиалагч талыг төлөөлж',
          draft.borrower,
          _signature,
          _blank,
          'Утас: ${_orBlank(draft.phone)}',
          'Хаяг: ${_orBlank(draft.borrowerAddress)}',
        ],
      ),
    );

  final zip = Archive()
    ..addFile(ArchiveFile.string('[Content_Types].xml', _types))
    ..addFile(ArchiveFile.string('_rels/.rels', _relationships))
    ..addFile(
      ArchiveFile.string('word/document.xml', '''
$_xml
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:body>$body<w:sectPr>
<w:pgSz w:w="11906" w:h="16838" w:orient="portrait"/>
<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/>
</w:sectPr></w:body></w:document>'''),
    );
  return Uint8List.fromList(ZipEncoder().encode(zip));
}

const _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const _types =
    '''
$_xml
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>''';
const _relationships =
    '''
$_xml
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

const _blank = '___________________';
const _signature = '....................................................';
String _orBlank(String value) => value.trim().isEmpty ? _blank : value.trim();
String _date(DateTime day) =>
    '${day.year} оны ${day.month}-р сарын ${day.day} өдөр';

String _goods(LoanDraft d) {
  final items = d.products;
  final total = loanAmountText(d.total);
  return _table(
    [445, 3149, 2061, 1476],
    [
      ['№', 'Материалын нэр', 'Хэмжээ/ Савлагаа', 'Үнэ /төгрөг/'],
      if (items.isEmpty) ['1', _orBlank(d.description), '', total],
      for (final (i, product) in items.indexed)
        [
          '${i + 1}',
          [
            product.label,
            if (product.serial.isNotEmpty) 'Серийн дугаар ${product.serial}',
          ].join('\n'),
          '${product.quantity} ш',
          // The draft stores one sale total, not per-product amounts.
          items.length == 1 ? total : '',
        ],
      ['', 'Нийт', '', total],
    ],
    ['center', 'left', 'center', 'right'],
  );
}

String _schedule(LoanDraft d) {
  var remaining = d.principal;
  final cells = <List<String>>[
    [
      '№',
      'Төлбөр төлөх хугацаа',
      'Төлөх дүн /Төгрөг/',
      'Үлдэгдэл /Төгрөг/',
      'Төлсөн дүн',
      'Төлсөн он сар',
    ],
  ];
  for (final (i, row) in d.rows.indexed) {
    remaining -= row.amount;
    cells.add([
      '${i + 1}',
      loanDate(row.due),
      loanAmountText(row.amount),
      loanAmountText(remaining),
      // A new contract is a schedule. Do not claim any payments were made.
      '',
      '',
    ]);
  }
  cells.add(['', 'Нийт', loanAmountText(d.principal), '', '', '']);
  return _table(
    [465, 2145, 1725, 1650, 1650, 1650],
    cells,
    ['center', 'center', 'right', 'right', 'right', 'center'],
    indent: -270,
  );
}

// Borderless columns keep signatures aligned for names of different lengths.
String _pair(List<String> left, List<String> right, {bool heading = false}) {
  final cells = StringBuffer();
  for (final lines in [left, right]) {
    cells.write('<w:tc><w:tcPr><w:tcW w:w="4513" w:type="dxa"/></w:tcPr>');
    for (final line in lines) {
      cells.write(_p(line, bold: heading && line != _signature, after: 15));
    }
    cells.write('</w:tc>');
  }
  return '<w:tbl><w:tblPr><w:tblW w:w="9026" w:type="dxa"/>'
      '<w:tblLayout w:type="fixed"/></w:tblPr>'
      '<w:tblGrid><w:gridCol w:w="4513"/><w:gridCol w:w="4513"/></w:tblGrid>'
      '<w:tr><w:trPr><w:cantSplit/></w:trPr>$cells</w:tr></w:tbl>';
}

String _table(
  List<int> widths,
  List<List<String>> rows,
  List<String> align, {
  int indent = 0,
}) {
  final table = StringBuffer()
    ..write(
      '<w:tbl><w:tblPr><w:tblW w:w="${widths.reduce((a, b) => a + b)}" w:type="dxa"/>',
    )
    ..write('<w:tblInd w:w="$indent" w:type="dxa"/><w:tblBorders>');
  for (final side in ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) {
    table.write('<w:$side w:val="single" w:sz="4" w:color="000000"/>');
  }
  table.write(
    '</w:tblBorders><w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>',
  );
  for (final width in widths) {
    table.write('<w:gridCol w:w="$width"/>');
  }
  table.write('</w:tblGrid>');
  for (final (i, row) in rows.indexed) {
    final header = i == 0;
    table.write(
      '<w:tr><w:trPr><w:cantSplit/>${header ? "<w:tblHeader/>" : ""}</w:trPr>',
    );
    for (final (col, text) in row.indexed) {
      table
        ..write('<w:tc><w:tcPr><w:tcW w:w="${widths[col]}" w:type="dxa"/>')
        ..write('<w:vAlign w:val="center"/></w:tcPr>')
        ..write(
          _p(
            text,
            bold: header || i == rows.length - 1,
            align: header ? 'center' : align[col],
            after: 24,
            before: 24,
            keep: header || i == rows.length - 2,
          ),
        )
        ..write('</w:tc>');
    }
    table.write('</w:tr>');
  }
  return (table..write('</w:tbl>')).toString();
}

String _heading(String text) =>
    _p(text, indent: true, bold: true, keep: true, before: 190, after: 90);

String _p(
  String text, {
  bool bold = false,
  bool indent = false,
  bool keep = false,
  bool tabs = false,
  String align = 'left',
  int before = 0,
  int after = 60,
}) {
  final p = StringBuffer('<w:p><w:pPr>');
  if (keep) p.write('<w:keepNext/>');
  if (tabs) {
    p.write(
      '<w:tabs><w:tab w:val="center" w:pos="4513"/>'
      '<w:tab w:val="right" w:pos="9026"/></w:tabs>',
    );
  }
  p.write(
    '<w:spacing w:before="$before" w:after="$after" w:line="240" w:lineRule="auto"/>',
  );
  if (indent) p.write('<w:ind w:firstLine="708"/>');
  p.write(
    '<w:jc w:val="${indent ? "both" : align}"/></w:pPr><w:r><w:rPr>'
    '<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:cs="Times New Roman"/>',
  );
  if (bold) p.write('<w:b/>');
  p.write('<w:sz w:val="22"/><w:lang w:val="mn-MN"/></w:rPr>');
  // Keep user input as text, even if it resembles Word XML.
  final clean = text.replaceAll(
    RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]'),
    '',
  );
  final escaped = const HtmlEscape(HtmlEscapeMode.element).convert(clean);
  p.write('<w:t xml:space="preserve">');
  p.write(
    escaped
        .replaceAll(
          RegExp(r'\r\n?|\n'),
          '</w:t><w:br/><w:t xml:space="preserve">',
        )
        .replaceAll('\t', '</w:t><w:tab/><w:t xml:space="preserve">'),
  );
  return (p..write('</w:t></w:r></w:p>')).toString();
}
