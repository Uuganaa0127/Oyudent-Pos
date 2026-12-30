import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import 'cashier_fixture.dart';

class _AgreementPicker extends FilePicker {
  final files = <String, Uint8List>{};

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    files[allowedExtensions!.single] = bytes!;
    return fileName;
  }
}

void main() {
  testWidgets(
    'Saved draft shows the same repayment terms in Word and print preview',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 960);
      addTearDown(tester.view.reset);
      final picker = _AgreementPicker();
      FilePicker.platform = picker;
      Future<void> tap(String label) async {
        final item = find.text(label).last;
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> type(String label, String value) async {
        final item = find.byKey(ValueKey(label));
        await tester.ensureVisible(item);
        await tester.enterText(item, value);
        await tester.pumpAndSettle();
      }

      await withCashier(tester, () async {
        await tap('Зээл');
        await tap('Шинэ зээл');
        await type('Гэрээний дугаар', 'TEST-01');
        await type('Зээлдэгчийн нэр', 'Жишээ эмнэлэг');
        await type('Зээлдүүлэгчийн захирлын нэр (монголоор)', 'Жишээ');
        await type('Нийт үнэ (₮)', '1350000');
        await type('Урьдчилгаа (₮)', '100000');
        await tap('12 сар');
        final regular = find.byKey(const ValueKey('loan-mode-regular'));
        await tester.ensureVisible(regular);
        await tester.tap(regular);
        await tester.pumpAndSettle();
        await type('Сар бүр төлөх дүн (₮)', '100000');
        await type('Нэмэлт тайлбар', 'Жишээ тоног төхөөрөмж');
        await tap('Ноорог хадгалах');
        await tap('Жишээ эмнэлэг №TEST-01');
        await tap('Хуваарь хянах');
        expect(find.text('Зээлийн нөхцөл'), findsOneWidget);
        await tap('Word хадгалах');
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (tester
                  .widget<FilledButton>(
                    find.byKey(const ValueKey('word-file-save')),
                  )
                  .onPressed !=
              null)
            break;
        }
        await tester.pumpAndSettle();
        expect(
          find.textContaining('сүүлийн сард 150,000 төгрөг'),
          findsWidgets,
        );
        expect(find.text('Гэрээнд орох стандарт заалтууд'), findsOneWidget);
        await tap('Хадгалах (.docx)');
        final doc = ZipDecoder().decodeBytes(
          picker.files['docx']!,
          verify: true,
        );
        final text = XmlDocument.parse(
          utf8.decode(doc.findFile('word/document.xml')!.content),
        ).rootElement.innerText;
        expect(text, contains('Зээлийн нөхцөл'));
        expect(text, contains('сүүлийн сард 150,000 төгрөг'));
        expect(text, contains('сарын 2 /Хоёр/ хувийн хүү'));
        expect(text, contains('хоног тутам 0,5 %-ийн алданги'));

        final printButton = find.text('Ноорог хэвлэх');
        await tester.ensureVisible(printButton);
        await tester.tap(printButton);
        for (var i = 0; i < 150 && find.byType(Image).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(Image), findsWidgets);
        await tap('PDF хадгалах');
        expect(ascii.decode(picker.files['pdf']!.take(5).toList()), '%PDF-');
        await tap('Хаах');
        expect(tester.takeException(), isNull);
      });
    },
  );
}
