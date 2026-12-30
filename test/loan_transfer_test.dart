import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_docx.dart';
import 'package:oyudent_pos/services/loan_excel.dart';
import 'package:oyudent_pos/services/loan_transfer.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const name = 'Clinic №A-045';
Uint8List _doc() {
  String p(String s) => '<w:p><w:r><w:t>$s</w:t></w:r></w:p>';
  final table = [
    ['Төлөх огноо', 'Төлөх дүн', 'Төлсөн дүн', 'Төлсөн огноо', 'Тэмдэглэл'],
    ['2025-02-01', '500.25', '50.13', '2025-01-30', 'Хэсэгчлэн'],
    ['2025-03-01', '300', '0', '', ''],
    ['2025-04-01', '200', '', '', ''],
  ];
  final rows = table
      .map(
        (row) =>
            '<w:tr>${row.map((cell) => '<w:tc>${p(cell)}</w:tc>').join()}</w:tr>',
      )
      .join();
  final doc = Archive()
    ..addFile(
      ArchiveFile.string(
        'word/document.xml',
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
            '${p('2025-01-01 № A-045')}${p('Зээлдэгч: Clinic')}${p('Нийт үнэ: 1,000.25 MNT')}'
            '<w:tbl>$rows</w:tbl></w:body></w:document>',
      ),
    );
  return Uint8List.fromList(ZipEncoder().encode(doc));
}

LoanWorkbookDraft _draft() {
  final d = parseLoanDocx(_doc(), 'bind.docx').draft('');
  return LoanWorkbookDraft.build((
    template: File('assets/loan_template.xlsx').readAsBytesSync(),
    loans: [Loan(d.source, d.rows, agreement: d)],
  ));
}

List<LoanRow> _rows() => [
  {
    'dueDate': '2025-02-01',
    'amount': '500.25',
    'paidAmount': '50.13',
    'paidDate': '2025-01-30',
    'note': 'Хэсэгчлэн',
  },
  {
    'dueDate': '2025-03-01',
    'amount': '300.00',
    'paidAmount': 0,
    'paidDate': null,
  },
  {
    'dueDate': '2025-04-01',
    'amount': 200,
    'paidAmount': null,
    'paidDate': null,
  },
];

LoanRow _preview([List<LoanRow>? schedules]) => {
  'token': 'check-123',
  'loans': [
    <String, dynamic>{
      'name': name,
      'exists': false,
      'schedules': schedules ?? _rows(),
    },
  ],
  'errors': [],
  'warnings': [],
  'excludedCount': 0,
  'rowCount': 3,
};

http.Response _ok(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': data})),
  200,
  headers: {'content-type': 'application/json;charset=utf-8'},
);

class _Picker extends FilePicker {
  Uint8List? exported;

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
    expect(allowedExtensions, ['xlsx']);
    expect(fileName, startsWith('Oyudent-Loan-Draft-'));
    exported = bytes;
    return fileName;
  }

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
    expect(allowedExtensions, ['docx']);
    final bytes = _doc();
    return FilePickerResult([
      PlatformFile(name: 'bind.docx', bytes: bytes, size: bytes.length),
    ]);
  }
}

void main() {
  test('Word to XLSX sends just the reviewed workbook, then a single confirmation token', () async {
    final draft = _draft();
    final loan = draft.book.loans.single;
    expect(loan.name, name);
    expect(loan.rows.map((r) => r.toRow()), [
      ['2025-02-01', 50025, 5013, 'Хэсэгчлэн', '2025-01-30'],
      ['2025-03-01', 30000, 0, ''],
      ['2025-04-01', 20000, null, ''],
    ]);
    final calls = <String>[];
    await http.runWithClient(
      () async {
        final result = await draft.preview(OyudentApi('token'));
        expect(result.ready, isTrue, reason: result.errors.join());
        expect(calls, ['preview']);
        expect(await result.commit(), 1);
        await expectLater(result.commit(), throwsFormatException);
        expect(calls, ['preview', 'commit']);
      },
      () => MockClient((r) async {
        expect(r.method, 'POST');
        expect(r.headers['authorization'], 'Bearer token');
        final action = r.url.pathSegments.last;
        expect(r.url.path, endsWith('/loan-tracker/import/$action'));
        calls.add(action);
        if (action == 'preview') {
          final wire = latin1.decode(r.bodyBytes);
          expect(r.headers['content-type'], startsWith('multipart/form-data'));
          expect(
            wire,
            contains('name="file"; filename="Oyudent-Loan-Tracker.xlsx"'),
          );
          expect(wire.contains(latin1.decode(draft.bytes)), isTrue);
          expect(wire, isNot(contains('word/document.xml')));
          return _ok(_preview());
        }
        expect(jsonDecode(r.body), {'token': 'check-123'});
        return _ok({'created': 1, 'skipped': 0});
      }),
    );
  });

  test(
    'server discrepancies and duplicate-only previews cannot be committed',
    () async {
      final draft = _draft();
      for (final change in <void Function(LoanRow, LoanRow, List<LoanRow>)>[
        (p, l, r) => l['exists'] = true,
        (p, l, r) => p.remove('token'),
        (p, l, r) => p['errors'] = ['invalid'],
        (p, l, r) => p['excludedCount'] = 1,
        (p, l, r) => p['rowCount'] = 4,
        (p, l, r) => l['name'] = 'Other',
        (p, l, r) => l.remove('schedules'),
        (p, l, r) => r.removeLast(),
        (p, l, r) => r.first['paidDate'] = '2025-02-01',
        (p, l, r) => r.last['paidDate'] = 'bad',
        (p, l, r) => r[1].remove('paidAmount'),
        (p, l, r) => r.first.remove('note'),
        (p, l, r) => r.first['amount'] = 500.26,
        (p, l, r) => r.first['paidAmount'] = 50.14,
        (p, l, r) => r.last['paidAmount'] = 0,
        (p, l, r) => r.last['dueDate'] = '2025-03-01',
      ]) {
        final data = _preview();
        final loan = data['loans'].single;
        change(data, loan, loan['schedules']);
        await http.runWithClient(
          () async {
            final result = await draft.preview(OyudentApi('t'));
            expect(result.ready, isFalse, reason: '$data');
            await expectLater(result.commit(), throwsFormatException);
          },
          () => MockClient((r) async {
            expect(r.url.path, endsWith('/preview'));
            return _ok(data);
          }),
        );
      }
    },
  );

  test(
    'older summary-only previews allow blank schedules with a visible warning',
    () async {
      final draft = LoanWorkbookDraft.build((
        template: File('assets/loan_template.xlsx').readAsBytesSync(),
        loans: [
          Loan(name, [Installment(DateTime.utc(2025, 2, 1), 50025)]),
        ],
      ));
      await http.runWithClient(
        () async {
          final result = await draft.preview(OyudentApi('fixture'));
          expect(result.ready, isTrue, reason: result.errors.join());
          expect(result.warnings.single, contains('зөвхөн нэрийг'));
        },
        () => MockClient(
          (r) async => _ok({
            ..._preview(),
            'rowCount': 1,
            'loans': {
              'items': [
                {'name': name, 'exists': false},
              ],
            },
          }),
        ),
      );
    },
  );

  for (final draftOnly in [true, false]) {
    testWidgets(
      draftOnly ? 'cashier can save a Word draft locally without sending it' : 'cashier previews Word, cancels, commits Excel, links company then confirms one paid installment',
      (tester) async {
        tester.view.physicalSize = const Size(1380, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = Directory.systemTemp.createTempSync('pos-word-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final account = base64Url.encode(utf8.encode(jsonEncode(['demo'])));
        final settings = File('${dir.path}/loan-settings/$account.json');
        settings.parent.createSync(recursive: true);
        settings.writeAsStringSync('{"localAi":false}');
        final picker = _Picker();
        FilePicker.platform = picker;
        Finder key(String k) => find.byKey(ValueKey(k));
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pump();
          await tester.tap(f);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 380));
        }

        Future<void> waitFor(String k) async {
          for (var n = 0; n < 120 && key(k).evaluate().isEmpty; n++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 60));
          }
          await tester.pump(const Duration(milliseconds: 380));
          expect(
            key(k),
            findsOneWidget,
            reason: tester
                .widgetList<Text>(find.byType(Text))
                .map((e) => e.data)
                .join(' | '),
          );
        }

        final writes = <String>[];
        const company = '00000000-0000-4000-8000-000000000001';
        String? owner;
        bool saved = false, paid = false;
        var paymentReads = 0;
        List<LoanRow>? importedRows;
        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MaterialApp(
                home: PosShell(
                  initialToken: 'fixture',
                  accountId: 'demo',
                  draftDirectory: dir,
                  loanAccess: LoanAccess({'roleCode': 'SUPER_ADMIN'}),
                  reportClock: () => DateTime.utc(2026, 12, 27, 1),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tap(find.text('Зээл'));
            await tester.pumpAndSettle();
            await tap(key('loan-word-excel'));
            await waitFor('word-excel-ready');
            expect(find.text(name), findsOneWidget);
            expect(writes, isEmpty);
            if (draftOnly) {
              await tap(key('loan-import-choice-0'));
              expect(key('word-excel-ready'), findsNothing);
              expect(
                tester.widget<OutlinedButton>(key('word-save-excel')).onPressed,
                isNull,
              );
              await tap(key('loan-import-choice-0'));
              await waitFor('word-excel-ready');
              await tap(key('word-save-drafts'));
              await tester.pumpAndSettle();
              final ledger = File('${dir.path}/loan-tracker/$account.json');
              final book = LoanBook.restore(ledger.readAsStringSync());
              expect(book.loans, isEmpty);
              expect(book.drafts.single.source, name);
              expect(book.drafts.single.companyId, company);
              expect(book.drafts.single.rows.first.toRow(), [
                '2025-02-01',
                50025,
                5013,
                'Хэсэгчлэн',
                '2025-01-30',
              ]);
              await tap(key('loan-word-excel'));
              await waitFor('word-excel-ready');
              expect(
                tester.widget<FilledButton>(key('word-preview')).onPressed,
                isNull,
              );
              expect(
                tester
                    .widget<OutlinedButton>(key('word-save-drafts'))
                    .onPressed,
                isNull,
              );
              await tap(key('word-save-excel'));
              expect(readLoanTracker(picker.exported!).loans.single.name, name);
              await tap(find.text('Болих').last);
              await tester.pumpAndSettle();
              expect(writes, isEmpty);
              return;
            }
            await tap(key('word-save-excel'));
            expect(picker.exported, isNotNull);
            expect(writes, isEmpty);
            await tap(key('word-preview'));
            await waitFor('word-commit');
            await tap(find.text('Болих').last);
            expect(writes, ['preview']);
            await tap(key('word-preview'));
            await waitFor('word-commit');
            await tap(key('word-commit'));
            await tester.pumpAndSettle();
            expect(writes, ['preview', 'preview', 'commit', 'company']);
            expect(owner, company);
            expect(key('word-preview'), findsNothing);
            expect(find.text(name), findsOneWidget);
            await tap(find.text('Төлөлт').first);
            await tester.pumpAndSettle();
            await tap(key('tracker-paid-p2'));
            expect(paid, isFalse);
            final before = paymentReads;
            await tap(find.text('Серверт хадгалах'));
            await tester.pumpAndSettle();
            expect(writes, ['preview', 'preview', 'commit', 'company', 'mark']);
            expect(paymentReads, greaterThan(before));
            expect(key('tracker-paid-p2'), findsNothing);
          },
          () => MockClient((r) async {
            final path = r.url.path;
            if (path.endsWith('/company/ref'))
              return _ok([
                {'id': company, 'name': 'Clinic'},
              ]);
            if (!path.contains('/loan-tracker/')) return _ok([]);
            if (r.method == 'POST') writes.add(r.url.pathSegments.last);
            if (path.endsWith('/import/preview')) {
              final wire = latin1.decode(r.bodyBytes);
              expect(
                wire,
                contains('name="file"; filename="Oyudent-Loan-Tracker.xlsx"'),
              );
              expect(wire, isNot(contains('word/document.xml')));
              final bytes = Uint8List.sublistView(
                r.bodyBytes,
                wire.indexOf('\r\n\r\n') + 4,
                wire.lastIndexOf('\r\n--'),
              );
              final local = readLoanTracker(picker.exported!).loans.single;
              final sent = readLoanTracker(bytes).loans.single;
              expect(sent.sameSchedule(local), isTrue);
              expect(sent.name, name);
              expect(local.rows.first.toRow(), [
                '2025-02-01',
                50025,
                5013,
                'Хэсэгчлэн',
                '2025-01-30',
              ]);
              expect(sent.rows.map((row) => row.toRow()), [
                [
                  '2025-02-01',
                  50025,
                  5013,
                  'Хэсэгчлэн\n[OYUDENT-POS · Төлсөн огноо 2025-01-30]',
                  '2025-01-30',
                ],
                ['2025-03-01', 30000, 0, ''],
                ['2025-04-01', 20000, null, ''],
              ]);
              // The Excel importer echoes notes and source rows, without
              // a paidDate field. Use the same rows for subsequent GETs.
              importedRows = [
                for (final (i, row) in sent.rows.indexed)
                  {
                    'dueDate': loanDate(row.due),
                    'amount': row.amount / 100,
                    'paidAmount': row.received == null
                        ? null
                        : row.received! / 100,
                    'note': row.note,
                    'sourceRow': i + 8,
                  },
              ];
              return _ok(_preview(importedRows));
            }
            if (path.endsWith('/import/commit')) {
              expect(jsonDecode(r.body), {'token': 'check-123'});
              saved = true;
              return _ok({'created': 1});
            }
            if (path.endsWith('/loans/c1/company')) {
              expect(saved, isTrue);
              expect(owner, isNull);
              expect(jsonDecode(r.body), {'companyId': company});
              owner = company;
              return _ok(true);
            }
            if (path.endsWith('/payments/mark')) {
              final body = jsonDecode(r.body) as Map;
              expect(
                body.remove('requestId'),
                matches(RegExp(r'^[0-9a-f-]{36}$')),
              );
              expect(body, {
                'action': 'PAID',
                'paidDate': loanDate(loanToday()),
                'note': '',
                'rows': [
                  {'id': 'p2', 'version': 7},
                ],
              });
              paid = true;
              return _ok({'updated': 1});
            }
            if (path.endsWith('/summary')) return _ok({});
            if (path.endsWith('/payments')) {
              paymentReads++;
              final rows = [
                if (saved)
                  for (final (i, row) in importedRows!.indexed)
                    {
                      ...row,
                      'id': 'p${i + 1}',
                      'name': name,
                      'loanId': 'c1',
                      'version': 7,
                      if (i == 1 && paid) ...{
                        'version': 8,
                        'paidAmount': 300,
                        'paidDate': loanDate(loanToday()),
                      },
                    },
              ];
              return _ok({'items': rows, 'total': rows.length});
            }
            return _ok({
              'items': [
                if (saved)
                  {
                    'id': 'c1',
                    'name': name,
                    'contractNumber': 'A-045',
                    'companyId': owner,
                  },
              ],
              'total': saved ? 1 : 0,
            });
          }),
        );
      },
    );
  }
}
