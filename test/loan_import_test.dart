import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_company_match.dart';
import 'package:oyudent_pos/services/loan_import.dart';
import 'package:oyudent_pos/services/loans.dart';

List<LoanImportItem> _read(Object data, {String name = 'report.JSON'}) =>
    parseLoanFile((
      file: (
        name: name,
        bytes: Uint8List.fromList(utf8.encode(jsonEncode(data))),
      ),
      seller: 'Shop',
    ));

Map<String, dynamic> _agreement(String hash, String number, String borrower) =>
    {
      'id': hash * 64,
      'filename': 'report-$number.docx',
      'currency': 'MNT',
      'contractNumber': number,
      'borrower': borrower,
      'agreementDate': '2023-01-01',
      'total': 32000,
      'downPayment': 2000,
      'rows': [
        {'due': '2023-02-01', 'amount': 10000, 'received': 0},
        {'due': '2023-03-01', 'amount': 10000},
        {
          'due': '2023-04-01',
          'amount': 10000,
          'received': 4000,
          'paidDate': '2023-04-09',
        },
      ],
    };

List<LoanImportItem> _review(List<Map<String, dynamic>> rows) =>
    _read({'schema': 'oyudent-loan-review-v1', 'records': rows});

LoanDraft _local(String number, {String? companyId}) => LoanDraft(
  id: 'local-$number',
  contractNumber: number,
  borrower: 'Alpha',
  companyId: companyId,
  agreementDate: DateTime.utc(2023, 1, 1),
  firstDue: DateTime.utc(2023, 2, 1),
  months: 2,
  total: 20000,
);

void main() {
  final directory = LoanCompanyDirectory([
    {'id': 'a', 'name': 'Alpha ХХК', 'register_number': '1234567'},
    {
      'id': 'b',
      'name': 'Beta',
      'register_number': '0123456',
      'phone': '88880002',
    },
    {
      'id': 'c',
      'name': 'Beta LLC',
      'register_number': '7654321',
      'phone': '88880003',
    },
  ]);

  test('batch preview links only verified identities and leaves ambiguous rows for review', () {
    final existing = LoanBook([]);
    final rows = _review([
      _agreement('a', '01', 'Alpha'),
      {..._agreement('b', '02', 'Beta'), 'companyRegister': '0123456'},
      {..._agreement('c', '03', 'Beta'), 'phone': '+976 8888-0003'},
      _agreement('d', '04', 'Beta'),
      {..._agreement('e', '05', 'Alpha'), 'companyRegister': '7654321'},
      {
        ..._agreement('f', '06', 'Alpha'),
        'warnings': ['Verify schedule'],
      },
    ]);
    final preview = previewLoanReport(existing, rows, directory);
    expect(preview.map((p) => p.companyId), ['a', 'b', 'c', null, null, 'a']);
    expect(preview.where((p) => p.selected), hasLength(3));
    expect(preview[3].match.candidates, unorderedEquals(['b', 'c']));
    expect(preview.last.selected, isFalse);
    expect(existing.loans, isEmpty);
    preview[3]
      ..companyId = 'c'
      ..selected = true;
    final saved = appendLoanReport(existing, preview);
    expect(existing.loans, isEmpty);
    expect(saved.forCompany('c'), hasLength(2));
    expect(saved.loans.last.agreement!.companyId, 'c');
    expect(saved.loans.map((l) => l.agreement!.contractNumber), [
      '01',
      '02',
      '03',
      '04',
    ]);
  });

  test('a blank installment, confirmed zero and a dated partial payment survive saving', () {
    final book = LoanBook([]);
    final items = _review([_agreement('a', '07', 'Alpha')]);
    final saved = appendLoanReport(
      book,
      previewLoanReport(book, items, directory),
    );
    final loan = LoanBook.restore(jsonEncode(saved)).forCompany('a').single;
    final today = DateTime.utc(2024, 1, 1);
    expect(loan.rows.map((r) => r.received), [0, null, 4000]);
    expect(loan.rows.map((r) => r.paidDate), [
      null,
      null,
      DateTime.utc(2023, 4, 9),
    ]);
    expect(loan.paid, 4000);
    expect(loan.recordedBalance, 26000);
    expect(loan.unverified(today), 1);
    expect(loan.overdue(today), 16000);
    expect(loan.overdueSince(today), DateTime.utc(2023, 2, 1));
  });

  test('POS JSON keeps active receipts, existing loans and local drafts without copying foreign IDs or drafts', () {
    final old = Loan('Prior loan', [
      Installment(DateTime.utc(2022, 12, 1), 300, received: 100),
    ])..companyId = 'b';
    final local = LoanBook(
      [old],
      drafts: [_local('L-9')],
      review: [
        ['Prior loan', 'L-8'],
      ],
      excluded: [
        ['Hold'],
      ],
    );
    final before = jsonEncode(local);
    final signed = _local('L-5', companyId: 'c');
    final live = signed.rows;
    live.first.recordPayment(
      3500,
      DateTime.utc(2023, 2, 8),
      DateTime.utc(2023, 2, 9),
    );
    final incoming = LoanBook(
      [
        Loan(signed.source, live, agreement: signed)..companyId = 'c',
        Loan('Unidentified', [Installment(DateTime.utc(2023, 3, 1), 9000)])
          ..companyId = 'b',
      ],
      drafts: [_local('L-7')],
      review: [
        ['Foreign', 'F1'],
      ],
      excluded: [
        ['Foreign'],
      ],
    );
    final preview = previewLoanReport(
      local,
      _read(incoming.toJson()),
      directory,
    );
    expect(preview, hasLength(2));
    expect(preview.first.companyId, 'a');
    expect(preview.last.companyId, isNull);
    expect(preview.last.selected, isFalse);
    preview.last.selected = true;
    final saved = LoanBook.restore(
      jsonEncode(appendLoanReport(local, preview)),
    );
    expect(jsonEncode(local), before);
    expect(saved.loans, hasLength(3));
    expect(saved.forCompany('b').single.paid, 100);
    expect(saved.forCompany('c'), isEmpty);
    expect(saved.loans.last.companyId, isNull);
    expect(saved.drafts.single.toJson(), local.drafts.single.toJson());
    expect(saved.review, local.review);
    expect(saved.excluded, local.excluded);
    final added = saved.forCompany('a').single;
    expect(added.agreement!.companyId, 'a');
    expect(added.agreement!.rows.first.received, isNull);
    expect(added.rows.first.received, 3500);
    expect(added.rows.first.paidDate, DateTime.utc(2023, 2, 8));
  });

  test('repeated, renamed and cross-format reports cannot duplicate a loan or replace a new payment', () {
    final empty = LoanBook([]);
    final first = _agreement('a', 'L-10', 'Alpha');
    final choices = previewLoanReport(empty, _review([first]), directory);
    final saved = appendLoanReport(empty, choices);
    saved.loans.single.rows[1].recordPayment(
      10000,
      DateTime.utc(2023, 3, 4),
      DateTime.utc(2023, 3, 5),
    );
    final snapshot = jsonEncode(saved);
    final duplicates = previewLoanReport(saved, [
      ..._review([
        {...first, 'filename': 'renamed.docx'},
      ]),
      ..._review([_agreement('a', 'OTHER', 'New Name')]),
      ..._review([_agreement('b', '  l-10  ', '“Alpha” ХХК')]),
      ..._read(saved.toJson()),
    ], directory);
    expect(
      duplicates.every((c) => c.duplicate && !c.selected && !c.eligible),
      isTrue,
    );
    expect(() => appendLoanReport(saved, choices), throwsFormatException);
    expect(jsonEncode(saved), snapshot);
  });

  test('local signed, drafted, reviewed and duplicate batch contracts are protected by buyer and number', () {
    final existing =
        LoanBook(
              [],
              review: [
                ['Alpha', 'L-1'],
              ],
            )
            .saveDraft(_local('L-2'))
            .confirmDraft('local-L-2')
            .saveDraft(_local('L-3'));
    final preview = previewLoanReport(
      existing,
      _review([
        _agreement('a', 'L-1', 'Alpha ХХК'),
        _agreement('b', 'L-2', 'Alpha'),
        _agreement('c', 'L-3', 'alpha'),
        _agreement('d', 'L-4', 'Alpha'),
        _agreement('f', 'L-2', 'Another'),
        _agreement('e', 'l-4', '“Alpha” ХХК'),
      ]),
      directory,
    );
    expect(preview.map((c) => c.duplicate), [
      true,
      true,
      true,
      false,
      false,
      true,
    ]);
    preview.last.selected = true;
    expect(() => appendLoanReport(existing, preview), throwsFormatException);
    expect(existing.loans, hasLength(1));
    expect(existing.drafts.single.contractNumber, 'L-3');
  });

  test('review rows with a mismatched amount, invalid dates or unsupported receipts cannot be forced into totals', () {
    final base = _agreement('a', 'A', 'Alpha');
    final rows = base['rows'] as List;
    for (final bad in [
      {...base, 'total': 32001},
      {
        ...base,
        'rows': [rows[1], rows[0], rows[2]],
      },
      for (final receipt in [
        {'received': -1},
        {'received': 10001},
        {'received': 0, 'paidDate': '2023-04-02'},
        {'received': 500, 'paidDate': '2023-02-30'},
        {
          'received': 500,
          'paidDate': loanDate(loanToday().add(const Duration(days: 1))),
        },
      ])
        {
          ...base,
          'rows': [
            rows[0],
            rows[1],
            {'due': '2023-04-01', 'amount': 10000, ...receipt},
          ],
        },
    ]) {
      final book = LoanBook([]);
      final choice = previewLoanReport(book, _review([bad]), directory).single;
      expect(choice.item.problem, isNotNull);
      expect(choice.eligible, isFalse);
      choice.selected = true;
      expect(() => appendLoanReport(book, [choice]), throwsFormatException);
      expect(book.loans, isEmpty);
    }
  });

  test('a malformed POS schedule or disagreement with the signed schedule rejects the file', () {
    final signed = _local('L-8');
    final changed = signed.rows;
    changed.first = Installment(changed.first.due, 13000);
    expect(
      () => _read(
        LoanBook([Loan(signed.source, changed, agreement: signed)]).toJson(),
      ),
      throwsFormatException,
    );
    for (final row in [
      ['2023-02-29', 100, null, ''],
      ['2023-02-01', 0, null, ''],
      ['2023-02-01', 100, 101, ''],
      ['2023-02-01', 100, 0, '', '2023-02-02'],
    ]) {
      expect(
        () => _read({
          'version': 1,
          'loans': [
            {
              'source': 'Alpha',
              'rows': [row],
            },
          ],
        }),
        throwsFormatException,
      );
    }
  });

  test('daily summaries, unrelated JSON, spreadsheets and empty or oversized files are rejected', () {
    for (final payload in [
      {'schema': 'oyudent-daily-1', 'branches': []},
      {'version': 1, 'loans': 'wrong'},
      {'records': []},
      {'version': 2, 'loans': []},
    ]) {
      expect(() => _read(payload), throwsFormatException);
    }
    expect(
      () => _read({'version': 1, 'loans': []}, name: 'report.xlsx'),
      throwsFormatException,
    );
    for (final size in [0, loanFileLimit + 1]) {
      expect(
        () => parseLoanFile((
          file: (name: 'demo.json', bytes: Uint8List(size)),
          seller: '',
        )),
        throwsFormatException,
      );
    }
  });
}
