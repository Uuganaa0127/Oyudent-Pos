import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

typedef InvoiceReport = ({
  Uint8List template,
  bool incoming,
  Map<String, dynamic> invoice,
  List<Map<String, dynamic>> lines,
});

num? _number(dynamic value) {
  if (value == null || value == '') return null;
  final n = num.tryParse('$value');
  if (n == null || !n.isFinite)
    throw const FormatException('Баримтын тоон утга буруу байна.');
  return n;
}

void _write(XmlElement cell, Object? value) {
  cell.children.clear();
  cell.removeAttribute('t');
  if (value == null) return;
  if (value is num) {
    cell.children.add(XmlElement(XmlName.parts('v'), [], [XmlText('$value')]));
    return;
  }
  // Identifiers, leading zeroes and formula-looking product names are text.
  cell.setAttribute('t', 'inlineStr');
  final text = value.toString().replaceAll(
    RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'),
    '',
  );
  cell.children.add(
    XmlElement(XmlName.parts('is'), [], [
      XmlElement(XmlName.parts('t'), [], [XmlText(text)]),
    ]),
  );
}

Uint8List invoiceReport(InvoiceReport report) {
  if (report.lines.isEmpty)
    throw const FormatException('Баримтын барааны мөр олдсонгүй.');
  final input = ZipDecoder().decodeBytes(report.template);
  final out = Archive();
  const sheet = 'xl/worksheets/sheet1.xml';
  for (final part in input.files) {
    if (part.name != sheet) out.addFile(part);
  }
  final doc = XmlDocument.parse(
    utf8.decode(input.findFile(sheet)!.content as List<int>),
  );
  final data = doc.findAllElements('sheetData').single;
  final sample = data.findElements('row').last;
  sample.remove();
  final incoming = report.incoming;
  final invoice = report.invoice;
  num count = 0;
  for (final (i, line) in report.lines.indexed) {
    final original = incoming ? _number(line['first_quantity']) : null;
    final qty = original != null && original > 0
        ? original
        : _number(line['quantity']);
    if (qty == null) throw const FormatException('Тоо ширхэг дутуу байна.');
    count += qty;
    final extra = incoming ? _number(line['extra_cost_per_unit']) ?? 0 : 0;
    final gross = _number(line['gross_unit_price'] ?? line['unit_price']);
    final tax = _number(line['tax']);
    final net =
        _number(line['net_unit_price']) ??
        (!incoming && gross != null && tax != null && qty > 0
            ? gross - tax / qty
            : null);
    final values = [
      line['warehouse_name'],
      line['product_name'] ?? line['name'],
      line['variant'],
      (line['barcode'] ??
              line['sku'] ??
              line['variant_code'] ??
              line['product_code'])
          ?.toString(),
      line['lot'],
      line['expiry'],
      qty,
      if (net != null) net + extra else null,
      if (gross != null) gross + extra else null,
      if (net != null) (net + extra) * qty else null,
      if (gross != null) (gross + extra) * qty else null,
    ];
    final row = sample.copy();
    row.setAttribute('r', '${i + 6}');
    for (final (j, cell) in row.findElements('c').indexed) {
      cell.setAttribute('r', '${String.fromCharCode(65 + j)}${i + 6}');
      _write(cell, values[j]);
    }
    data.children.add(row);
  }
  final info = <String, Object?>{
    'A1':
        "${incoming ? 'Орлого' : 'Зарлага'}    № ${invoice['invoice_number'] ?? invoice['id']}",
    'B2': invoice['branch_name'],
    'A3': incoming ? 'Бүртгэсэн' : 'Худалдан авагч',
    'B3': incoming ? invoice['created_at'] : invoice['company_name'],
    'H2': invoice['invoice_date']?.toString().split(RegExp('[T ]')).first,
    'H3': count,
    'J3': _number(
      invoice['total_gross_amount'] ??
          invoice['total_gross'] ??
          invoice['total_amount'] ??
          invoice['total'],
    ),
  };
  for (final cell in data.findAllElements('c')) {
    final key = cell.getAttribute('r');
    if (info.containsKey(key)) _write(cell, info[key]);
  }
  final end = report.lines.length + 5;
  doc.findAllElements('dimension').single.setAttribute('ref', 'A1:K$end');
  doc.findAllElements('autoFilter').single.setAttribute('ref', 'A5:K$end');
  final bytes = utf8.encode(doc.toXmlString());
  out.addFile(ArchiveFile(sheet, bytes.length, bytes));
  return Uint8List.fromList(ZipEncoder().encode(out)!);
}
