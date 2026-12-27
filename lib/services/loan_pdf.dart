import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'loan_docx.dart';
import 'loan_review.dart';

class _Cell {
  _Cell(this.left, this.right, this.text);
  final double left;
  double right;
  String text;
  double get center => (left + right) / 2;
  double distance(_Cell other) {
    // Left- and right-aligned columns have different text origins.
    final leftDelta = (left - other.left).abs(),
        rightDelta = (right - other.right).abs();
    return (leftDelta < rightDelta ? leftDelta : rightDelta) +
        (center - other.center).abs() * .25;
  }
}

final _dueDate = RegExp(r'20\d\d[./-]\d{1,2}[./-]\d{1,2}|20\d\d\s*он');
bool _isHeader(List<_Cell> fields) {
  final names = fields.map((e) => e.text.toLowerCase());
  return names.any(
        (n) =>
            RegExp('огноо|хугацаа|өдөр').hasMatch(n) && !n.contains('төлсөн'),
      ) &&
      names.any(
        (n) =>
            RegExp(r'төлөх|төлбөрийн (хэмжээ|дүн)|төлөлтийн дүн').hasMatch(n) &&
            !RegExp('огноо|хугацаа|өдөр').hasMatch(n),
      );
}

/// Read only selectable text. Map each receipt by column position so an
/// empty paid-date or amount cell cannot shift the remaining cells left.
Future<ReviewedAgreement> parseLoanPdf(Uint8List bytes, String filename) async {
  if (bytes.isEmpty || bytes.length > 12 * 1024 * 1024)
    throw const FormatException('12 МБ хүртэл хэмжээтэй PDF сонгоно уу.');
  await pdfrxInitialize();
  final id = sha256.convert(bytes).toString();
  final doc = await PdfDocument.openData(bytes, sourceName: 'loan-$id');
  try {
    if (doc.pages.length > 60)
      throw const FormatException('PDF гэрээ 60-аас олон хуудастай байна.');
    final lines = <String>[];
    final table = <List<String>>[];
    List<_Cell> header = [];
    bool ended = false;
    int characters = 0;
    for (final page in doc.pages) {
      final pageText = await page.loadText();
      if (pageText == null || pageText.fullText.trim().isEmpty) {
        throw const FormatException(
          'Зураг хэлбэрийн PDF байна. Текст сонгож болдог PDF эсвэл Word гэрээ сонгоно уу.',
        );
      }
      final text = pageText.fullText, rects = pageText.charRects;
      characters += text.length;
      if (characters > 500000)
        throw const FormatException('PDF дэх текст хэт урт байна.');
      final byY = <int, List<int>>{};
      for (int i = 0; i < text.length && i < rects.length; i++) {
        if (text[i].trim().isEmpty) continue;
        final rect = rects[i];
        final y = ((rect.top + rect.bottom) / 2).round();
        final key =
            [
              y,
              y - 1,
              y + 1,
              y - 2,
              y + 2,
              y - 3,
              y + 3,
              y - 4,
              y + 4,
            ].where(byY.containsKey).firstOrNull ??
            y;
        byY.putIfAbsent(key, () => []).add(i);
      }
      final heights = byY.keys.toList()..sort((a, b) => b.compareTo(a));
      bool newPage = true;
      for (final y in heights) {
        final indices = byY[y]!
          ..sort((a, b) => rects[a].left.compareTo(rects[b].left));
        final cells = <_Cell>[];
        int? prev;
        for (final i in indices) {
          final rect = rects[i];
          final gap = cells.isEmpty ? 0.0 : rect.left - cells.last.right;
          if (cells.isEmpty || gap > 7) {
            cells.add(_Cell(rect.left, rect.right, text[i]));
          } else {
            final space =
                prev != null &&
                i > prev + 1 &&
                i - prev < 16 &&
                text.substring(prev + 1, i).trim().isEmpty;
            cells.last.text += '${space ? ' ' : ''}${text[i]}';
            cells.last.right = rect.right;
          }
          prev = i;
        }
        final fields = cells.map((c) => c.text.trim()).toList();
        final line = fields.join(' ');
        if (_isHeader(cells)) {
          if (table.isNotEmpty &&
              (!newPage ||
                  ended ||
                  fields.join('|').toLowerCase() !=
                      table.first.join('|').toLowerCase())) {
            throw const FormatException(
              'PDF дотор хэд хэдэн хуваарь байна. Гэрээг тус тусад нь оруулна уу.',
            );
          }
          if (table.isEmpty) table.add(fields);
          header = cells;
          newPage = false;
          continue;
        }
        final total = fields.any(
          (s) => RegExp(r'^(нийт|нийлбэр)$', caseSensitive: false).hasMatch(s),
        );
        if (header.isNotEmpty &&
            !ended &&
            (total ||
                (!line.contains('№') &&
                    fields.any((s) => _dueDate.hasMatch(s))))) {
          final row = List.filled(header.length, '');
          for (final cell in cells) {
            int best = 0;
            for (int i = 1; i < header.length; i++) {
              if (header[i].distance(cell) < header[best].distance(cell))
                best = i;
            }
            if (row[best].isNotEmpty) {
              throw const FormatException(
                'PDF хүснэгтийн багануудыг ялгаж чадсангүй. Эх гэрээг шалгана уу.',
              );
            }
            row[best] = cell.text;
          }
          table.add(row);
          newPage = false;
          if (total) ended = true;
          continue;
        }
        lines.add(line);
      }
    }
    if (table.length < 2)
      throw const FormatException(
        'PDF дотроос төлөх огноо, дүн бүхий хуваарь олдсонгүй.',
      );
    return parseLoanContent(
      lines: lines,
      tables: [table],
      filename: filename,
      digest: id,
    );
  } finally {
    await doc.dispose();
  }
}
