import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_transfer.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const _name = 'Жишээ Дент №17';
const _row = {
  'dueDate': '2025-02-03',
  'amount': '23.45',
  'paidAmount': '3.21',
  'paidDate': '2025-02-02',
  'note': 'Хэсэгчлэн',
};

Loan _loan(String source) => Loan(source, [
  Installment(
    DateTime.utc(2025, 2, 3),
    2345,
    received: 321,
    paidDate: DateTime.utc(2025, 2, 2),
    note: 'Хэсэгчлэн',
  ),
]);

LoanWorkbookDraft _draft(List<Loan> loans) => LoanWorkbookDraft.build((
  template: File('assets/loan_template.xlsx').readAsBytesSync(),
  loans: loans,
));

LoanRow _new(LoanRow identity) => {
  ...identity,
  'exists': false,
  'schedules': [_row],
};

class _Preview extends OyudentApi {
  _Preview(this.loans, {this.messages = const {}}) : super('fixture');

  final Object? loans;
  final LoanRow messages;
  int commits = 0;

  @override
  Future<LoanRow> uploadWorkbook(
    String path,
    List<int> bytes, {
    required String filename,
  }) async => {
    'status': 'success',
    'data': {
      'token': 'checked',
      'loans': loans,
      'errors': [],
      'warnings': [],
      ...messages,
    },
  };

  @override
  Future<LoanRow> post(String path, LoanRow payload) async {
    commits++;
    return {
      'status': 'success',
      'data': {'created': 1},
    };
  }
}

void main() {
  late LoanWorkbookDraft draft;
  setUpAll(() {
    draft = _draft([_loan('$_name.docx')]);
  });

  Future<String> blocked(Object? loans, {LoanWorkbookDraft? workbook}) async {
    final api = _Preview(loans);
    final preview = await (workbook ?? draft).preview(api);
    expect(preview.ready, isFalse, reason: '$loans');
    await expectLater(preview.commit(), throwsFormatException);
    expect(api.commits, 0);
    return preview.errors.single;
  }

  test('source, file extension, separators and split contract fields identify the same loan', () async {
    for (final identity in <LoanRow>[
      {'name': '_ЖИ\u200BШЭЭ__дент_№_17.docX '},
      {'sourceFile': 'Жишээ\u00a0\u00a0Дент№ 17.DOCX'},
      {'name': 'Жишээ Дент', 'sourceFile': '_Жишээ Дент № 17.docx'},
      {'name': 'жишээ дент', 'contractNumber': '№ 17'},
      {'name': 'Жишээ Дент', 'contract_number': 17},
      {'source_file': 'Жишээ Дент.docx', 'contractNumber': '17'},
    ]) {
      final preview = await draft.preview(
        _Preview({
          'items': [_new(identity)],
        }),
      );
      expect(preview.ready, isTrue, reason: '$identity: ${preview.errors}');
      expect(preview.fresh, [_name]);
      expect(preview.warnings, isEmpty);
    }
  });

  test('the same schedule cannot mask a different name, missing number or conflicting fields', () async {
    for (final identity in <LoanRow>[
      {'name': 'Өөр Дент №17'},
      {'name': 'Жишээ Дент'},
      {'name': 'Жишээ Дент №017'},
      {'name': 'Жишээ-Дент №17'},
      {'name': 'Өөр Дент', 'sourceFile': '$_name.docx'},
      {'name': _name, 'sourceFile': 'Жишээ Дент №18.docx'},
      {'name': _name, 'contractNumber': '18'},
      {'name': _name, 'contractNumber': '17', 'contract_number': '18'},
      {'name': _name, 'sourceFile': 42},
    ]) {
      expect(await blocked([_new(identity)]), contains('зөрж байна'));
    }
  });

  test(
    'skips clean existing contracts, even when preview order differs',
    () async {
      final two = _draft([_loan(_name), _loan('Жишээ Дент №18')]);
      final api = _Preview([
        {'sourceFile': 'Жишээ Дент №18.docx', 'exists': true},
        _new({'name': 'Жишээ Дент', 'contractNumber': '17'}),
      ]);
      final result = await two.preview(api);
      expect(result.existing, ['Жишээ Дент №18']);
      expect(result.fresh, [_name]);
      expect(result.errors, isEmpty);
      expect(await result.commit(), 1);
      expect(api.commits, 1);
      expect(
        await blocked([
          _new({'name': _name}),
        ], workbook: two),
        contains('Жишээ Дент №18'),
      );
    },
  );

  test(
    'duplicate identities in either preview or workbook block the token',
    () async {
      final fresh = _new({'name': _name});
      expect(
        await blocked([
          fresh,
          {'sourceFile': '_Жишээ_Дент№ 17.docx', 'exists': true},
          fresh,
        ]),
        contains('давхар'),
      );
      final ambiguous = _draft([_loan(_name), _loan('Жишээ_Дент № 17')]);
      expect(
        await blocked([fresh], workbook: ambiguous),
        contains('давхардсан'),
      );
    },
  );

  test(
    'missing or malformed records produce one specific diagnostic',
    () async {
      expect(await blocked([]), contains(_name));
      for (final loans in [
        null,
        42,
        {'items': 'bad'},
        [null],
        ['bad'],
        [
          _new({'name': _name}),
          1,
        ],
      ]) {
        expect(await blocked(loans), contains('жагсаалт'));
      }
      expect(
        await blocked([
          _new({'name': '\u200B '}),
        ]),
        contains('эх файлын нэр'),
      );
      expect(
        await blocked([
          {'name': _name, 'exists': 0},
        ]),
        contains('бүртгэлтэй'),
      );
    },
  );

  test(
    'receipt amounts, dates and notes must still match after normalization',
    () async {
      for (final change in <LoanRow>[
        {'amount': 23.46},
        {'paidAmount': null},
        {'paidAmount': 0},
        {'paidDate': '2025-02-01'},
        {'note': ''},
      ]) {
        expect(
          await blocked([
            {
              ..._new({'sourceFile': 'Жишээ_Дент № 17.docx'}),
              'schedules': [
                {..._row, ...change},
              ],
            },
          ]),
          contains('хуваарь'),
        );
      }
      expect(
        await blocked([
          {'name': _name, 'exists': false},
        ]),
        contains('хуваарь'),
      );
    },
  );

  test(
    'manual schedules and duplicate diagnostics retain their original meaning',
    () async {
      final manual = _draft([
        Loan('Гараар', [Installment(DateTime.utc(2025, 2, 3), 2345)]),
      ]);
      final result = await manual.preview(
        _Preview([
          {'name': 'Гараар', 'exists': false},
        ]),
      );
      expect(result.ready, isTrue);
      expect(result.warnings.single, contains('зөвхөн нэрийг'));
      final issues = await draft.preview(
        _Preview(
          [
            _new({'name': _name}),
          ],
          messages: {
            'errors': ['алдаа', ' алдаа '],
            'warnings': ['анхаар', ' анхаар ', 'алдаа'],
          },
        ),
      );
      expect(issues.errors, ['алдаа']);
      expect(issues.warnings, ['анхаар']);
      expect(issues.ready, isFalse);
    },
  );
}
