import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Inputs for the optional standalone converter downloaded by warehouse staff.
/// The register never renders this document or loads its OCR libraries.
typedef ConverterParts = ({
  Uint8List vendor,
  String page,
  String documents,
  String converter,
});

/// Builds one portable file, including PDF, OCR, dictionaries and notices.
/// This runs in a worker isolate on desktop. Keep binary data as bytes until
/// embedding it so the whole export does not become a large UTF-16 string.
Uint8List assembleOfflineConverter(ConverterParts parts) {
  final archive = ZipDecoder().decodeBytes(
    parts.vendor,
    verify: true,
    throwOnError: true,
  );
  Uint8List library(String name) {
    final entry = archive.findFile(name);
    if (entry == null || entry.size == 0) {
      throw FormatException('Missing invoice conversion library: $name');
    }
    return entry.content;
  }

  final output = BytesBuilder(copy: false);
  void write(String text) => output.add(utf8.encode(text));
  void script(String code) {
    final safe = code.replaceAll(
      RegExp('</script', caseSensitive: false),
      r'<\/script',
    );
    write('<script>$safe\n</script>');
  }

  write(parts.page);
  script(utf8.decode(library('xlsx.full.min.js')));
  script(utf8.decode(library('tesseract.min.js')));
  write('<script>const embedded={');
  const resources = {
    'pdf': 'pdf.min.mjs',
    'pdfWorker': 'pdf.worker.min.mjs',
    'ocrWorker': 'worker.min.js',
    'ocrCore': 'tesseract-core-lstm.wasm.js',
    'eng': 'eng.traineddata.gz',
    'mon': 'mon.traineddata.gz',
  };
  var separator = '';
  resources.forEach((key, name) {
    write('$separator"$key":"');
    write(base64Encode(library(name)));
    write('"');
    separator = ',';
  });
  write('}\n</script>');
  script(parts.documents);
  script(parts.converter);
  final licenses = utf8
      .decode(library('LICENSES.txt'))
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;');
  write('<template id="licenses">$licenses</template>');
  return output.takeBytes();
}
