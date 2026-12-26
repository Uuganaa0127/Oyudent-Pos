import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/offline_converter.dart';

void main() {
  test('offline converter includes both OCR languages, scripts, PDF worker and notices', () {
    String source(String name) =>
        File('tools/invoice_converter/$name').readAsStringSync();
    final bytes = assembleOfflineConverter((
      vendor: File('assets/invoice_converter_vendor.zip').readAsBytesSync(),
      page: source('page.html'),
      documents: source('documents.js'),
      converter: source('converter.js'),
    ));
    final html = utf8.decode(bytes);
    expect(html.startsWith(source('page.html')), isTrue);
    expect(html.contains(source('documents.js')), isTrue);
    expect(html.contains(source('converter.js')), isTrue);
    expect(html.contains('<template id="licenses">xlsx'), isTrue);
    const start = '<script>const embedded=';
    final index = html.indexOf(start) + start.length;
    final content = html.substring(index, html.indexOf('\n</script>', index));
    final resources = jsonDecode(content) as Map<String, dynamic>;
    for (final key in ['pdf', 'pdfWorker', 'ocrWorker', 'ocrCore']) {
      expect(base64Decode(resources[key]).isNotEmpty, isTrue, reason: key);
    }
    for (final key in ['eng', 'mon']) {
      final trainedData = base64Decode(resources[key]);
      expect(trainedData.take(2), [0x1f, 0x8b], reason: key);
    }
  });
}
