import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_offline.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

final _day = DateTime.utc(2025, 5, 3);
final _stamp = DateTime.utc(2025, 5, 4, 13, 45);

LoanBook _reload(LoanBook book) => LoanBook.restore(jsonEncode(book));

LoanBook _queue(LoanBook book, int index, int? value) {
  final loan = book.loans.first;
  return queueLoanPayment(
    book,
    loan,
    loan.rows[index],
    value,
    (value ?? 0) > 0 ? _day : null,
  );
}

class _Tracker {
  final contract = <String, dynamic>{
    'id': 'loan-1',
    'name': 'Clinic №1',
    'companyId': 'owner',
    'contractNumber': '1',
  };
  final payments = <LoanRow>[
    {
      'id': 'p1',
      'version': 4,
      'loanId': 'loan-1',
      'name': 'Clinic №1',
      'amount': '1234.56',
      'dueDate': '2025-02-01',
      'paidAmount': '12.34',
      'paidDate': '2025-01-30',
      'note': 'Хэсэгчлэн',
    },
    {
      'id': 'p2',
      'version': 7,
      'loanId': 'loan-1',
      'name': 'Clinic №1',
      'amount': '120.00',
      'dueDate': '2025-03-01',
      'paidAmount': null,
    },
  ];
  final marks = <LoanRow>[];
  final reads = <Uri>[];
  String fault = '';
  void Function()? beforeMark;

  LoanBook snapshot() => LoanBook([
    Loan('Clinic №1', [for (final row in payments) serverInstallment(row)!])
      ..serverId = 'loan-1'
      ..serverSource = 'Clinic №1'
      ..serverNumber = '1'
      ..serverFile = 'clinic.docx'
      ..companyId = 'owner',
  ], lastSyncedAt: _stamp);

  Future<http.Response> call(http.Request request) async {
    http.Response ok(Object data) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': data})),
      200,
      headers: {'content-type': 'application/json;charset=utf-8'},
    );
    final path = request.url.path;
    if (request.method == 'GET') {
      reads.add(request.url);
      expect(
        path,
        anyOf(
          endsWith('/loan-tracker/loans'),
          endsWith('/loan-tracker/payments'),
        ),
      );
      final items = path.endsWith('/loans')
          ? [contract]
          : payments.reversed.toList();
      return ok({'items': items, 'total': items.length});
    }
    expect(path, endsWith('/loan-tracker/payments/mark'));
    final body = jsonDecode(utf8.decode(request.bodyBytes)) as LoanRow;
    marks.add(body);
    beforeMark?.call();
    final ref = (body['rows'] as List).single;
    final row = payments.singleWhere((p) => p['id'] == ref['id']);
    expect(ref['version'], row['version']);
    if (fault == 'conflict') return http.Response('{"message":"stale"}', 409);
    if (fault == 'stale') return ok(true);
    row['version']++;
    row['paidAmount'] = switch (body['action']) {
      'PAID' => row['amount'],
      'AMOUNT' => body['amount'],
      'UNPAID' => '0',
      _ => null,
    };
    row['paidDate'] = body['paidDate'];
    row['note'] = body['note'];
    if (fault == 'lost') throw http.ClientException('response lost');
    if (fault == 'wrongDate') row['paidDate'] = '2025-04-01';
    if (fault == 'older') row['version'] = 2;
    if (fault == 'wrongId') row['id'] = 'replacement';
    return ok(true);
  }

  Future<void> run(Future<void> Function(LoanApi api) action) =>
      http.runWithClient(
        () => action(LoanApi(OyudentApi('mock'))),
        () => MockClient(call),
      );
}

void main() {
  test('Capture, coalesce and undo offline edits without changing the original ledger', () {
    final book = _Tracker().snapshot();
    final next = _reload(_queue(book, 0, 34567));
    expect(book.pending, isEmpty);
    expect(book.loans.single.rows.first.received, 1234);
    final changed = _reload(_queue(next, 0, 123456));
    final p = changed.pending.single;
    expect(p.original.toRow(), [
      '2025-02-01',
      123456,
      1234,
      'Хэсэгчлэн',
      '2025-01-30',
    ]);
    expect(p.payment.toRow(), [
      '2025-02-01',
      123456,
      123456,
      'Хэсэгчлэн',
      '2025-05-03',
    ]);
    expect(p.original.serverId, 'p1');
    expect(p.original.version, 4);
    expect(p.attempted, isFalse);
    expect(changed.loans.single.serverFile, 'clinic.docx');
    expect(changed.lastSyncedAt, _stamp);
    final loan = changed.loans.single;
    final undone = queueLoanPayment(
      changed,
      loan,
      loan.rows.first,
      1234,
      DateTime.utc(2025, 1, 30),
    );
    expect(undone.pending, isEmpty);
    expect(jsonEncode(undone), jsonEncode(book));
    expect(() => _queue(book, 0, 123457), throwsFormatException);
    expect(
      () => _queue(LoanBook([Loan('Unlinked', loan.rows)]), 0, 1234),
      throwsFormatException,
    );
  });

  test('Draft changes, reconciliation and a read-only refresh cannot erase pending payments', () async {
    final tracker = _Tracker();
    await tracker.run((api) async {
      final fetched = await api.fetchBook();
      expect(fetched.loans.single.rows.first.serverId, 'p1');
      expect(fetched.loans.single.rows.first.version, 4);
      final pending = _queue(tracker.snapshot(), 0, 1500);
      final draft = LoanDraft(
        id: 'd',
        borrower: 'Other',
        contractNumber: '2',
        agreementDate: DateTime.utc(2025, 1, 1),
        firstDue: DateTime.utc(2025, 2, 1),
        months: 1,
        total: 5000,
      );
      final confirmed = pending.saveDraft(draft).confirmDraft('d');
      final reconciled = LoanBook([])..reconcile(confirmed);
      final refreshed = await api.syncBook(reconciled, submitted: const {});
      final loan = refreshed.loans.singleWhere((l) => l.serverId == 'loan-1');
      expect(loan.rows.first.received, 1500);
      expect(refreshed.lastSyncedAt, _stamp);
      expect(refreshed.pending.single.original.received, 1234);
      await expectLater(
        api.preparePayment(refreshed, loan, loan.rows.first),
        throwsFormatException,
      );
      expect(tracker.marks, isEmpty);
    });
  });

  test('Manual sync journals before each POST, verifies each receipt and keeps row versions', () async {
    final tracker = _Tracker();
    var disk = _reload(_queue(_queue(tracker.snapshot(), 0, 100025), 1, 12000));
    final checkpoints = <String>[];
    tracker.beforeMark = () {
      checkpoints.add(
        disk.pending.singleWhere((e) => e.attempted).original.serverId!,
      );
    };
    await tracker.run((api) async {
      final result = await syncLoanPayments(
        disk,
        api,
        save: (next) {
          disk = _reload(next);
          return true;
        },
      );
      expect(result.issues, isEmpty);
      expect(result.synced, 2);
      expect(checkpoints, ['p1', 'p2']);
      // Each write retains a fresh identity and schedule check both before
      // and after the mark, scoped to the exact contract on the tracker.
      expect(tracker.reads, hasLength(8));
      for (final url in tracker.reads) {
        expect(url.queryParameters['loanId'], 'loan-1');
        expect(url.queryParameters['pageSize'], '100');
      }
      expect(tracker.marks, [
        {
          'rows': [
            {'id': 'p1', 'version': 4},
          ],
          'action': 'AMOUNT',
          'amount': '1000.25',
          'paidDate': '2025-05-03',
          'note': 'Хэсэгчлэн',
        },
        {
          'rows': [
            {'id': 'p2', 'version': 7},
          ],
          'action': 'PAID',
          'paidDate': '2025-05-03',
          'note': '',
        },
      ]);
      expect(disk.pending, isEmpty);
      expect(disk.loans.single.rows.map((r) => r.version), [5, 8]);
      expect(disk.loans.single.rows.map((r) => r.received), [100025, 12000]);
      expect(disk.lastSyncedAt, _stamp);
    });
  });

  test(
    'Confirmed zero and blank use distinct actions and no paid date',
    () async {
      final tracker = _Tracker();
      await tracker.run((api) async {
        final next = _queue(_queue(tracker.snapshot(), 0, null), 1, 0);
        final result = await syncLoanPayments(next, api, save: (_) => true);
        expect(result.issues, isEmpty);
        expect(tracker.marks.map((p) => p['action']), [
          'UNCONFIRMED',
          'UNPAID',
        ]);
        expect(tracker.marks.map((p) => p['paidDate']), ['', '']);
        expect(result.book.loans.single.rows.map((r) => r.received), [null, 0]);
      });
    },
  );

  test('Any changed identity, owner, schedule, version or original receipt blocks the write', () async {
    for (final fault in [
      'owner',
      'count',
      'number',
      'name',
      'id',
      'due',
      'amount',
      'version',
      'original',
      'date',
      'note',
      'duplicate',
      'missingVersion',
      'legacy',
    ]) {
      final tracker = _Tracker();
      final row = tracker.payments.first;
      if (fault == 'legacy') row.remove('version');
      final book = _queue(tracker.snapshot(), 0, 10000);
      switch (fault) {
        case 'owner':
          tracker.contract['companyId'] = 'other';
        case 'count':
          tracker.contract['count'] = 3;
        case 'number':
          tracker.contract['contractNumber'] = '2';
        case 'name':
          tracker.contract['name'] = 'other';
        case 'id':
          row['id'] = 'new';
        case 'due':
          row['dueDate'] = '2025-01-01';
        case 'amount':
          row['amount'] = '1234.57';
        case 'version':
          row['version']++;
        case 'original':
          row['paidAmount'] = '12.35';
        case 'date':
          row['paidDate'] = '2025-01-31';
        case 'note':
          row['note'] = 'changed';
        case 'duplicate':
          tracker.payments.add({...row, 'id': 'other'});
        case 'missingVersion':
          row.remove('version');
        case 'legacy':
          row['version'] = 4;
      }
      await tracker.run((api) async {
        final result = await syncLoanPayments(book, api, save: (_) => true);
        expect(result.issues, hasLength(1), reason: fault);
        expect(result.book.pending.single.attempted, isFalse);
        expect(result.book.loans.single.rows.first.received, 10000);
        expect(tracker.marks, isEmpty, reason: fault);
      });
    }
  });

  test('A lost reply, conflict, stale or mismatched readback never resends, even after restart', () async {
    for (final fault in [
      'lost',
      'conflict',
      'stale',
      'older',
      'wrongDate',
      'wrongId',
    ]) {
      final tracker = _Tracker()..fault = fault;
      var disk = _queue(tracker.snapshot(), 0, 5000);
      bool save(LoanBook next) {
        disk = _reload(next);
        return true;
      }

      await tracker.run((api) async {
        final first = await syncLoanPayments(disk, api, save: save);
        expect(first.issues, hasLength(1), reason: fault);
        expect(disk.pending.single.attempted, isTrue);
        expect(() => _queue(disk, 0, 8000), throwsFormatException);
        tracker.fault = '';
        final retry = await syncLoanPayments(disk, api, save: save);
        expect(retry.synced, fault == 'lost' ? 1 : 0, reason: fault);
        expect(disk.pending.isEmpty, fault == 'lost', reason: fault);
        expect(tracker.marks, hasLength(1), reason: fault);
      });
    }
  });

  test('A failed pre-write save stops the POST and failed final save keeps recovery read-only', () async {
    final tracker = _Tracker();
    final book = _queue(tracker.snapshot(), 0, 5000);
    await tracker.run((api) async {
      final blocked = await syncLoanPayments(book, api, save: (_) => false);
      expect(blocked.issues, isNotEmpty);
      expect(tracker.marks, isEmpty);
      final interrupted = await syncLoanPayments(
        book,
        api,
        save: (next) => next.pending.isNotEmpty,
      );
      expect(interrupted.book.pending.single.attempted, isTrue);
      final recovered = await syncLoanPayments(
        _reload(interrupted.book),
        api,
        save: (_) => true,
      );
      expect(recovered.synced, 1);
      expect(tracker.marks, hasLength(1));
    });
  });

  test(
    'Discard only after explicit approval of an unchanged server receipt',
    () async {
      final tracker = _Tracker();
      final book = _queue(_queue(tracker.snapshot(), 0, 10000), 1, 5000);
      final entry = book.pending.first;
      tracker.payments.first
        ..['paidAmount'] = '22.00'
        ..['version'] = 5;
      await tracker.run((api) async {
        final cancelled = await acceptServerPayment(
          book,
          api,
          entry,
          confirm: (_) async => false,
        );
        expect(cancelled, isNull);
        await expectLater(
          acceptServerPayment(
            book,
            api,
            entry,
            confirm: (_) async {
              tracker.payments.first['version']++;
              return true;
            },
          ),
          throwsFormatException,
        );
        final accepted = (await acceptServerPayment(
          book,
          api,
          entry,
          confirm: (live) async {
            expect(live.received, 2200);
            return true;
          },
        ))!;
        expect(accepted.pending.single.original.serverId, 'p2');
        expect(accepted.loans.single.rows.map((r) => r.received), [2200, 5000]);
        expect(tracker.marks, isEmpty);
      });
    },
  );
}
