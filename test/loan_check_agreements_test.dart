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
import 'package:oyudent_pos/services/loan_excel.dart';
import 'package:oyudent_pos/services/loan_original.dart';
import 'package:oyudent_pos/services/loans.dart';

PlatformFile _file(String name, List<int> bytes) => PlatformFile(
  name: name,
  bytes: Uint8List.fromList(bytes),
  size: bytes.length,
);

PlatformFile _word(String number, {String currency = 'MNT'}) {
  String p(String text) => '<w:p><w:r><w:t>$text</w:t></w:r></w:p>';
  final table = [
    ['Төлөх огноо', 'Төлөх дүн', 'Төлсөн дүн', 'Төлсөн огноо', 'Тэмдэглэл'],
    ['2025-02-01', '500.25', '50.13', '2025-01-30', 'Хэсэгчлэн'],
    ['2025-03-01', '300', '0', '', ''],
    ['2025-04-01', '200', '', '', ''],
  ];
  final rows = table.map((row) {
    final cells = row.map((cell) => '<w:tc>${p(cell)}</w:tc>').join();
    return '<w:tr>$cells</w:tr>';
  }).join();
  final doc = Archive()
    ..addFile(
      ArchiveFile.string(
        'word/document.xml',
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
            '${p('2025-01-01 № $number')}${p('Зээлдэгч: Clinic')}${p('Нийт үнэ: 1,000.25 $currency')}'
            '<w:tbl>$rows</w:tbl></w:body></w:document>',
      ),
    );
  return _file('agreement-$number.docx', ZipEncoder().encode(doc));
}

PlatformFile _report() {
  LoanRow record(String id, String number, String currency) => {
    'id': id * 64,
    'filename': 'agreement-$number.docx',
    'currency': currency,
    'contractNumber': number,
    'borrower': 'Clinic',
    'agreementDate': '2025-01-01',
    'total': 100025,
    'rows': [
      {
        'due': '2025-02-01',
        'amount': 50025,
        'received': 5013,
        'paidDate': '2025-01-30',
        'note': 'Хэсэгчлэн',
      },
      {'due': '2025-03-01', 'amount': 30000, 'received': 0},
      {'due': '2025-04-01', 'amount': 20000},
    ],
  };
  return _file(
    'review.json',
    utf8.encode(
      jsonEncode({
        'schema': 'oyudent-loan-review-v1',
        'records': [
          record('a', 'J-001', 'MNT'),
          record('b', 'J-002', 'USD'),
          record('c', 'J-003', 'MNT'),
        ],
      }),
    ),
  );
}

class _Picker extends FilePicker {
  _Picker(this.files, this.manual);
  final bool manual;
  final List<PlatformFile> files;
  Uint8List? exported;
  Uint8List? word;
  String? wordFilename;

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
    expect(allowedExtensions, [
      'docx',
      if (!manual) ...['xlsx', 'json'],
    ]);
    expect(allowMultiple, isTrue);
    return FilePickerResult(files);
  }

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
    if (allowedExtensions?.single == 'docx') {
      expect(lockParentWindow, isTrue);
      word = bytes;
      wordFilename = fileName;
      return fileName;
    }
    expect(allowedExtensions, ['xlsx']);
    expect(fileName, startsWith('Oyudent-Loan-Draft-'));
    expect(fileName, endsWith('.xlsx'));
    exported = bytes;
    return fileName;
  }
}

class _Tracker {
  final previews = <Loan>[];
  final commits = <Object?>[];
  final writes = <String>[];

  Future<http.Response> call(http.Request request) async {
    http.Response ok(Object data) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': data})),
      200,
      headers: {'content-type': 'application/json;charset=utf-8'},
    );
    final path = request.url.path;
    if (!path.contains('/loan-tracker/')) return ok([]);
    if (request.method == 'GET') {
      if (path.endsWith('/summary')) return ok({});
      return ok({'items': [], 'total': 0});
    }
    writes.add(path.split('/loan-tracker/').last);
    expect(request.method, 'POST');
    expect(request.headers['authorization'], 'Bearer fixture');
    if (path.endsWith('/import/commit')) {
      commits.add(jsonDecode(utf8.decode(request.bodyBytes)));
      return ok({'created': 1});
    }
    expect(path, endsWith('/import/preview'));
    expect(request.headers['content-type'], startsWith('multipart/form-data'));
    // Decode the real uploaded workbook so a batched file, duplicate or wrong
    // agreement cannot pass simply because the number of requests is correct.
    final wire = latin1.decode(request.bodyBytes);
    expect(wire, contains('name="file"; filename="Oyudent-Loan-Tracker.xlsx"'));
    expect(wire, isNot(contains('word/document.xml')));
    final bytes = Uint8List.sublistView(
      request.bodyBytes,
      wire.indexOf('\r\n\r\n') + 4,
      wire.lastIndexOf('\r\n--'),
    );
    final book = readLoanTracker(bytes);
    if (book.excluded.isNotEmpty) {
      expect(book.loans, isEmpty);
      expect(book.excluded.map((r) => r[6]), [50.13, 0, null]);
      return ok({
        'token': 'must-not-commit',
        'loans': [],
        'errors': [],
        'warnings': [],
        'excludedCount': 3,
      });
    }
    final loan = book.loans.single;
    final sourceNote = loan.rows.first.note;
    expect(sourceNote, contains('Төлсөн огноо 2025-01-30'));
    previews.add(loan);
    if (loan.name == 'Clinic №A-042') return ok({});
    final rows = [
      {
        'dueDate': '2025-02-01',
        'amount': '500.25',
        'paidAmount': '50.13',
        'note': sourceNote,
      },
      {'dueDate': '2025-03-01', 'amount': 300, 'paidAmount': 0},
      if (loan.name != 'Clinic №A-043')
        {'dueDate': '2025-04-01', 'amount': 200, 'paidAmount': null},
    ];
    return ok({
      'token': 'token-${loan.name}',
      'loans': [
        {
          'name': loan.name,
          'exists': loan.name == 'Clinic №A-041',
          'schedules': rows,
        },
      ],
      'errors': [],
      'warnings': [],
      'excludedCount': 0,
      'rowCount': rows.length,
    });
  }
}

void _verifyRows(Loan loan) {
  expect(loan.rows.map((row) => row.toRow()), [
    ['2025-02-01', 50025, 5013, 'Хэсэгчлэн', '2025-01-30'],
    ['2025-03-01', 30000, 0, ''],
    ['2025-04-01', 20000, null, ''],
  ], reason: loan.name);
}

void main() {
  for (final scenario in ['auto', 'json', 'manual', 'held']) {
    final json = scenario == 'json';
    final manual = scenario == 'manual' || scenario == 'held';
    testWidgets(
      json
          ? 'Check agreements keeps JSON in the manual review inbox without uploading it'
          : '$scenario Word import keeps foreign rows separate and isolates each preview',
      (tester) async {
        final files = json
            ? [_report()]
            : [
                if (scenario != 'held')
                  for (final number in ['A-041', 'A-042', 'A-043', 'A-044'])
                    _word(number),
                _word('A-045', currency: 'EUR'),
              ];
        if (scenario == 'auto')
          files.add(_file('renamed.docx', files[3].bytes!));
        final picker = _Picker(files, manual);
        FilePicker.platform = picker;
        final api = _Tracker();
        tester.view.physicalSize = const Size(1460, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = Directory.systemTemp.createTempSync(
          'pos-check-agreements-',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final account = base64Url.encode(utf8.encode(jsonEncode(['demo'])));
        final settings = File('${dir.path}/loan-settings/$account.json');
        settings.parent.createSync(recursive: true);
        settings.writeAsStringSync('{"localAi":false}');

        Finder key(String value) => find.byKey(ValueKey(value));
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pump();
          await tester.tap(finder);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }

        Future<void> waitFor(bool Function() done) async {
          for (var n = 0; !done() && n < 300; n++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 60));
          }
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            done(),
            isTrue,
            reason: tester
                .widgetList<Text>(find.byType(Text))
                .map((e) => e.data)
                .join(' | '),
          );
        }

        await http.runWithClient(() async {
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
          await tap(find.text('Зээл').first);
          await tester.pumpAndSettle();
          if (manual) {
            await tap(key('loan-word-excel'));
            await waitFor(() => key('word-excel-ready').evaluate().isNotEmpty);
            await tap(key('word-save-excel'));
            await waitFor(() => picker.exported != null);
            final wb = readLoanTracker(picker.exported!);
            expect(wb.heldCount, 1);
            expect(wb.excluded.map((r) => r[6]), [50.13, 0, null]);
            expect(api.writes, isEmpty);
            if (scenario == 'held') {
              expect(wb.loans, isEmpty);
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
              return;
            }
            expect(wb.loans.length, 4);
            await tap(key('word-preview'));
            await waitFor(() => key('word-commit').evaluate().isNotEmpty);
            expect(api.writes, List.filled(4, 'import/preview'));
            expect(api.commits, isEmpty);
            await tap(key('word-commit'));
            await waitFor(() => api.commits.isNotEmpty);
            expect(api.commits, [
              {'token': 'token-Clinic №A-044'},
            ]);
            expect(api.writes.length, 5);
            return;
          }
          await tap(find.text('Энэ компьютер'));
          await tester.pumpAndSettle();
          await tap(key('loan-check-agreements'));
          if (json) {
            final valid = find.text('agreement-J-001.docx');
            final unsupported = find.text('agreement-J-002.docx');
            await waitFor(() => valid.evaluate().isNotEmpty);
            expect(unsupported, findsOneWidget);
            expect(find.text('agreement-J-003.docx'), findsOneWidget);
            await tap(find.widgetWithText(FilterChip, 'Шалгах'));
            expect(valid, findsNothing);
            expect(unsupported, findsOneWidget);
            expect(find.text('agreement-J-003.docx'), findsNothing);
            expect(api.writes, isEmpty);
            return;
          }
          // Import is local. The four contracts have different numbers but
          // identical borrowers and schedules, so each one is a contract. The
          // renamed copy of the last file is not a fifth one.
          await waitFor(() => key('loan-check-results').evaluate().isNotEmpty);
          const expected = [
            'Clinic №A-041',
            'Clinic №A-042',
            'Clinic №A-043',
            'Clinic №A-044',
          ];
          expect(api.writes, isEmpty);
          final saved = LoanBook.restore(
            File('${dir.path}/loan-tracker/$account.json').readAsStringSync(),
          );
          expect(saved.loans.map((l) => l.name), unorderedEquals(expected));
          saved.loans.forEach(_verifyRows);
          expect(saved.heldCount, 1);
          expect(saved.originals, hasLength(5));
          final original = saved.originalFor(
            saved.loans.firstWhere((l) => l.name == expected.first),
          )!;
          final held = saved.originalForHeld(saved.excluded.first.first)!;
          expect(
            LoanOriginalStore(settings).read(held),
            orderedEquals(files[4].bytes!),
          );
          expect(key('loan-word-print-${original.digest}'), findsOneWidget);
          await tap(key('loan-word-save-${original.digest}'));
          await waitFor(() => picker.word != null);
          expect(picker.word, orderedEquals(files.first.bytes!));
          expect(picker.wordFilename, files.first.name);
          final before = [...api.writes];
          await tap(key('loan-check-save'));
          await waitFor(() => picker.exported != null);
          final wb = readLoanTracker(picker.exported!);
          expect(wb.excluded.length, 3);
          final exported = wb.loans;
          expect(exported.length, 4);
          expect(exported.map((l) => l.name), contains('Clinic №A-044'));
          for (final loan in exported) {
            expect(expected, contains(loan.name));
            _verifyRows(loan);
          }
          expect(api.writes, before);
        }, () => MockClient(api.call));
      },
    );
  }
}
