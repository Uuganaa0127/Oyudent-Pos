import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_excel.dart';
import 'package:oyudent_pos/services/loan_snapshot.dart';
import 'package:oyudent_pos/services/loan_transfer.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const _note = 'Эх тэмдэглэл & лавлагаа\nТөлсөн огноо 2025-01-15';
const _marker = '[OYUDENT-POS · Төлсөн огноо 2025-01-22]';
const _source = 'Жишээ №17.docx';
final _paid = DateTime.utc(2025, 1, 22);

Loan _loan() => Loan(_source, [
  Installment(
    DateTime.utc(2025, 2, 1),
    12345,
    received: 5013,
    paidDate: _paid,
    note: _note,
  ),
  Installment(
    DateTime.utc(2025, 3, 1),
    20000,
    received: 20000,
    paidDate: _paid,
  ),
  Installment(DateTime.utc(2025, 4, 1), 50000, received: 0),
  Installment(DateTime.utc(2025, 5, 1), 60000),
]);

// Same response shape as the importer's schedules. Dates must survive even
// when the server returns only the original note column and no paidDate.
class _Preview extends OyudentApi {
  _Preview([this.change]) : super('fixture');
  final void Function(LoanRow row)? change;
  late List<LoanRow> rows;
  @override
  Future<LoanRow> uploadWorkbook(
    String path,
    List<int> bytes, {
    required String filename,
  }) async {
    final loan = readLoanTracker(Uint8List.fromList(bytes)).loans.single;
    rows = [
      for (final (i, r) in loan.rows.indexed)
        {
          'dueDate': loanDate(r.due),
          'amount': r.amount / 100,
          'paidAmount': r.received == null ? null : r.received! / 100,
          'note': r.note,
          'sourceRow': i + 8,
        },
    ];
    change?.call(rows.first);
    return {
      'status': 'success',
      'data': {
        'loans': [
          <String, dynamic>{
            'name': loan.source,
            'exists': false,
            'schedules': rows,
          },
        ],
        'token': 'preview-only',
        'warnings': [],
        'errors': [],
        'rowCount': rows.length,
        'excludedCount': 0,
      },
    };
  }
}

void main() {
  final template = File('assets/loan_template.xlsx').readAsBytesSync();
  final source = _loan();
  final input = (template: template, loans: [source]);
  late LoanWorkbookDraft upload;

  setUpAll(() {
    upload = LoanWorkbookDraft.forServer(input);
  });

  test('server workbook includes both the native date and one readable receipt line', () async {
    final workbook = readLoanTracker(upload.bytes);
    final rows = workbook.loans.single.rows;
    expect(rows.map((r) => r.note), ['$_note\n$_marker', _marker, '', '']);
    expect(rows.map((r) => r.paidDate), [_paid, _paid, null, null]);
    expect(rows.map((r) => r.received), [5013, 20000, 0, null]);
    expect(source.rows.first.note, _note);
    expect(upload.book.loans.single.rows.first.note, _note);
    expect(upload.matchesUpload(source), isTrue);
    expect(upload.matchesUpload(_loan()..rows.first.received = 5000), isFalse);
    final server = _Preview();
    final preview = await upload.preview(server);
    expect(preview.ready, isTrue, reason: preview.errors.join());
    expect(preview.warnings, isEmpty);
    expect(server.rows.every((r) => !r.containsKey('paidDate')), isTrue);

    final downloaded = Loan(_source, [
      for (final (i, row) in server.rows.indexed)
        serverInstallment({...row, 'id': 'r$i', 'version': 2})!,
    ])..serverId = 'loan';
    final cache = LoanBook.restore(jsonEncode(LoanBook([downloaded])));
    final verified = LoanSnapshot.cached(cache).verifiedUpload(source);
    expect(verified, isNotNull);
    expect(
      verified!.rows.map((r) => r.toRow()),
      source.rows.map((r) => r.toRow()),
    );
    expect(verified.rows.first.serverId, 'r0');
    expect(verified.rows.first.version, 2);
    final again = LoanWorkbookDraft.forServer((
      template: template,
      loans: [verified],
    ));
    expect(
      readLoanTracker(again.bytes).loans.single.rows.first.note,
      '$_note\n$_marker',
    );
  });

  test(
    'ordinary export stays clean and does not accept a missing native date',
    () async {
      final ordinary = LoanWorkbookDraft.build(input);
      expect(
        readLoanTracker(ordinary.bytes).loans.single.rows.first.note,
        _note,
      );
      final result = await ordinary.preview(_Preview());
      expect(result.ready, isFalse);
      expect(result.errors.single, contains('хуваарь'));
      expect(
        () => LoanWorkbookDraft.forServer((
          template: template,
          loans: readLoanTracker(upload.bytes).loans,
        )),
        throwsFormatException,
      );
    },
  );

  test('preview rejects stripped, malformed or conflicting dates, changed amounts and lost notes', () async {
    for (final change in <void Function(LoanRow)>[
      (r) => r['note'] = _note,
      (r) => r['note'] = _marker,
      (r) => r['note'] = '$_note\n$_marker\n$_marker',
      (r) => r['note'] = '$_note\n${_marker.replaceFirst('01-22', '01-23')}',
      (r) => r['paidDate'] = '2025-01-23',
      (r) => r['paidDate'] = 'bad',
      (r) => r['paidAmount'] = 50.12,
      (r) => r['paidAmount'] = null,
    ]) {
      final result = await upload.preview(_Preview(change));
      expect(result.ready, isFalse);
      await expectLater(result.commit(), throwsFormatException);
    }
    final native = await upload.preview(
      _Preview((r) {
        r['paidDate'] = loanDate(_paid);
        r['note'] = _note;
      }),
    );
    expect(native.ready, isTrue);
  });

  test('A versioned correction or reversal supersedes the original Excel marker only on live rows', () {
    final source = <String, dynamic>{
      'amount': '123.45',
      'paidAmount': '50.13',
      'dueDate': '2025-02-01',
      'note': '$_note\n$_marker',
      'version': 2,
      'paidDate': '2025-01-14T00:00:00Z',
    };
    final correction = serverInstallment(source)!;
    expect(correction.paidDate, DateTime.utc(2025, 1, 14));
    expect(correction.received, 5013);
    expect(correction.note, _note);
    expect(serverInstallment({...source, 'version': 1}), isNull);
    expect(serverInstallment(source, preview: true), isNull);
    for (final amount in [0, null]) {
      final cleared = {...source, 'paidDate': null, 'paidAmount': amount};
      final installment = serverInstallment(cleared)!;
      expect(installment.received, amount);
      expect(installment.paidDate, isNull);
      expect(installment.note, _note);
      expect(serverInstallment({...source, 'paidAmount': amount}), isNull);
      expect(serverInstallment({...cleared, 'version': 1}), isNull);
      expect(serverInstallment(cleared, preview: true), isNull);
    }
  });

  test(
    'a later native receipt supersedes a stale line only for a live payment',
    () {
      final row = <String, dynamic>{
        'amount': 123.45,
        'paidAmount': 50.13,
        'dueDate': '2025-02-01',
        'note': '$_note\r\n$_marker',
      };
      expect(serverInstallment(row)!.paidDate, _paid);
      expect(serverInstallment(row)!.note, _note);
      expect(serverInstallment({...row, 'note': _note})!.paidDate, isNull);
      final newer = {...row, 'paidDate': '2025-01-23T00:00:00Z'};
      expect(serverInstallment(newer)!.paidDate, DateTime.utc(2025, 1, 23));
      expect(serverInstallment(newer)!.note, _note);
      expect(serverInstallment(newer, preview: true), isNull);
      for (final invalid in <LoanRow>[
        {'paidDate': '2025-01-21'},
        {'paidDate': 'malformed'},
        {'paidDate': '2025-01-22', 'paid_date': '2025-01-23'},
        {'paidAmount': 0},
        {'paidAmount': null},
        {'note': '$_marker\nUnrelated'},
        {'note': _marker.replaceFirst('2025', '2099')},
        {'note': _marker.replaceFirst('01-22', '02-30')},
        {'note': _marker.replaceFirst('01-22', '01-2')},
      ]) {
        expect(
          serverInstallment({...row, ...invalid}),
          isNull,
          reason: '$invalid',
        );
      }
    },
  );
}
