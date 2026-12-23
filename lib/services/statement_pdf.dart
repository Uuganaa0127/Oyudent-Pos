import 'dart:typed_data';

import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'bank_match.dart';

// Reconstruct table columns from text coordinates. Reject image-only statements.
Future<Statement> statementPdf(Uint8List bytes) async {
  await pdfrxInitialize();
  final doc = await PdfDocument.openData(bytes, sourceName: 'statement');
  try {
    if (doc.pages.length > 100)
      throw const FormatException('100 хүртэл хуудас сонгоно уу.');
    final grid = <List<String>>[];
    for (final page in doc.pages) {
      final text = await page.loadText();
      if (text == null || text.fullText.trim().isEmpty)
        throw const FormatException(
          'Зураг хэлбэрийн PDF байна. Excel эсвэл CSV хуулга ашиглана уу.',
        );
      final lines = <int, List<int>>{};
      for (
        int i = 0;
        i < text.fullText.length && i < text.charRects.length;
        i++
      ) {
        if (text.fullText[i].trim().isEmpty) continue;
        final rect = text.charRects[i];
        final y = ((rect.top + rect.bottom) / 2).round();
        final key =
            [
              y,
              y - 1,
              y + 1,
              y - 2,
              y + 2,
              for (int delta = 3; delta <= 5; delta++) ...[
                y - delta,
                y + delta,
              ],
            ].where(lines.containsKey).firstOrNull ??
            y;
        lines.putIfAbsent(key, () => []).add(i);
      }
      final ys = lines.keys.toList()..sort((a, b) => b.compareTo(a));
      List<double> anchors = [];
      for (final y in ys) {
        final indices = lines[y]!
          ..sort(
            (a, b) => text.charRects[a].left.compareTo(text.charRects[b].left),
          );
        final fields = <String>[], starts = <double>[];
        double? right;
        int? previous;
        for (final i in indices) {
          final r = text.charRects[i];
          final gap = r.left - (right ?? r.left);
          if (right == null || gap > 7) {
            starts.add(r.left);
            fields.add('');
          } else if (previous != null &&
              i > previous + 1 &&
              text.fullText.substring(previous + 1, i).trim().isEmpty) {
            fields.last += ' ';
          }
          fields.last += text.fullText[i];
          right = r.right;
          previous = i;
        }
        if (fields.map(bankColumn).contains('day') &&
            fields.map(bankColumn).contains('credit')) {
          anchors = starts;
          grid.add(fields);
          continue;
        }
        if (anchors.isEmpty) continue;
        final values = List.filled(anchors.length, '');
        for (final (i, x) in starts.indexed) {
          var best = 0;
          for (int k = 1; k < anchors.length; k++) {
            if ((x - anchors[k]).abs() < (x - anchors[best]).abs()) best = k;
          }
          values[best] = '${values[best]} ${fields[i]}'.trim();
        }
        grid.add(values);
      }
      if (anchors.isEmpty)
        throw const FormatException(
          'PDF хүснэгтийн баганыг таньсангүй. XLSX эсвэл CSV ашиглана уу.',
        );
    }
    return parseRows(grid);
  } finally {
    await doc.dispose();
  }
}
