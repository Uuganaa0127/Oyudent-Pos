import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_excel.dart';
import 'package:oyudent_pos/services/loan_offline.dart';
import 'package:oyudent_pos/services/loan_push.dart';
import 'package:oyudent_pos/services/loan_transfer.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const _owner = '0f0e0d0c-1111-4222-8333-444455556666';

Loan _loan(String number, {bool word = false, String? owner}) {
  final draft = LoanDraft(
    id: word ? 'docx-$number' : 'manual-$number',
    borrower: 'Clinic $number',
    contractNumber: number,
    companyId: owner,
    agreementDate: DateTime.utc(2025),
    firstDue: DateTime.utc(2025, 2),
    total: 20050,
    months: 2,
    customRows: [
      Installment(
        DateTime.utc(2025, 2),
        10025,
        received: 1000,
        paidDate: DateTime.utc(2025, 1, 30),
        note: 'Test',
      ),
      Installment(DateTime.utc(2025, 3), 10025),
    ],
  );
  return Loan(draft.source, draft.rows, agreement: draft)..companyId = owner;
}

class _Tracker {
  final contracts = <LoanRow>[], payments = <LoanRow>[];
  final writes = <String>[];
  final saved = <LoanBook>[];
  int reads = 0;
  String fault = '';
  LoanRow? preview;
  bool active = true;

  void add(LoanRow contract) {
    final id = 'loan-${contracts.length}';
    contracts.add({...contract, 'id': id});
    for (final row in contract['schedules']) {
      payments.add({
        ...row as LoanRow,
        'id': 'p-${payments.length}',
        'version': 5,
        'loanId': id,
        'name': contract['name'],
      });
    }
  }

  Future<http.Response> call(http.Request request) async {
    http.Response ok(Object data) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': data})),
      200,
      headers: {'content-type': 'application/json;charset=utf-8'},
    );
    final path = request.url.path.split('/loan-tracker/').last;
    if (request.method == 'GET') {
      reads++;
      if (fault == 'offline') throw http.ClientException('offline');
      final rows = path == 'loans' ? contracts : payments;
      return ok({'items': rows, 'total': rows.length});
    }
    writes.add(path);
    if (path == 'import/preview') {
      final wire = latin1.decode(request.bodyBytes);
      final workbook = readLoanTracker(
        request.bodyBytes.sublist(
          wire.indexOf('\r\n\r\n') + 4,
          wire.lastIndexOf('\r\n--'),
        ),
      );
      final loan = workbook.loans.single;
      // Simulate an importer which retains notes but omits the native date.
      final schedules = [
        for (final row in loan.rows)
          <String, dynamic>{
            'dueDate': loanDate(row.due),
            'amount': loanAmountText(row.amount),
            'paidAmount': row.received == null
                ? null
                : loanAmountText(row.received!),
            'note': row.note,
          },
      ];
      if (fault == 'partial') schedules.removeLast();
      if (fault == 'logout') active = false;
      preview = {
        'name': loan.name,
        'companyId': null,
        'exists': fault == 'existing',
        'contractNumber': workbook.review.single[1],
        'schedules': schedules,
      };
      return ok({
        'loans': [preview],
        'errors': [],
        'warnings': [if (fault == 'warning') 'check'],
        'token': 'reviewed',
        'rowCount': schedules.length,
      });
    }
    final body = jsonDecode(utf8.decode(request.bodyBytes)) as LoanRow;
    if (path == 'contracts') {
      add((body['contracts'] as List).single);
    } else {
      expect(path, 'import/commit');
      expect(body, {'token': 'reviewed'});
      add(preview!);
    }
    if (fault == 'lost') throw http.ClientException('lost reply');
    if (fault == 'receipt') payments.first['paidAmount'] = '11';
    if (fault == 'owner') contracts.first['companyId'] = 'unrelated';
    if (fault == 'missing') contracts.clear();
    return ok({'created': 1});
  }

  Future<({LoanBook book, int synced, List<String> issues})> push(
    LoanBook book,
    List<Loan> selected, {
    LoanAccess? access,
  }) => http.runWithClient(
    () => pushLoanContracts(
      book,
      LoanApi(OyudentApi('mock')),
      selected,
      access: access ?? LoanAccess({'roleCode': 'SUPER_ADMIN'}),
      active: () => active,
      makeWorkbook: (loan) async => LoanWorkbookDraft.forServer((
        template: File('assets/loan_template.xlsx').readAsBytesSync(),
        loans: [fault == 'wrongWorkbook' ? _loan('other', word: true) : loan],
      )),
      save: (next) {
        if (fault == 'disk') return false;
        saved.add(LoanBook.restore(jsonEncode(next)));
        return true;
      },
    ),
    () => MockClient(call),
  );
}

void main() {
  test(
    'A number taken after local confirmation blocks manual and Word sync',
    () async {
      for (final word in [false, true]) {
        final tracker = _Tracker()
          ..add({
            'name': 'Unrelated customer',
            'contractNumber': '№ OY-071',
            'schedules': [
              <String, dynamic>{
                'dueDate': '2026-08-03',
                'amount': '20',
                'paidAmount': null,
              },
            ],
          });
        final offline = _loan('oy-071', word: word, owner: _owner);
        final result = await tracker.push(LoanBook([offline]), [offline]);
        expect(result.issues.single, contains(loanNumberInUse));
        expect(tracker.writes, isEmpty);
        expect(offline.serverId, isNull);
        expect(result.synced, 0);
      }
    },
  );

  test('Preflight identifies a contract by its buyer and number', () {
    final a = _loan('A');
    final renamed = Loan('“Clinic-A” ХХК № a', a.rows)..serverId = 'server';
    final otherBuyer = Loan('New name № A', a.rows)..serverId = 'other';
    final b = _loan('B');
    final secondNumber = Loan('Clinic B № C', b.rows);
    final book = LoanBook([a, renamed, otherBuyer, b, secondNumber]);
    final result = loanSyncConflicts(book, [a, b, secondNumber]);
    expect(result.keys, [a]);
    expect(result.values.every((s) => s.contains('ижил гэрээ')), isTrue);
  });
  test('Push only selected contracts, verify readback, retain local drafts and queued payments', () async {
    final tracker = _Tracker();
    final manual = _loan('A-01', owner: _owner);
    final word = _loan('A-02', word: true, owner: _owner);
    final omitted = _loan('A-03');
    final linked = _loan('A-04')..serverId = 'prior';
    final base = LoanBook(
      [manual, word, omitted, linked],
      drafts: [_loan('A-05').agreement!],
    );
    final book = queueLoanPayment(
      base,
      linked,
      linked.rows.last,
      2000,
      DateTime.utc(2025, 3),
    );
    final result = await tracker.push(book, [word, manual, manual]);
    expect(result.synced, 2, reason: result.issues.join());
    expect(tracker.writes, ['import/preview', 'import/commit', 'contracts']);
    expect(tracker.reads, greaterThanOrEqualTo(6));
    expect(tracker.saved, hasLength(2));
    expect(result.issues.single, contains(word.name));
    final saved = tracker.saved.last;
    expect(saved.loans.map((l) => l.serverId), [
      'loan-1',
      'loan-0',
      null,
      'prior',
    ]);
    expect(saved.loans[1].companyId, _owner);
    expect(tracker.contracts.first['companyId'], isNull);
    expect(saved.loans[1].rows.first.toRow(), word.rows.first.toRow());
    expect(saved.loans[1].rows.first.serverId, 'p-0');
    expect(saved.loans[1].rows.first.version, 5);
    expect(saved.pending.single.payment.received, 2000);
    expect(saved.drafts.single.contractNumber, 'A-05');
    expect(manual.serverId, isNull);
  });

  test('No write for unknown, unselected, duplicate or normalized pre-existing identities', () async {
    final tracker = _Tracker()
      ..add({
        'name': '“Clinic A-001” ХХК № a-001',
        'companyId': null,
        'schedules': [
          <String, dynamic>{
            'dueDate': '2025-02-01',
            'amount': '35',
            'paidAmount': null,
          },
        ],
      });
    final raw = Loan('No number', _loan('1').rows);
    final book = LoanBook([
      raw,
      _loan('A-001'),
      _loan('B-001'),
      _loan('b-001'),
    ]);
    final result = await tracker.push(book, [...book.loans, _loan('foreign')]);
    expect(result.synced, 0);
    expect(result.issues, hasLength(5));
    expect(tracker.writes, isEmpty);
    expect(tracker.saved, isEmpty);
  });

  test('Word never falls back to JSON or commits a mismatched or unapproved workbook', () async {
    final word = _loan('A-12', word: true);
    final book = LoanBook([word]);
    for (final fault in [
      'warning',
      'partial',
      'existing',
      'logout',
      'wrongWorkbook',
      'offline',
      'permission',
    ]) {
      final tracker = _Tracker()..fault = fault;
      final result = await tracker.push(
        book,
        [word],
        access: fault != 'permission'
            ? null
            : LoanAccess({
                'perms': [
                  'GET_API_V1_LOAN_TRACKER_LOANS',
                  'GET_API_V1_LOAN_TRACKER_PAYMENTS',
                  'POST_API_V1_LOAN_TRACKER_CONTRACTS',
                ],
              }),
      );
      expect(result.issues, isNotEmpty, reason: fault);
      expect(
        tracker.writes,
        ['wrongWorkbook', 'offline', 'permission'].contains(fault)
            ? isEmpty
            : equals(['import/preview']),
        reason: fault,
      );
      expect(tracker.saved, isEmpty);
    }
  });

  test('Ambiguous reply, conflicting readback or save failure stops the batch and never retries', () async {
    for (final fault in ['lost', 'receipt', 'owner', 'missing', 'disk']) {
      final tracker = _Tracker()..fault = fault;
      final book = LoanBook([_loan('A-61'), _loan('A-62')]);
      final result = await tracker.push(book, book.loans);
      expect(result.synced, 0, reason: fault);
      expect(result.issues, isNotEmpty);
      expect(tracker.writes, ['contracts'], reason: fault);
      expect(tracker.saved, isEmpty);
      expect(result.book.loans.first.serverId, isNull);
      if (fault == 'lost' || fault == 'disk') {
        tracker.fault = '';
        await tracker.push(book, [book.loans.first]);
        expect(tracker.writes, ['contracts']);
      }
    }
  });
}
