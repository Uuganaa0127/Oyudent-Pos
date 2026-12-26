import 'dart:io';

import 'package:archive/archive.dart';

// Run npm ci in tools/invoice_converter before refreshing the bundled
// third-party libraries. Normal Flutter builds use the checked-in archive.
void main() {
  final modules = File.fromUri(Platform.script).parent.uri
      .resolve('node_modules/');
  final archive = Archive();

  const libraries = {
    'xlsx.full.min.js': 'xlsx/dist/xlsx.full.min.js',
    'tesseract.min.js': 'tesseract.js/dist/tesseract.min.js',
    'pdf.min.mjs': 'pdfjs-dist/build/pdf.min.mjs',
    'pdf.worker.min.mjs': 'pdfjs-dist/build/pdf.worker.min.mjs',
    'worker.min.js': 'tesseract.js/dist/worker.min.js',
    'tesseract-core-lstm.wasm.js':
        'tesseract.js-core/tesseract-core-lstm.wasm.js',
    'eng.traineddata.gz':
        '@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz',
    'mon.traineddata.gz':
        '@tesseract.js-data/mon/4.0.0_best_int/mon.traineddata.gz',
  };
  for (final lib in libraries.entries) {
    final data = File.fromUri(modules.resolve(lib.value)).readAsBytesSync();
    archive.add(ArchiveFile.bytes(lib.key, data));
  }

  const notices = [
    'xlsx/LICENSE',
    'pdfjs-dist/LICENSE',
    'tesseract.js/LICENSE.md',
    'tesseract.js/dist/tesseract.min.js.LICENSE.txt',
    'tesseract.js/dist/worker.min.js.LICENSE.txt',
    'tesseract.js-core/LICENSE',
  ];
  final text = notices
      .map((path) {
        final license = File.fromUri(modules.resolve(path)).readAsStringSync();
        return '${path.split('/').first}\n$license';
      })
      .join('\n');
  archive.add(ArchiveFile.string('LICENSES.txt', text));
  final zip = ZipEncoder().encodeBytes(
    archive,
    level: 9,
    modified: DateTime(2000),
  );
  File('assets/invoice_converter_vendor.zip').writeAsBytesSync(zip);
}
