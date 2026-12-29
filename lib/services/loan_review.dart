import 'dart:convert';

import 'loans.dart';

/// A review is independent of LoanBook. It can never affect balances until a
/// cashier saves one agreement as a draft and explicitly confirms it later.
class LoanReview {
  LoanReview(this.model, this.records);
  final String model;
  final List<ReviewedAgreement> records;

  factory LoanReview.parse(String data) {
    final value = jsonDecode(data);
    if (value is! Map ||
        value['schema'] != 'oyudent-loan-review-v1' ||
        value['records'] is! List ||
        (value['records'] as List).length > 2000) {
      throw const FormatException('Гэрээний шалгалтын файл буруу байна.');
    }
    final ids = <String>{};
    final results = <ReviewedAgreement>[];
    for (final record in value['records'] as List) {
      if (record is! Map ||
          record['id'] is! String ||
          !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(record['id'])) {
        throw const FormatException('Эх баримтын код танигдсангүй.');
      }
      if (ids.add(record['id'])) results.add(ReviewedAgreement(record));
    }
    return LoanReview(value['model']?.toString() ?? '', results);
  }
}

class ReviewedAgreement {
  ReviewedAgreement(this.data);
  final Map data;
  String field(String key) => data[key]?.toString().trim() ?? '';
  String get id => 'docx-${field('id')}';
  String get borrower => field('borrower');
  String get number => field('contractNumber');
  String? get _trackerSource {
    // Use a numbered base filename only when it agrees with the contract.
    // Never forward a directory or a generic upload label.
    final basename = field('filename')
        .split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'^[_\s]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
    final match = RegExp(
      r'^(.{1,100}?)№\s*([^№\s]+)\s*\.docx$',
      caseSensitive: false,
    ).firstMatch(basename);
    if (match == null || match[2] != number || match[1]!.trim().isEmpty)
      return null;
    return basename;
  }

  List<String> messages(String key) => data[key] is List
      ? (data[key] as List)
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .toList()
      : [];
  List<Map> get rows => (data['rows'] is List ? data['rows'] as List : const [])
      .whereType<Map>()
      .toList();
  bool alreadyImported(LoanBook book) =>
      book.drafts.any((d) => d.id == id) ||
      book.loans.any((l) => l.agreement?.id == id);

  LoanDraft draft(String seller, {bool forEditing = false}) {
    if (!['MNT', '₮', 'ТӨГРӨГ'].contains(field('currency').toUpperCase())) {
      throw const FormatException('Валютыг эх гэрээтэй тулгана уу.');
    }
    final date = parseLoanDate(field('agreementDate'));
    final total = data['total'], down = data['downPayment'];
    if (date == null || total is! int || (down != null && down is! int)) {
      throw const FormatException(
        'Огноо, нийт үнэ эсвэл урьдчилгааг баталгаажуулна уу.',
      );
    }
    final payments = <Installment>[];
    if (data['rows'] is! List ||
        rows.isEmpty ||
        rows.length != (data['rows'] as List).length) {
      throw const FormatException('Төлөлтийн хуваарийг нөхөж оруулна уу.');
    }
    for (final row in rows) {
      final due = parseLoanDate('${row['due']}');
      final amount = row['amount'];
      if (due == null || amount is! int)
        throw const FormatException('Төлөлтийн огноо, дүн дутуу байна.');
      final received = row['received'];
      final paid = row['paidDate'];
      final date = paid == null ? null : parseLoanDate(paid.toString());
      if ((received != null &&
              (received is! int || received < 0 || received > amount)) ||
          (paid != null &&
              (date == null ||
                  date.isAfter(loanToday()) ||
                  received == null ||
                  received == 0))) {
        throw const FormatException(
          'Төлсөн дүн болон огноог эх баримттай тулгана уу.',
        );
      }
      payments.add(
        Installment(
          due,
          amount,
          received: received,
          paidDate: date,
          note: row['note'] is String ? (row['note'] as String).trim() : '',
        ),
      );
    }
    // No explicit advance is needed when every minor unit is scheduled.
    // Never assume that a gap in the schedule is money already collected.
    if (!forEditing &&
        down == null &&
        payments.fold<int>(0, (s, p) => s + p.amount) != total) {
      throw const FormatException(
        'Хуваарь болон урьдчилгааг эх гэрээтэй тулгана уу.',
      );
    }
    final result = LoanDraft(
      id: id,
      contractNumber: number,
      borrower: borrower,
      trackerSource: _trackerSource,
      phone: field('phone'),
      borrowerRegister: field('companyRegister'),
      seller: field('seller').isEmpty ? seller : field('seller'),
      description: field('description'),
      agreementDate: date,
      total: total,
      downPayment: down ?? 0,
      months: payments.length,
      firstDue: payments.first.due,
      customRows: payments,
    );
    if (!forEditing) result.validate();
    return result;
  }

  LoanDraft? editable(String seller) {
    try {
      return draft(seller, forEditing: true);
    } on FormatException {
      return null;
    }
  }

  String? get issue {
    try {
      draft('');
      return null;
    } on FormatException catch (e) {
      return e.message;
    }
  }
}
