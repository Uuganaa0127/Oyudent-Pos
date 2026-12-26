# Offline invoice converter

The POS and warehouse interfaces run in Flutter. When a user saves the optional
standalone converter, Dart assembles the portable HTML document in memory. The
saved document can read spreadsheets, PDFs and images offline in a browser.
It embeds the PDF worker and both English and Mongolian OCR data.

The template and scripts in this directory are Flutter assets. Edit them directly.
Regular builds use the checked-in third-party files and license notices in
**assets/invoice_converter_vendor.zip**. They require no Node.js installation.

## Updating third-party libraries

With Flutter dependencies resolved, run these commands from the project root.

```sh
npm ci --ignore-scripts --prefix tools/invoice_converter
dart tools/invoice_converter/build.dart
flutter test test/offline_converter_test.dart
```

Review the package lock and vendor archive together. The builder uses dependencies
pinned in this directory and includes third-party notices with the exported file.
