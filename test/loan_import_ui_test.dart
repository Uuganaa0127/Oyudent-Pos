import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

class _Picker extends FilePicker {
  String buyer = 'Customer LLC';
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(allowedExtensions, containsAll(['docx', 'xlsx', 'pdf', 'json']));
    expect(allowMultiple, isTrue);
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'schema': 'oyudent-loan-review-v1',
          'records': [
            {
              'id': 'b' * 64,
              'filename': 'loan.docx',
              'contractNumber': 'CT-001',
              'borrower': buyer,
              'currency': 'MNT',
              'agreementDate': '2023-01-01',
              'total': 100000,
              'rows': [
                {
                  'due': '2023-02-02',
                  'amount': 30000,
                  'received': 10000,
                  'paidDate': '2023-02-03',
                },
                {'due': '2023-03-02', 'amount': 70000},
              ],
            },
          ],
        }),
      ),
    );
    return FilePickerResult([
      PlatformFile(name: 'review.json', bytes: bytes, size: bytes.length),
    ]);
  }
}

void main() {
  for (final manual in [false, true]) {
    testWidgets(
      'import previews company, can cancel, persists once and shows overdue (manual $manual)',
      (tester) async {
        tester.view.physicalSize = Size(manual ? 1024 : 1380, 790);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final picker = _Picker();
        if (manual) picker.buyer = 'Unmatched clinic';
        FilePicker.platform = picker;
        Finder key(String value) => find.byKey(ValueKey(value));
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pump();
          await tester.tap(f);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }

        Future<void> start() async {
          await tap(key('loan-report-import'));
          for (
            var n = 0;
            n < 100 && key('loan-import-confirm').evaluate().isEmpty;
            n++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await tester.pump(const Duration(milliseconds: 60));
          }
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text('Зээлийн тайлан шалгах'), findsOneWidget);
        }

        await withCashier(tester, () async {
          if (find.text('Зээл').evaluate().isEmpty)
            await tap(find.byIcon(Icons.menu));
          await tap(find.text('Зээл'));
          await tester.pumpAndSettle();
          await start();
          expect(find.text('Хэтэрсэн ₮200'), findsOneWidget);
          expect(find.text('Тулгах 1'), findsOneWidget);
          expect(
            tester.widget<Checkbox>(key('loan-import-choice-0')).value,
            !manual,
          );
          await tap(find.text('Болих'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<OutlinedButton>(key('loan-companies')).onPressed,
            isNull,
          );
          await start();
          if (manual) {
            await tap(key('loan-import-company-0'));
            await tap(find.text('Customer').last);
          }
          expect(
            tester.widget<Checkbox>(key('loan-import-choice-0')).value,
            isTrue,
          );
          await tap(key('loan-import-confirm'));
          await tester.pumpAndSettle();
          await tap(key('loan-companies'));
          expect(key('loan-company-customer'), findsOneWidget);
          expect(find.text('Хэтэрсэн ₮200'), findsOneWidget);
          await tap(key('loan-company-customer'));
          await tester.pumpAndSettle();
          await start();
          expect(
            find.text('Бүртгэлтэй эсвэл давхардсан гэрээ'),
            findsOneWidget,
          );
          expect(
            tester.widget<FilledButton>(key('loan-import-confirm')).onPressed,
            isNull,
          );
          await tap(find.text('Болих'));
          await tester.pumpAndSettle();
        });
      },
    );
  }
}
