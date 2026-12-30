import 'dart:convert';
import 'dart:typed_data';

import 'loan_company_match.dart';
import 'loan_docx.dart';
import 'loan_excel.dart';
import 'loan_review.dart';
import 'loans.dart';

typedef LoanInputFile = ({String name, Uint8List bytes});

/// Neither the preview nor an unsuccessful import changes the active ledger.
/// IDs from another register are never trusted as company associations.
class LoanImportItem {
  LoanImportItem(
    this.label, {
    this.loan,
    this.borrower = '',
    this.registration = '',
    this.phone = '',
    this.problem,
    this.draft,
    this.review,
    this.wordBytes,
    this.warnings = const [],
  });

  final String label, borrower, registration, phone;
  final Loan? loan;
  final LoanDraft? draft;
  final ReviewedAgreement? review;
  // Present only during an actual DOCX import, never reconstructed from JSON.
  final Uint8List? wordBytes;
  final String? problem;
  final List<String> warnings;

  factory LoanImportItem.reviewed(
    ReviewedAgreement record,
    String seller, {
    Uint8List? wordBytes,
  }) {
    final title = record.field('filename');
    final draft = record.editable(seller);
    final issue = record.issue;
    return LoanImportItem(
      title.isEmpty ? record.number : title,
      borrower: record.borrower,
      registration: record.field('companyRegister'),
      phone: record.field('phone'),
      draft: draft,
      review: record,
      wordBytes: wordBytes,
      problem: issue,
      warnings: record.messages('warnings'),
      loan: issue == null && draft != null
          ? Loan(draft.source, draft.rows, agreement: draft)
          : null,
    );
  }

  factory LoanImportItem.fromLedger(Loan loan) {
    final agreement = loan.agreement;
    // The agreement stores the originally signed schedule. The live rows
    // carry the most recent receipts. Do not reset them to the original.
    if (agreement != null) {
      agreement.validate();
      if (!loan.sameSchedule(Loan(agreement.source, agreement.rows))) {
        throw const FormatException(
          'Гэрээний хуваарь тайлантай тохирохгүй байна.',
        );
      }
    }
    final today = loanToday();
    if (loan.rows.length > 600 ||
        loan.rows
            .followedBy(agreement?.customRows ?? const <Installment>[])
            .any(
              (e) =>
                  e.amount <= 0 ||
                  e.amount >= 100000000000000 ||
                  (e.received ?? 0) < 0 ||
                  (e.received ?? 0) > e.amount ||
                  (e.paidDate != null &&
                      ((e.received ?? 0) <= 0 || e.paidDate!.isAfter(today))),
            )) {
      throw const FormatException('Төлөлтийн дүн эсвэл огноо буруу байна.');
    }
    return LoanImportItem(
      loan.name,
      loan: loan,
      borrower: agreement?.borrower ?? loan.name.split('№').first.trim(),
      phone: agreement?.phone ?? '',
      registration: agreement?.borrowerRegister ?? '',
      warnings: loan.checkDates ? ['Хуваарийн огноог нягтална уу.'] : [],
    );
  }
}

const loanFileLimit = 12 * 1024 * 1024;
const loanBatchLimit = 2000;

List<LoanImportItem> parseLoanFile(
  ({LoanInputFile file, String seller}) input,
) {
  final file = input.file;
  final ext = file.name.split('.').last.toLowerCase();
  if (file.bytes.isEmpty || file.bytes.length > loanFileLimit) {
    throw const FormatException('Хоосон эсвэл 12 МБ-аас том файл байна.');
  }
  if (ext == 'docx') {
    return [
      LoanImportItem.reviewed(
        parseLoanDocx(file.bytes, file.name),
        input.seller,
        wordBytes: file.bytes,
      ),
    ];
  }
  if (ext == 'xlsx') {
    final tracker = readLoanTracker(file.bytes);
    return [
      for (final loan in tracker.loans) LoanImportItem.fromLedger(loan),
      // Keep foreign and unresolved schedules visible for review without
      // ever counting their amounts as local MNT receipts.
      for (final source in tracker.excluded.map((r) => r.first).toSet())
        LoanImportItem(
          '$source',
          problem: 'Тусдаа хуудасны гэрээ. Төгрөгийн тайланд оруулахгүй.',
        ),
    ];
  }
  if (ext != 'json')
    throw const FormatException(
      'Word (.docx), зээлийн Excel (.xlsx) эсвэл JSON тайлан сонгоно уу.',
    );
  final raw = utf8.decode(file.bytes);
  final data = jsonDecode(raw);
  if (data is Map && data['schema'] == 'oyudent-loan-review-v1') {
    return [
      for (final record in LoanReview.parse(raw).records)
        LoanImportItem.reviewed(record, input.seller),
    ];
  }
  if (data is Map && data['schema'] == 'oyudent-daily-1') {
    throw const FormatException(
      'Өдрийн тайланд гэрээ тус бүрийн хуваарь байхгүй. Зээлийн тайлан сонгоно уу.',
    );
  }
  if (data is! Map ||
      data['version'] != 1 ||
      data['loans'] is! List ||
      (data['loans'] as List).length > loanBatchLimit) {
    throw const FormatException('Зээлийн тайлан танигдсангүй.');
  }
  try {
    // Only confirmed loans from the selected report enter the preview.
    // Ignore draft agreements, prior links and review metadata.
    final incoming = LoanBook.restore(
      jsonEncode({
        'version': 1,
        'loans': data['loans'],
        'review': [],
        'excluded': [],
      }),
    );
    return incoming.loans.map(LoanImportItem.fromLedger).toList();
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('Зээлийн тайлангийн бүтэц буруу байна.');
  }
}

String _key(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[\u200B-\u200D\u2060\uFEFF]'), '')
    .replaceAll(RegExp(r'[\s_]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'\.docx$'), '')
    .replaceAll(RegExp(r' *№ *'), ' №')
    .trim();

/// Reject aliases of the same document even after a rename or format change.
class _LoanIds {
  final source = <String>{}, contracts = <String?>{}, ids = <String>{};
  _LoanIds(LoanBook book) {
    for (final loan in book.loans) {
      add(loan);
    }
    for (final d in book.drafts) {
      ids.add(d.id);
      contracts.add(loanContractKey(d.borrower, d.contractNumber));
      source.add(_key(d.source));
    }
    for (final row in book.review) {
      if (row.length > 1 && row[1] != null)
        contracts.add(loanContractKey('${row[0] ?? ''}', row[1].toString()));
    }
    contracts.remove(null);
  }
  bool contains(Loan loan) {
    final d = loan.agreement;
    final name = _key(loan.source);
    return source.contains(name) ||
        contracts.contains(loanContractKey(loan.source) ?? '') ||
        (d != null &&
            (contracts.contains(
                  loanContractKey(d.borrower, d.contractNumber) ?? '',
                ) ||
                ids.contains(d.id)));
  }

  void add(Loan loan) {
    for (final raw in [
      loan.source,
      loan.serverSource,
      loan.serverFile,
    ].whereType<String>()) {
      final name = _key(raw);
      source.add(name);
      contracts.add(loanContractKey(raw, loan.serverNumber));
    }
    final d = loan.agreement;
    if (d != null) {
      ids.add(d.id);
      contracts.add(loanContractKey(d.borrower, d.contractNumber));
    }
    contracts.remove(null);
  }
}

class LoanImportChoice {
  LoanImportChoice(this.item, this.match, this.duplicate)
    : companyId = match.companyId,
      selected =
          !duplicate &&
          item.loan != null &&
          match.companyId != null &&
          item.warnings.isEmpty;
  final LoanImportItem item;
  final LoanCompanyMatch match;
  final bool duplicate;
  String? companyId;
  bool selected;
  bool get eligible => item.loan != null && !duplicate && item.problem == null;
}

List<LoanImportChoice> previewLoanReport(
  LoanBook book,
  List<LoanImportItem> items,
  LoanCompanyDirectory directory,
) {
  final seen = _LoanIds(book);
  return items.map((entry) {
    final loan = entry.loan;
    final duplicate = loan != null && seen.contains(loan);
    if (loan != null) seen.add(loan);
    final match = directory.match(
      borrower: entry.borrower,
      registration: entry.registration,
      phone: entry.phone,
    );
    return LoanImportChoice(entry, match, duplicate);
  }).toList();
}

LoanBook appendLoanReport(
  LoanBook current,
  Iterable<LoanImportChoice> choices,
) {
  final seen = _LoanIds(current);
  final loans = [...current.loans];
  for (final choice in choices.where((c) => c.selected)) {
    final loan = choice.item.loan;
    if (!choice.eligible || loan == null || seen.contains(loan)) {
      throw const FormatException(
        'Давхардсан эсвэл дутуу гэрээ байна. Тайлангаа дахин шалгана уу.',
      );
    }
    final linked = loan.agreement?.withCompany(choice.companyId);
    linked?.validate();
    final next = Loan(loan.source, loan.rows, agreement: linked)
      ..companyId = choice.companyId;
    seen.add(next);
    loans.add(next);
  }
  if (loans.length == current.loans.length)
    throw const FormatException('Оруулах гэрээг сонгоно уу.');
  return current.copyWith(loans: loans);
}
