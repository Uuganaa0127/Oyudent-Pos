import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Reads bank statement cells by column or a named report sheet by header.
List<Map<String, String>> excelRows(
  Uint8List bytes,
  String name, {
  int headerRow = 1,
  bool rawColumns = false,
}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  XmlDocument document(String path) {
    final entry = archive.findFile(path);
    if (entry == null || entry.size > 48 * 1024 * 1024) {
      throw const FormatException(
        'Excel файлын бүтэц эсвэл хэмжээ тохирохгүй байна.',
      );
    }
    return XmlDocument.parse(utf8.decode(entry.content as List<int>));
  }

  final workbook = document('xl/workbook.xml');
  if (rawColumns &&
      workbook
          .findAllElements('workbookPr', namespaceUri: '*')
          .any(
            (e) => const ['true', '1'].contains(e.getAttribute('date1904')),
          )) {
    throw const FormatException(
      '1904 оны огнооны системтэй файл байна. 1900 системээр хадгална уу.',
    );
  }
  final relations = {
    for (final r in document(
      'xl/_rels/workbook.xml.rels',
    ).findAllElements('Relationship'))
      r.getAttribute('Id'): r.getAttribute('Target'),
  };
  final strings = [
    if (archive.findFile('xl/sharedStrings.xml') != null)
      for (final s in document(
        'xl/sharedStrings.xml',
      ).findAllElements('si', namespaceUri: '*'))
        s
            .findAllElements('t', namespaceUri: '*')
            .map((t) => t.innerText)
            .join(),
  ];
  final tag = workbook
      .findAllElements('sheet', namespaceUri: '*')
      .where(
        (s) => (rawColumns && name.isEmpty) || s.getAttribute('name') == name,
      )
      .firstOrNull;
  final target = relations[tag?.getAttribute('r:id')];
  if (target == null)
    throw FormatException(
      '$name хуудас олдсонгүй. Файлын загварыг шалгана уу.',
    );
  final path = Uri.parse('/xl/workbook.xml').resolve(target).path.substring(1);
  final rows = <Map<String, String>>[];
  final headers = <String, String>{};
  var first = true;
  for (final row in document(path).findAllElements('row', namespaceUri: '*')) {
    if ((int.tryParse(row.getAttribute('r') ?? '') ?? 0) < headerRow) continue;
    final record = <String, String>{};
    for (final cell in row.findElements('c', namespaceUri: '*')) {
      final col = (cell.getAttribute('r') ?? '').replaceAll(
        RegExp('[0-9]'),
        '',
      );
      final value = cell.getElement('v', namespaceUri: '*')?.innerText ?? '';
      final text = switch (cell.getAttribute('t')) {
        's' => strings[int.parse(value)],
        'inlineStr' =>
          cell
              .findAllElements('t', namespaceUri: '*')
              .map((n) => n.innerText)
              .join(),
        _ => value,
      };
      if (rawColumns) {
        record[col] = text.trim();
      } else if (first) {
        headers[col] = text;
      } else if (headers.containsKey(col) && text.trim().isNotEmpty) {
        record[headers[col]!] = text.trim();
      }
    }
    if ((rawColumns || !first) && record.isNotEmpty) rows.add(record);
    first = false;
  }
  return rows;
}
