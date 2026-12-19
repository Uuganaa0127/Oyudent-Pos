import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/loan_excel.dart';

class _Picker extends FilePicker {
  _Picker(this.bytes);
  final Uint8List bytes;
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
  }) async => FilePickerResult([
    PlatformFile(name: 'tracker.xlsx', size: bytes.length, bytes: bytes),
  ]);
}

void main() {
  final today = loanToday();
  final template = File('assets/loan_template.xlsx').readAsBytesSync();
  Uint8List sample({int? payment}) => loanExcel(
    template,
    [
      Loan('Sample №1.docx', [
        Installment(
          today.subtract(const Duration(days: 1)),
          100000,
          received: payment,
        ),
        Installment(today, 150000, received: 50000),
        Installment(today, 90000),
      ]),
    ],
    today,
    review: [
      ['Held', '№2', 'Евро', 'EUR', 1, 500, 'Check'],
    ],
    excluded: [
      ['Held', 1, '2026-01-01', 'EUR', 500, 'Евро'],
    ],
  );

  test('Re-import retains local receipts and exact client links, reports conflicts', () {
    final current = readLoanTracker(sample(payment: 0));
    current.loans.single.companyId = 'buyer';
    final fresh = readLoanTracker(sample());
    expect(fresh.reconcile(current).kept, 1);
    expect(fresh.forCompany('buyer').single.overdue(today), 100000);
    expect(fresh.week(today), 190000);
    expect(fresh.loans.single.next(today)!.amount, 190000);
    expect(fresh.loans.single.scheduled(today), 240000);
    final different = readLoanTracker(sample(payment: 10));
    expect(different.reconcile(current).conflicts, 1);
    expect(different.loans.single.rows.first.received, 10);
    final changed = LoanBook([
      Loan('Sample №1.docx', [Installment(today, 1000)]),
    ]);
    expect(changed.reconcile(current).replaced, 1);
    expect(changed.forCompany('buyer'), isEmpty);
  });

  test('Only active rows enter totals, blanks remain unverified, invalid receipts rejected', () {
    final book = LoanBook.restore(jsonEncode(readLoanTracker(sample())));
    expect(book.rowCount, 3);
    expect(book.loans.single.unverified(today), 1);
    expect(book.loans.single.overdue(today), 0);
    expect(book.heldCount, 1);
    expect(book.review.single.last, 'Check');
    expect(
      () => readLoanTracker(sample(payment: 100001)),
      throwsFormatException,
    );
    expect(() => readLoanTracker(template), throwsFormatException);
  });

  test('Suggest unique customer names without assigning links', () {
    final book = readLoanTracker(sample());
    expect(
      suggestLoanCompanies(book, {'a': 'Sample ХХК', 'b': 'sample'}),
      isEmpty,
    );
    expect(
      suggestLoanCompanies(book, {
        'a': 'Sample ХХК',
        'b': 'Sample clinic',
      })[book.loans.single],
      'a',
    );
    expect(book.loans.single.companyId, isNull);
  });
  testWidgets(
    'Import, link a company, record payment and restore on checkout for this account only',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 980);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final dir = Directory.systemTemp.createTempSync('pos-tracker-');
      addTearDown(() => dir.deleteSync(recursive: true));
      FilePicker.platform = _Picker(sample());
      Future<void> tap(String label) async {
        final item = find.text(label).first;
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> login(String account) async {
        await tester.pumpWidget(
          MaterialApp(
            home: PosShell(
              key: ValueKey(account),
              accountId: account,
              initialToken: 'fixture',
              draftDirectory: dir,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await login('one');
          await tap('Зээл');
          await tester.runAsync(() async {
            await tester.tap(find.text('Excel оруулах'));
            for (int i = 0; i < 100; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              if (tester.binding.hasScheduledFrame) await tester.pump();
              if (find.text('Оруулах').evaluate().isNotEmpty) break;
            }
          });
          await tester.pump(const Duration(milliseconds: 400));
          await tester.runAsync(() async {
            await tester.tap(find.text('Оруулах'));
            await Future<void>.delayed(Duration.zero);
          });
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.text('Sample №1'), findsOneWidget);
          await tap('Sample №1');
          await tap('Байгууллагатай холбох');
          await tap('Customer');
          final edit = find.byIcon(Icons.edit_outlined).first;
          await tester.ensureVisible(edit);
          await tester.tap(edit);
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextFormField), '700');
          await tap('Хадгалах');
          final restored = LoanBook.restore(
            Directory('${dir.path}/loan-tracker')
                .listSync()
                .whereType<File>()
                .single
                .readAsStringSync(),
          );
          expect(restored.forCompany('c').single.overdue(today), 30000);
          await login('other');
          await tap('Зээл');
          expect(find.text('Sample №1'), findsNothing);
          await login('one');
          expect(find.textContaining('Зээл (1)'), findsOneWidget);
          await tester.tap(find.textContaining('Зээл (1)'));
          await tester.pumpAndSettle();
          expect(find.text('Sample №1'), findsOneWidget);
        },
        () => MockClient((request) async {
          final path = request.url.path;
          final data = path.endsWith('/company/ref')
              ? [
                  {'id': 'c', 'name': 'Customer'},
                ]
              : path.endsWith('/branch/ref')
              ? [
                  {'id': 'b', 'name': 'Branch'},
                ]
              : [];
          return http.Response(jsonEncode({'data': data}), 200);
        }),
      );
    },
  );
}
