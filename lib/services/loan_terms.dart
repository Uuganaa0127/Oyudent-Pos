import 'loan_standard_clauses.dart';
import 'loans.dart';

/// Read the agreed amounts, never the changing balance after receipts.
/// Imported agreements may have exact rows without the editor's plan flag.
class LoanTerms {
  LoanTerms(LoanDraft draft)
    : price =
          'Нийт үнэ ${loanAmountText(draft.total)} төгрөг. '
          'Урьдчилгаа төлбөр ${loanAmountText(draft.downPayment)} төгрөг. '
          'Зээлийн үндсэн дүн ${loanAmountText(draft.principal)} төгрөг.',
      _rows = draft.rows;

  static const heading = 'Зээлийн нөхцөл';
  static const agreement =
      '1.1 Ханган нийлүүлэгч, захиалагч нар дараах материалыг /цаашид материал гэх/ зээлээр нийлүүлэхээр харилцан тохиролцсоны үндсэн дээр дараах гэрээг байгуулж байна.';
  final String price;
  final List<Installment> _rows;

  bool get _monthly => _rows.indexed.every(
    (item) => item.$2.due == LoanDraft.monthAfter(_rows.first.due, item.$1),
  );

  String get repayment {
    final n = _rows.length;
    final first = loanAmountText(_rows.first.amount);
    final last = loanAmountText(_rows.last.amount);
    if (n == 1) return 'Нэг удаа $first төгрөг төлнө.';
    final monthly = _monthly;
    final period = monthly ? 'Төлөх хугацаа $n сар.' : 'Нийт $n удаа төлнө.';
    if (monthly &&
        _rows.take(n - 1).every((r) => r.amount == _rows.first.amount)) {
      if (first == last) return '$period Сар бүр $first төгрөг төлнө.';
      final start = n == 2 ? 'Эхний сард' : 'Эхний ${n - 1} сард тус бүр';
      return '$period $start $first төгрөг, сүүлийн сард $last төгрөг төлнө.';
    }
    return '$period Эхний төлөлтийн дүн $first төгрөг, сүүлийн төлөлтийн дүн $last төгрөг. '
        'Төлөлт бүрийн дүн, огноог хуваарьт харуулав.';
  }

  String get dates {
    String day(DateTime d) => '${d.year} оны ${d.month}-р сарын ${d.day} өдөр';
    if (_rows.length == 1) return 'Төлөх огноо ${day(_rows.first.due)}.';
    return 'Эхний төлөлт ${day(_rows.first.due)}. Сүүлийн төлөлт ${day(_rows.last.due)}.';
  }
}

typedef LoanParagraph = ({String text, bool heading});

final _prefix = RegExp(
  r'^(?:(?:Хоёр|Тав|Зургаа|Долоо|Найм)\.|[25678]\.\d+|3\.[234]\b|4\.[23]\b)',
);

List<String> _reusable(List<String> clauses) =>
    clauses.map((s) => s.trim()).where(_prefix.hasMatch).toList();

/// Old installations may have partial text files. Never offer one as a
/// replacement unless all standard sections, including both 5.1s, are present.
List<String> localLoanClauses(List<String> lines) {
  final local = _reusable(lines);
  var i = 0;
  for (final expected in standardLoanClauses) {
    final prefix = _prefix.firstMatch(expected)!.group(0)!;
    while (i < local.length &&
        _prefix.firstMatch(local[i])!.group(0) != prefix) {
      i++;
    }
    if (i == local.length) return const [];
    final line = local[i++].toLowerCase();
    if (line.substring(prefix.length).trim().isEmpty ||
        (prefix == '3.2' && !line.contains('хүү')) ||
        (prefix == '3.3' && !line.contains('алданги')))
      return const [];
  }
  return local;
}

/// DOCX and PDF share one ordering and one source for clauses 3.1 and 4.1.
/// Never reuse another agreement's figures, dates or signatures.
Iterable<LoanParagraph> loanAgreementParagraphs(
  LoanDraft draft,
  List<String> clauses,
) sync* {
  final terms = LoanTerms(draft);
  final reusable = _reusable(clauses);
  final numbered = reusable.isNotEmpty;
  LoanParagraph title(String text) => (text: text, heading: true);
  LoanParagraph body(String text) => (text: text, heading: false);
  Iterable<LoanParagraph> section(List<String> prefixes) sync* {
    for (final text in reusable.where((s) => prefixes.any(s.startsWith))) {
      yield RegExp(r'^\d').hasMatch(text) ? body(text) : title(text);
    }
  }

  yield* section(['Хоёр.', '2.']);
  if (numbered) yield title('Гурав. Үнэ, төлбөр тооцоо');
  yield title(LoanTerms.heading);
  yield body('${numbered ? "3.1 " : ""}${terms.price}');
  yield body(terms.repayment);
  yield body(
    'Төлбөрийг хавсаргасан хуваарийн дагуу төлөхөөр харилцан тохиролцов.',
  );
  yield* section(['3.']);
  if (numbered) yield title('Дөрөв. Хугацаа');
  yield body('${numbered ? "4.1 " : ""}${terms.dates}');
  if (numbered &&
      draft.rows.last.due ==
          LoanDraft.monthAfter(draft.agreementDate, draft.months)) {
    yield body(
      'Гэрээнд талууд гарын үсэг зурснаас эхлэн ${draft.months} сарын хугацаатай байгуулав.',
    );
  }
  yield* section([
    '4.',
    'Тав.',
    '5.',
    'Зургаа.',
    '6.',
    'Долоо.',
    '7.',
    'Найм.',
    '8.',
  ]);
}
