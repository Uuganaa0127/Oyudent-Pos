import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_review.dart';
import 'package:oyudent_pos/services/loan_snapshot.dart';
import 'package:oyudent_pos/services/loan_transfer.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const _name = 'Туршилт Эмч №17';
final _due = DateTime.utc(2025, 3, 4);
final _paid = DateTime.utc(2025, 3, 1);

Loan _loan(
  String source, {
  int? receipt,
  int amount = 12345,
  String note = '',
}) => Loan(source, [
  Installment(
    _due,
    amount,
    received: receipt,
    note: note,
    paidDate: (receipt ?? 0) > 0 ? _paid : null,
  ),
]);

class _Pages extends LoanApi {
  _Pages() : super(OyudentApi(''));

  final contracts = <LoanRow>[], rows = <LoanRow>[];
  final calls = <String>[];
  int? pageCap = 1;
  int inFlight = 0, peakInFlight = 0;
  void Function(LoanRow)? mutate;

  void add(
    String id, {
    String name = _name,
    String? number,
    String? file,
    int? paid,
    int version = 2,
    String? company,
  }) {
    contracts.add({
      'id': id,
      'name': name,
      'contractNumber': number,
      'sourceFile': file,
      'companyId': company,
      'scheduleCount': 1,
    });
    rows.add({
      'id': 'r$id',
      'loanId': id,
      'name': name,
      'version': version,
      'dueDate': loanDate(_due),
      'amount': '123.45',
      'paidAmount': paid,
      'paidDate': (paid ?? 0) > 0 ? loanDate(_paid) : null,
    });
  }

  @override
  Future<LoanRow> page({
    required bool payments,
    required int number,
    int pageSize = 12,
    String q = '',
    String? loanId,
    String status = 'ALL',
    String from = '',
    String to = '',
  }) async {
    expect([q, status, from, to], ['', 'ALL', '', '']);
    expect(loanId, isNull);
    final source = payments ? rows : contracts;
    calls.add('${payments ? 'p' : 'c'}$number');
    inFlight++;
    if (inFlight > peakInFlight) peakInFlight = inFlight;
    await Future<void>.value();
    inFlight--;
    final size = pageCap ?? (pageSize > 100 ? 20 : pageSize);
    final data = <String, dynamic>{
      'page': number,
      'total': source.length,
      'items': source.skip((number - 1) * size).take(size).toList(),
    };
    if (payments && number == 2) mutate?.call(data);
    return data;
  }
}

ReviewedAgreement _review({
  String number = '17',
  String name = 'Туршилт Эмч',
  String filename = 'example.docx',
  String currency = 'MNT',
  bool incomplete = false,
}) => ReviewedAgreement({
  'filename': filename,
  'borrower': name,
  'contractNumber': number,
  'currency': currency,
  'rows': [
    {
      if (!incomplete) 'due': loanDate(_due),
      if (incomplete) 'rawDue': '03/??',
      'amount': 12345,
      'received': 321,
      'rawPaidDate': '03/01',
    },
  ],
});

void main() {
  test(
    'New registration checks every server page without reading payments',
    () async {
      final api = _Pages()
        ..add('1', name: 'Other', number: ' № А-007 ')
        ..add('2', name: 'Different buyer №b-12')
        ..add('3', name: 'Legacy', file: 'Clinic №E-3.docx');
      api.contracts.last['contract_number'] = 44;
      for (final number in ['а–007', 'B - 12', '№ 44', 'E-3']) {
        await expectLater(api.checkNewNumber(number), throwsFormatException);
      }
      await api.checkNewNumber('A-012');
      expect(api.calls, [
        for (var i = 0; i < 5; i++) ...['c1', 'c2', 'c3'],
      ]);
      api.contracts.last['id'] = '1';
      await expectLater(api.checkNewNumber('A-012'), throwsFormatException);
    },
  );

  test(
    '120 contracts and 360 payments take six reads, at most two in flight',
    () async {
      final api = _Pages()..pageCap = null;
      for (var i = 0; i < 120; i++) {
        api.add('$i', name: 'Clinic $i №$i', number: '$i');
        api.contracts.last
          ..remove('scheduleCount')
          ..['count'] = 3;
        final row = api.rows.last;
        for (final month in [4, 5]) {
          api.rows.add({
            ...row,
            'id': 'r$i-$month',
            'dueDate': '2025-0$month-04',
          });
        }
      }
      final snapshot = await LoanSnapshot.fetch(api);
      expect(api.peakInFlight, 2);
      expect(api.calls, unorderedEquals(['c1', 'c2', 'p1', 'p2', 'p3', 'p4']));
      expect(snapshot.book.loans, hasLength(120));
      expect(snapshot.book.rowCount, 360);
      expect(snapshot.warnings, isEmpty);
      final local = LoanBook([
        for (final loan in snapshot.book.loans)
          Loan(loan.name, [
            for (final row in loan.rows) Installment(row.due, row.amount),
          ]),
      ]);
      expect(
        snapshot.merge(local).loans.map((loan) => loan.serverId),
        snapshot.book.loans.map((loan) => loan.serverId),
      );
    },
  );

  test('reads all pages by IDs, keeps versions, aliases, owners and duplicate server IDs distinct', () async {
    final api = _Pages()
      ..add(
        'a',
        name: 'Clinic',
        file: '_Туршилт_Эмч № 17.docx',
        number: '17',
        paid: 15,
        company: 'company',
      )
      ..add('b', name: 'Clinic', number: '18', paid: 0);
    api.rows.insert(0, {
      ...api.rows.first,
      'id': 'other',
      'dueDate': '2025-05-01',
      'paidAmount': null,
      'paidDate': null,
    });
    api.contracts.first['scheduleCount'] = 2;
    final snapshot = await LoanSnapshot.fetch(api);
    expect(api.calls.where((call) => call.startsWith('c')), ['c1', 'c2']);
    expect(api.calls.where((call) => call.startsWith('p')), ['p1', 'p2', 'p3']);
    final book = LoanBook.restore(jsonEncode(snapshot.merge(LoanBook([]))));
    expect(book.lastSyncedAt!.isUtc, isTrue);
    expect(book.loans.map((l) => l.name), ['Clinic', 'Clinic (2)']);
    expect(book.loans.map((l) => l.serverId), ['a', 'b']);
    expect(book.loans.last.serverSource, 'Clinic');
    final a = book.loans.first;
    expect(a.serverFile, '_Туршилт_Эмч № 17.docx');
    expect(a.serverNumber, '17');
    expect(a.companyId, 'company');
    expect(a.rows.map((r) => r.serverId), ['ra', 'other']);
    expect(a.rows.first.version, 2);
    expect(a.rows.map((r) => r.received), [1500, null]);
    expect(a.rows.first.paidDate, _paid);
    expect(book.loans.last.rows.single.received, 0);
  });

  test('repeated names skip real labels with a numeric suffix', () async {
    final api = _Pages()
      ..add('a', name: 'Clinic')
      ..add('b', name: 'Clinic (2)')
      ..add('c', name: 'Clinic')
      ..add('d', name: 'Clinic');
    final snapshot = await LoanSnapshot.fetch(api);
    final fetched = await api.fetchBook();
    for (final book in [snapshot.book, fetched]) {
      expect(book.loans.map((loan) => loan.name), [
        'Clinic',
        'Clinic (2)',
        'Clinic (3)',
        'Clinic (4)',
      ]);
      expect(book.loans.map((loan) => loan.serverId), ['a', 'b', 'c', 'd']);
    }
  });

  test('aborts duplicate or malformed pages, changed totals, orphan or corrupt payments', () async {
    for (final mutate in <void Function(_Pages)>[
      (a) => a.mutate = (data) => data['total'] = 3,
      (a) => a.mutate = (data) => data['page'] = 1,
      (a) => a.mutate = (data) => data['items'] = [],
      (a) => a.mutate = (data) => data['items'] = [null],
      (a) => a.contracts.last['id'] = 'a',
      (a) => a.rows.last['id'] = 'ra',
      (a) => a.rows.last['loanId'] = 'unknown',
      (a) => a.rows.removeLast(),
      (a) => a.rows.first.remove('paidAmount'),
      (a) => a.rows.first['paidDate'] = 'broken',
      (a) => a.rows.first['name'] = 'Wrong',
      (a) => a.rows.first['companyId'] = 'wrong',
      (a) => a.rows.first['amount'] = '1.234',
      (a) => a.contracts.first['scheduleCount'] = 2,
      (a) => a.contracts.first['count'] = 2,
    ]) {
      final api = _Pages()
        ..add('a')
        ..add('b');
      mutate(api);
      await expectLater(LoanSnapshot.fetch(api), throwsFormatException);
    }
  });

  test('only a unique numbered and compatible local record can acquire a server ID', () async {
    final snapshot = await LoanSnapshot.fetch(
      _Pages()..add(
        'a',
        name: 'Legal borrower',
        number: '17',
        file: '_Туршилт__эмч № 17.DOCX',
        paid: 15,
        company: 'co',
      ),
    );
    final loan = _loan('Тур\u200bшилт Эмч№17.docx');
    final book = LoanBook(
      [loan, _loan('Бусад №3')],
      review: [
        ['review'],
      ],
      excluded: [
        ['held'],
      ],
    );
    final result = snapshot.merge(book);
    expect(result.loans, hasLength(2));
    expect(result.loans.first.serverId, 'a');
    expect(result.loans.first.companyId, 'co');
    expect(result.loans.first.paid, 1500);
    expect(result.loans.last.serverId, isNull);
    expect(result.review, book.review);
    expect(result.excluded, book.excluded);
    expect(loan.serverId, isNull);
    expect(loan.paid, 0);
    for (final conflict in [
      _loan(_name, receipt: 0),
      _loan(_name, receipt: 999),
      _loan(_name, note: 'Local'),
      _loan(_name, amount: 12346),
      _loan(_name)..companyId = 'different',
      _loan('Туршилт Эмч №18'),
      _loan('Өөр №17'),
    ]) {
      final merged = snapshot.merge(LoanBook([conflict]));
      expect(merged.loans, hasLength(2));
      expect(merged.loans.first, same(conflict));
      expect(merged.loans.last.serverId, 'a');
    }
    final ambiguous = snapshot.merge(
      LoanBook([_loan(_name), _loan('_$_name.docx')]),
    );
    expect(ambiguous.loans, hasLength(3));
    expect(ambiguous.loans.where((l) => l.serverId != null), hasLength(1));
  });

  test('a new server version updates the linked ID, stale pages and missing IDs cannot lose receipts', () async {
    final cached = (await LoanSnapshot.fetch(_Pages()..add('a', paid: 15)))
        .book;
    final stale = await LoanSnapshot.fetch(_Pages()..add('a', version: 1));
    expect(stale.merge(cached).loans.single.paid, 1500);
    expect(stale.warnings, isNotEmpty);
    final empty = await LoanSnapshot.fetch(_Pages());
    final unchanged = empty.merge(cached);
    expect(unchanged.loans.single.paid, 1500);
    expect(unchanged.lastSyncedAt, cached.lastSyncedAt);
    final fresh = await LoanSnapshot.fetch(
      _Pages()..add('a', name: 'Renamed', version: 3, paid: 20),
    );
    final updated = fresh.merge(cached);
    expect(updated.loans.single.name, 'Renamed');
    expect(updated.loans.single.paid, 2000);
    expect(cached.loans.single.paid, 1500);
    expect(
      () => fresh.merge(cached.copyWith(lastSyncedAt: DateTime.utc(2099))),
      throwsFormatException,
    );
  });

  test(
    'a pending payment retains the exact previous server row and queue',
    () async {
      final cached = (await LoanSnapshot.fetch(_Pages()..add('a'))).book;
      final original = cached.loans.single.rows.single;
      final payment = original.copy()..recordPayment(1200, _paid, _due);
      final queue = PendingLoanPayment(
        loanId: 'a',
        name: _name,
        companyId: null,
        contractNumber: '17',
        original: original,
        payment: payment,
        attempted: true,
      );
      final before = cached.copyWith(pending: [queue]);
      final fresh = await LoanSnapshot.fetch(
        _Pages()
          ..add('a', paid: 15, version: 3)
          ..add('b', name: 'B'),
      );
      final merged = fresh.merge(before);
      expect(merged.loans, hasLength(2));
      expect(merged.loans.first, same(before.loans.single));
      expect(merged.pending.single, same(queue));
      expect(merged.pending.single.original.version, 2);
      expect(merged.pending.single.payment.received, 1200);
    },
  );

  test('a contract is its buyer and number, so another number or buyer is separate', () async {
    final snapshot = await LoanSnapshot.fetch(
      _Pages()
        ..add('a', name: _name)
        ..add('b', name: 'Туршилт_Эмч № 18')
        ..add('c', name: 'Бусад №99'),
    );
    final record = _review(number: '19', name: 'Туршилт Эмч ХХК');
    expect(snapshot.matchesReview(record), isEmpty);
    expect(snapshot.matchesReview(_review(number: '99')), isEmpty);
    expect(snapshot.duplicateReasonForReview(record), isNull);
    expect(snapshot.warnings, isEmpty);
    expect(
      snapshot
          .matchesReview(_review(number: '18', name: 'Туршилт Эмч ХХК'))
          .map((l) => l.serverId),
      ['b'],
    );
    final linked = LoanSnapshot.cached(
      LoanBook([_loan(_name)..companyId = 'one']),
    );
    expect(linked.duplicateReason(_loan(_name)..companyId = 'two'), isNull);
    expect(
      linked.duplicateReason(_loan('Шинэ нэр №17')..companyId = 'one'),
      isNotNull,
    );
    expect(snapshot.duplicateReason(_loan('Unrelated №20')), isNull);
    expect(
      LoanSnapshot.cachedDuplicateReason(snapshot.book, _loan('_$_name.docx')),
      isNotNull,
    );
    final merged = snapshot.merge(LoanBook([_loan(_name)]));
    expect(merged.loans.map((l) => l.serverId), ['a', 'b', 'c']);
  });

  test('held foreign records use original file aliases even when dates cannot be parsed', () async {
    final snapshot = await LoanSnapshot.fetch(
      _Pages()..add('a', name: 'Clinic', file: '_Жишээ  зээлийн гэрээ.docx'),
    );
    final record = _review(
      number: '',
      name: 'Other',
      filename: 'ЖИШЭЭ_зээлийн гэрээ.docx',
      currency: 'EUR',
      incomplete: true,
    );
    expect(
      LoanSnapshot.cachedDuplicateReasonForReview(snapshot.book, record),
      isNotNull,
    );
    expect(snapshot.matchesReview(record).single.serverId, 'a');
  });

  test('keepHeldWorkbook imports only reference rows and preserves literal dates and active metadata', () {
    final local = LoanBook([_loan(_name, receipt: 0)], lastSyncedAt: _due);
    final held = LoanWorkbookDraft.buildWithHeld((
      template: File('assets/loan_template.xlsx').readAsBytesSync(),
      loans: <Loan>[],
      held: [
        _review(
          number: '18',
          filename: 'Foreign.docx',
          currency: 'EUR',
          incomplete: true,
        ),
      ],
    )).book;
    final result = keepHeldWorkbook(local, held);
    expect(result.rowCount, 1);
    expect(result.loans.single, same(local.loans.single));
    expect(result.lastSyncedAt, _due);
    expect(result.heldCount, 1);
    expect(result.excluded.single[2], '03/??');
    expect(result.excluded.single[6], 3.21);
    expect(result.excluded.single[7], '03/01');
    expect(local.excluded, isEmpty);
    expect(
      LoanSnapshot.cachedDuplicateReasonForReview(
        result,
        _review(number: '18', name: 'Other', filename: 'renamed.docx'),
      ),
      isNotNull,
    );
    expect(() => keepHeldWorkbook(result, held), throwsFormatException);
    expect(
      () => keepHeldWorkbook(LoanBook([_loan('Other №18')]), held),
      throwsFormatException,
    );
    expect(
      () => keepHeldWorkbook(LoanBook([_loan('_foreign.DOCX')]), held),
      throwsFormatException,
    );
    for (final bad in [
      held.copyWith(loans: [_loan('active')]),
      held.copyWith(excluded: []),
      held.copyWith(review: []),
      held.copyWith(review: [...held.review, ...held.review]),
      for (final change in <int, Object>{
        1: 2,
        3: 'MNT',
        4: 123.44,
        6: 124,
      }.entries)
        held.copyWith(
          excluded: [
            [...held.excluded.single]..[change.key] = change.value,
          ],
        ),
    ]) {
      expect(() => keepHeldWorkbook(local, bad), throwsFormatException);
    }
  });
}
