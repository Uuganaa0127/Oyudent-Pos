import 'dart:convert';

DateTime loanToday() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 8));
  return DateTime.utc(now.year, now.month, now.day);
}

String loanDate(DateTime date) => date.toIso8601String().substring(0, 10);

DateTime? parseLoanDate(String value, {bool excel = false}) {
  if (excel) {
    final days = num.tryParse(value);
    if (days != null &&
        days >= 36526 &&
        days < 73051 &&
        days == days.truncate()) {
      return DateTime.utc(1899, 12, 30).add(Duration(days: days.toInt()));
    }
  }
  final match = RegExp(r'^(20\d\d)[./-](\d{1,2})[./-](\d{1,2})\.?$').firstMatch(
    value
        .trim()
        .replaceAll(RegExp(r'\s+он(?:ы)?\s+'), '.')
        .replaceAll(
          RegExp(r'(?:\s*[-‑–]\s*(?:р|дугаар|дүгээр))?\s*сар(?:ын)?\s*'),
          '.',
        )
        .replaceFirst(RegExp(r'\s+өдөр$'), ''),
  );

  if (match == null) return null;
  final month = int.parse(match[2]!), day = int.parse(match[3]!);
  final result = DateTime.utc(int.parse(match[1]!), month, day);
  return result.month == month && result.day == day ? result : null;
}

// Keep the contract's decimal precision, including partial payments.
int? loanMinorUnits(String text) {
  final value = text.replaceAll(RegExp(r'[\s₮]'), '');
  if (!RegExp(r'^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$').hasMatch(value))
    return null;
  final parts = value.replaceAll(',', '').split('.');
  if (parts.first.length > 12) return null;
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

/// Format the stored hundredths without a floating-point round trip.
String loanAmountText(int minor) {
  final whole = (minor.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  final cents = minor.abs() % 100;
  final fraction = cents == 0 ? '' : '.${cents.toString().padLeft(2, '0')}';
  return '${minor < 0 ? '-' : ''}$whole$fraction';
}

class Installment {
  Installment(
    this.due,
    this.amount, {
    this.received,
    this.paidDate,
    this.note = '',
    this.serverId,
    this.version,
  });
  final DateTime due;
  final int amount;
  final String note;
  final String? serverId;
  final Object? version;
  int? received;
  // Actual date of the latest receipt in the cumulative amount. Legacy
  // payments may be undated. Never substitute the scheduled date for it.
  DateTime? paidDate;
  int get open => amount - (received ?? 0);

  void recordPayment(int? total, DateTime? date, DateTime today) {
    if (total != null && (total < 0 || total > amount)) {
      throw const FormatException('Төлсөн дүнг шалгана уу.');
    }
    final paid = (total ?? 0) > 0;
    if (paid && (date == null || date.year < 2000 || date.isAfter(today))) {
      throw const FormatException('Төлсөн огноог шалгана уу.');
    }
    received = total;
    paidDate = paid ? date : null;
  }

  // Append an optional fifth field to keep earlier four-field books readable.
  List<Object?> toRow() => [
    loanDate(due),
    amount,
    received,
    note,
    if (paidDate != null) loanDate(paidDate!),
  ];

  // Keep IDs and concurrency tokens out of Excel and contract payloads.
  List<Object?> toLedgerRow() => [
    ...toRow(),
    if (serverId != null || version != null) ...[
      if (paidDate == null) null,
      serverId,
      version,
    ],
  ];

  Installment copy() => Installment(
    due,
    amount,
    received: received,
    paidDate: paidDate,
    note: note,
    serverId: serverId,
    version: version,
  );

  factory Installment.fromRow(List row) => Installment(
    parseLoanDate(row[0])!,
    row[1],
    received: row[2],
    note: row[3],
    paidDate: row.length > 4 && row[4] != null ? parseLoanDate(row[4])! : null,
    serverId: row.length > 5 ? row[5] : null,
    version: row.length > 6 ? row[6] : null,
  );

  String status(DateTime today) {
    if (open == 0) return 'Төлсөн';
    if (due.isBefore(today))
      return received == null ? 'Тулгах' : 'Хугацаа хэтэрсэн';
    if (received == 0) return 'Төлөөгүй';
    if (received != null) return 'Хэсэгчлэн төлсөн';
    return due == today ? 'Өнөөдөр' : 'Хүлээгдэж буй';
  }
}

/// Never infer a unit's serial number from a SKU, lot number or barcode.
List<String> loanStockSerials(Map stock) {
  const keys = [
    'serial_number',
    'serialNumber',
    'serial_no',
    'serialNo',
    'serial_num',
    'serialNum',
    'serial',
    'sn',
    'serial_numbers',
    'serialNumbers',
    'serials',
  ];
  final found = <String>{};
  void collect(dynamic v) {
    if (v is List) {
      for (final item in v) {
        collect(item);
      }
    } else if (v is Map) {
      for (final key in [...keys, 'number', 'value']) {
        if (v[key] != null) collect(v[key]);
      }
    } else if (v is String || v is int) {
      for (final part in v.toString().split(RegExp(r'[,;\n]'))) {
        final s = part.trim();
        if (s.isNotEmpty && s != '-' && s != '—') found.add(s);
      }
    }
  }

  void collectFields(Map row) {
    for (final key in keys) {
      if (row[key] != null) collect(row[key]);
    }
  }

  collectFields(stock);
  if (found.isEmpty) {
    final id = (stock['variant_id'] ?? stock['variantId'])?.toString();
    final candidates = [
      if (stock['variant'] is Map) stock['variant'] as Map,
      if (id != null && stock['variants'] is List)
        ...(stock['variants'] as List).whereType<Map>(),
    ];
    for (final variant in candidates) {
      final candidate =
          variant['id'] ?? variant['variant_id'] ?? variant['variantId'];
      if (id != null && candidate?.toString() != id) continue;
      if (['branch_id', 'warehouse_id'].any(
        (key) =>
            stock[key] != null &&
            variant[key] != null &&
            stock[key].toString() != variant[key].toString(),
      ))
        continue;
      collectFields(variant);
    }
  }
  return found.toList();
}

/// Contract items are snapshots. A future stock change must never rewrite an
/// agreement. A manually entered item need not exist in the product catalog.
class LoanProduct {
  const LoanProduct({
    required this.name,
    this.serial = '',
    this.quantity = 1,
    this.variant = '',
    this.reference = '',
    this.productId,
    this.variantId,
  });
  final String name, serial, variant, reference;
  final String? productId, variantId;
  final int quantity;

  String get label => [
    name,
    if (variant.isNotEmpty) variant,
    if (reference.isNotEmpty) reference,
  ].join(' · ');

  String get summary => [
    label,
    '$quantity ш',
    if (serial.isNotEmpty) 'Серийн дугаар  $serial',
  ].join('   ·   ');

  void validate() {
    if (name.trim().isEmpty) {
      throw const FormatException('Барааны нэрийг оруулна уу.');
    }
    if (quantity < 1) {
      throw const FormatException(
        'Тоо хэмжээг эерэг бүхэл тоогоор оруулна уу.',
      );
    }
    if (serial.trim().isNotEmpty && quantity != 1) {
      throw const FormatException(
        'Серийн дугаартай бараа бүрийг тусдаа мөрөөр оруулна уу.',
      );
    }
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'serial': serial,
    'quantity': quantity,
    'variant': variant,
    'reference': reference,
    if (productId != null) 'productId': productId,
    if (variantId != null) 'variantId': variantId,
  };

  factory LoanProduct.fromJson(Map data) => LoanProduct(
    name: data['name'],
    serial: data['serial'] ?? '',
    quantity: data['quantity'] ?? 1,
    variant: data['variant'] ?? '',
    reference: data['reference'] ?? '',
    productId: data['productId'],
    variantId: data['variantId'],
  );
}

/// A local agreement is kept out of payment totals until the cashier accepts it.
/// All currency values use hundredths of a tugrik, including imported amounts.
String _cleanContract(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[\u200B-\u200D\u2060\uFEFF]'), '')
    .replaceAll(RegExp(r'[\s_]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'\.docx$'), '')
    .trim();

/// The buyer's name without quotes, legal form, spacing or contract wording.
String loanBuyerKey(String name) => name
    .replaceAll(RegExp(r'["“”«»]'), '')
    .replaceFirst(RegExp(r'^зээлийн гэрээ\s+'), '')
    .replaceFirst(RegExp(r'\s+зээлийн гэрээ$'), '')
    .replaceFirst(RegExp(r'[\s,]+(ххк|l\.?l\.?c)\.?$'), '')
    .replaceAll(RegExp(r'[\s\-‐‑–—]+'), '');

/// Match existing records by buyer and number. A number alone must never
/// identify a customer for payments, even when it blocks a new registration.
String? loanContractKey(String name, [String? number]) {
  final clean = _cleanContract(name);
  final mark = clean.lastIndexOf('№');
  var digits = _cleanContract(number ?? '').replaceFirst(RegExp(r'^№ *'), '');
  if (digits.isEmpty && mark >= 0) digits = clean.substring(mark + 1).trim();
  if (digits.isEmpty) return null;
  final base = mark > 0 ? clean.substring(0, mark).trim() : clean;
  return '${loanBuyerKey(base)}\n$digits';
}

// The visible number retains its casing and leading zeros. Keep the prefix
// out of the stored field because both the tracker and Word add it back.
String loanEntryNumber(String text) =>
    text.trim().replaceFirst(RegExp(r'^[№#]\s*'), '').trim();

String loanNumberKey(String? number) =>
    loanEntryNumber(_cleanContract(number ?? ''))
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp('[‐‑–—]'), '-');

String loanLabelNumber(String? source) {
  if (source == null || !source.contains('№')) return '';
  return loanNumberKey(source.split('№').last);
}

const loanNumberInUse =
    'Энэ дугаартай гэрээ аль хэдийн бүртгэлтэй байна. Өөр дугаар оруулна уу.';

class LoanDraft {
  const LoanDraft({
    required this.id,
    required this.contractNumber,
    required this.borrower,
    this.trackerSource,
    this.companyId,
    this.phone = '',
    this.seller = '',
    this.lenderDirector = '',
    this.lenderBank = '',
    this.lenderAccount = '',
    this.borrowerRegister = '',
    this.borrowerAddress = '',
    this.wordTitle = '',
    this.description = '',
    this.products = const [],
    required this.agreementDate,
    required this.total,
    this.downPayment = 0,
    required this.months,
    required this.firstDue,
    this.customRows,
    this.regularPlan = false,
  });

  final String id, contractNumber, borrower, phone, seller, description;
  final String lenderDirector, lenderBank, lenderAccount, wordTitle;
  final String borrowerRegister, borrowerAddress;
  final List<LoanProduct> products;
  String get productText => products.map((item) => item.summary).join('\n');
  final String? companyId;
  final DateTime agreementDate, firstDue;
  final int total, downPayment, months;
  final List<Installment>? customRows;
  // Editor preference only. All consumers use the explicit dated installments,
  // including older POS versions which do not know about this preference.
  final bool regularPlan;

  static List<Installment> regularSchedule({
    required int principal,
    required int months,
    required int monthly,
    required DateTime firstDue,
  }) {
    if (months < 2 || months > 60) {
      throw const FormatException(
        'Энэ хуваарьт 2–60 сарын хугацаа сонгоно уу.',
      );
    }
    if (principal <= 0 || principal >= 100000000000000) {
      throw const FormatException(
        'Нийт үнэ урьдчилгаа төлбөрөөс их байх ёстой.',
      );
    }
    if (monthly <= 0) {
      throw const FormatException('Сар бүр төлөх дүнг оруулна уу.');
    }
    if (monthly > (principal - 1) ~/ (months - 1)) {
      throw const FormatException(
        'Сүүлийн сард төлөх үлдэгдэлгүй байна. Сарын дүнг багасгана уу.',
      );
    }
    final last = principal - (months - 1) * monthly;
    return [
      for (var i = 0; i < months; i++)
        Installment(monthAfter(firstDue, i), i == months - 1 ? last : monthly),
    ];
  }

  // Reopen in monthly mode only when recalculating would preserve every row.
  int? get editableMonthly {
    final saved = customRows;
    if (!regularPlan ||
        saved == null ||
        saved.length != months ||
        months < 2 ||
        months > 60) {
      return null;
    }
    final monthly = saved.first.amount;
    for (final (i, row) in saved.indexed) {
      if (row.due != monthAfter(firstDue, i) ||
          row.amount != (i == months - 1 ? principal - monthly * i : monthly) ||
          row.received != null ||
          row.paidDate != null ||
          row.note.isNotEmpty ||
          row.serverId != null ||
          row.version != null) {
        return null;
      }
    }
    return monthly;
  }

  int get principal => total - downPayment;
  // Keep the legal borrower separate from the tracker source filename.
  final String? trackerSource;
  String get source => trackerSource ?? '$borrower №$contractNumber';

  LoanDraft withCompany(String? id) => _copy(id, contractNumber, agreementDate);

  LoanDraft _copy(String? company, String number, DateTime signed) => LoanDraft(
    id: this.id,
    contractNumber: number,
    borrower: borrower,
    trackerSource: trackerSource,
    companyId: company,
    phone: phone,
    seller: seller,
    lenderDirector: lenderDirector,
    lenderBank: lenderBank,
    lenderAccount: lenderAccount,
    borrowerRegister: borrowerRegister,
    borrowerAddress: borrowerAddress,
    wordTitle: wordTitle,
    description: description,
    products: products,
    agreementDate: signed,
    total: total,
    downPayment: downPayment,
    months: months,
    firstDue: firstDue,
    customRows: customRows,
    regularPlan: regularPlan,
  );

  /// Clip only the short month. Jan 31, Feb 28 and Mar 31 stay anchored
  /// to the original day instead of drifting after February.
  static DateTime monthAfter(DateTime date, int offset) {
    final last = DateTime.utc(date.year, date.month + offset + 1, 0);
    return DateTime.utc(
      date.year,
      date.month + offset,
      date.day > last.day ? last.day : date.day,
    );
  }

  List<Installment> get rows {
    if (customRows case final schedule?) {
      return [
        for (final r in schedule)
          Installment(
            r.due,
            r.amount,
            note: r.note,
            received: r.received,
            paidDate: r.paidDate,
          ),
      ];
    }
    if (months < 1 || months > 60 || principal < months) return [];
    // Keep whole-tugrik contracts in whole tugriks when possible.
    final unit = principal % 100 == 0 && principal >= months * 100 ? 100 : 1;
    final units = principal ~/ unit;
    return [
      for (var i = 0; i < months; i++)
        Installment(
          monthAfter(firstDue, i),
          (units ~/ months + (i < units % months ? 1 : 0)) * unit,
        ),
    ];
  }

  void validate() {
    if (id.trim().isEmpty ||
        contractNumber.trim().isEmpty ||
        borrower.trim().isEmpty) {
      throw const FormatException(
        'Гэрээний дугаар, зээлдэгчийн нэрийг оруулна уу.',
      );
    }
    final serials = <String>{};
    for (final product in products) {
      product.validate();
      final serial = product.serial.trim().toUpperCase();
      if (serial.isNotEmpty && !serials.add(serial)) {
        throw FormatException('Серийн дугаар давхардсан байна ($serial).');
      }
    }
    if (total <= 0 ||
        total >= 100000000000000 ||
        downPayment < 0 ||
        downPayment >= total) {
      throw const FormatException(
        'Нийт үнэ урьдчилгаа төлбөрөөс их байх ёстой.',
      );
    }
    if (months < 1 || months > 60 || principal < months) {
      throw const FormatException(
        'Төлөх сарын тоо болон үлдэгдэл дүнг шалгана уу.',
      );
    }
    if (agreementDate.year < 2000 ||
        firstDue.isBefore(agreementDate) ||
        firstDue.year > 2099) {
      throw const FormatException(
        'Эхний төлөлт гэрээний огнооноос өмнө байж болохгүй.',
      );
    }
    final schedule = rows;
    if (schedule.length != months ||
        schedule.first.due != firstDue ||
        schedule.fold<int>(0, (s, r) => s + r.amount) != principal) {
      throw const FormatException(
        'Хуваарийн хугацаа, дүн нь гэрээний нөхцөлтэй тохирохгүй байна.',
      );
    }
    for (final (index, row) in schedule.indexed) {
      if (row.amount <= 0 ||
          row.due.year > 2099 ||
          (row.received ?? 0) < 0 ||
          (row.received ?? 0) > row.amount ||
          (index > 0 && !row.due.isAfter(schedule[index - 1].due))) {
        throw FormatException(
          '${index + 1}-р төлөлтийн дүн, огноог шалгана уу.',
        );
      }
    }
  }

  Map<String, dynamic> toJson({bool includeWordDetails = true}) => {
    'id': id,
    'contractNumber': contractNumber,
    'borrower': borrower,
    if (trackerSource != null) 'trackerSource': trackerSource,
    'companyId': companyId,
    'phone': phone,
    'seller': seller,
    if (includeWordDetails) ...{
      if (lenderDirector.isNotEmpty) 'lenderDirector': lenderDirector,
      if (lenderBank.isNotEmpty) 'lenderBank': lenderBank,
      if (lenderAccount.isNotEmpty) 'lenderAccount': lenderAccount,
      if (wordTitle.isNotEmpty) 'wordTitle': wordTitle,
      if (borrowerRegister.isNotEmpty) 'borrowerRegister': borrowerRegister,
      if (borrowerAddress.isNotEmpty) 'borrowerAddress': borrowerAddress,
    },
    'description': description,
    if (products.isNotEmpty)
      'products': [for (final product in products) product.toJson()],
    'agreementDate': loanDate(agreementDate),
    'total': total,
    'downPayment': downPayment,
    'months': months,
    'firstDue': loanDate(firstDue),
    if (includeWordDetails && regularPlan) 'regularPlan': true,
    if (customRows != null)
      'customRows': [for (final r in customRows!) r.toRow()],
  };

  factory LoanDraft.fromJson(Map data) => LoanDraft(
    id: data['id'],
    contractNumber: data['contractNumber'],
    borrower: data['borrower'],
    trackerSource: data['trackerSource'],
    companyId: data['companyId'],
    phone: data['phone'] ?? '',
    seller: data['seller'] ?? '',
    lenderDirector: data['lenderDirector'] ?? '',
    lenderBank: data['lenderBank'] ?? '',
    lenderAccount: data['lenderAccount'] ?? '',
    borrowerRegister: data['borrowerRegister'] ?? '',
    borrowerAddress: data['borrowerAddress'] ?? '',
    wordTitle: data['wordTitle'] ?? '',
    description: data['description'] ?? '',
    products: [
      for (final item in data['products'] ?? const [])
        LoanProduct.fromJson(item),
    ],
    agreementDate: parseLoanDate(data['agreementDate'])!,
    total: data['total'],
    downPayment: data['downPayment'] ?? 0,
    months: data['months'],
    firstDue: parseLoanDate(data['firstDue'])!,
    regularPlan: data['regularPlan'] == true,
    customRows: data['customRows'] == null
        ? null
        : [for (final r in data['customRows']) Installment.fromRow(r)],
  );
}

class Loan {
  Loan(this.source, this.rows, {this.agreement}) {
    if (rows.isEmpty || source.isEmpty) {
      throw const FormatException('Хуваарь эсвэл нэр дутуу байна.');
    }
  }
  final String source;
  final List<Installment> rows;
  final LoanDraft? agreement;
  String get name => source
      .replaceFirst(RegExp(r'\.docx$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  int get total => rows.fold(0, (s, r) => s + r.amount);
  int get paid => rows.fold(0, (s, r) => s + (r.received ?? 0));
  int get recordedBalance => total - paid;
  int unverified(DateTime today) =>
      rows.where((r) => r.due.isBefore(today) && r.received == null).length;
  int scheduled(DateTime today) =>
      rows.where((r) => !r.due.isBefore(today)).fold(0, (s, r) => s + r.amount);
  bool get checkDates =>
      rows.indexed.skip(1).any((e) => !e.$2.due.isAfter(rows[e.$1 - 1].due));
  Installment? next(DateTime today) {
    DateTime? first;
    int amount = 0;
    for (final row in rows) {
      if (row.open == 0 || row.due.isBefore(today)) continue;
      if (first == null || row.due.isBefore(first)) {
        first = row.due;
        amount = row.open;
      } else if (row.due == first) {
        amount += row.open;
      }
    }
    return first == null ? null : Installment(first, amount);
  }

  String? companyId;

  /// Set once the server has this contract. The local rows are then a copy.
  String? serverId;
  String? serverSource, serverNumber, serverFile;

  Set<String> get numberKeys => {
    loanNumberKey(agreement?.contractNumber),
    loanNumberKey(serverNumber),
    loanLabelNumber(serverSource ?? source),
    loanLabelNumber(serverFile),
  }..remove('');

  Loan withRows(List<Installment> next) =>
      Loan(source, next, agreement: agreement)
        ..companyId = companyId
        ..serverId = serverId
        ..serverSource = serverSource
        ..serverNumber = serverNumber
        ..serverFile = serverFile;
  int overdue(DateTime today) => rows
      .where((r) => r.received != null && r.due.isBefore(today))
      .fold(0, (sum, r) => sum + r.open);
  DateTime? overdueSince(DateTime today) {
    DateTime? first;
    for (final row in rows) {
      if (row.received == null || row.open == 0 || !row.due.isBefore(today))
        continue;
      if (first == null || row.due.isBefore(first)) first = row.due;
    }
    return first;
  }

  DateTime? get lastPaidDate {
    DateTime? latest;
    for (final row in rows) {
      final date = row.paidDate;
      if ((row.received ?? 0) > 0 &&
          date != null &&
          (latest == null || date.isAfter(latest)))
        latest = date;
    }
    return latest;
  }

  bool sameSchedule(Loan other) =>
      source == other.source &&
      rows.length == other.rows.length &&
      rows.indexed.every(
        (e) =>
            e.$2.due == other.rows[e.$1].due &&
            e.$2.amount == other.rows[e.$1].amount,
      );
}

/// A filename alone is never proof of customer identity. Offer only unique
/// normalized matches, then let the cashier approve each suggestion.
Map<Loan, String> suggestLoanCompanies(
  LoanBook book,
  Map<String, String> names,
) {
  String normalize(String name) => name
      .toLowerCase()
      .replaceAll('и\u0306', 'й')
      .replaceFirst(RegExp(r'^зээлийн гэрээ\s+'), '')
      .replaceAll(RegExp(r'№\s*\d+'), '')
      .replaceFirst(RegExp(r'\s+зээлийн гэрээ\s*$'), '')
      .replaceFirst(RegExp(r'\s+(ххк|llc)\s*$'), '')
      .replaceAll(RegExp(r'[\s"“”]'), '');
  final unique = <String, String?>{};
  for (final entry in names.entries) {
    final name = normalize(entry.value);
    if (name.length < 3) continue;
    unique[name] = unique.containsKey(name) ? null : entry.key;
  }
  final result = <Loan, String>{};
  for (final loan in book.loans) {
    final id = unique[normalize(loan.name)];
    if (loan.companyId == null && id != null) result[loan] = id;
  }
  return result;
}

/// Both receipts survive a restart. The original version must never be
/// replaced by a newer server version while a cashier's edit is pending.
class PendingLoanPayment {
  PendingLoanPayment({
    required this.loanId,
    required this.name,
    required this.companyId,
    required this.contractNumber,
    required Installment original,
    required Installment payment,
    this.attempted = false,
  }) : _original = original.copy(),
       _payment = payment.copy();

  final String loanId, name;
  final String? companyId, contractNumber;
  final Installment _original, _payment;
  final bool attempted;
  Installment get original => _original.copy();
  Installment get payment => _payment.copy();

  bool matches(Loan loan, Installment row) =>
      loan.serverId == loanId &&
      row.due == _original.due &&
      row.amount == _original.amount;

  PendingLoanPayment withAttempt() => PendingLoanPayment(
    loanId: loanId,
    name: name,
    companyId: companyId,
    contractNumber: contractNumber,
    original: _original,
    payment: _payment,
    attempted: true,
  );

  Map<String, dynamic> toJson() => {
    'loanId': loanId,
    'name': name,
    'companyId': companyId,
    'contractNumber': contractNumber,
    'original': _original.toLedgerRow(),
    'payment': _payment.toLedgerRow(),
    'attempted': attempted,
  };

  factory PendingLoanPayment.fromJson(Map data) => PendingLoanPayment(
    loanId: data['loanId'],
    name: data['name'],
    companyId: data['companyId'],
    contractNumber: data['contractNumber'],
    original: Installment.fromRow(data['original']),
    payment: Installment.fromRow(data['payment']),
    attempted: data['attempted'],
  );
}

/// Local references only. Never include the Word bytes or a filesystem path
/// in a ledger, tracker workbook, API request, or AI prompt.
typedef LoanWordRef = ({String digest, String filename});

class LoanBook {
  LoanBook(
    this.loans, {
    this.review = const [],
    this.excluded = const [],
    List<LoanDraft> drafts = const [],
    List<PendingLoanPayment> pending = const [],
    this.lastSyncedAt,
    this.originals = const {},
  }) : drafts = List.of(drafts),
       pending = List.of(pending);
  final List<Loan> loans;
  final List<LoanDraft> drafts;
  final List<PendingLoanPayment> pending;
  final Map<String, LoanWordRef> originals;
  DateTime? lastSyncedAt;
  final List<List<Object?>> review, excluded;
  bool hasPending(Loan loan) => pending.any((p) => p.loanId == loan.serverId);
  PendingLoanPayment? pendingFor(Loan loan, Installment row) =>
      pending.where((p) => p.matches(loan, row)).firstOrNull;

  LoanBook copyWith({
    List<Loan>? loans,
    List<LoanDraft>? drafts,
    List<PendingLoanPayment>? pending,
    DateTime? lastSyncedAt,
    List<List<Object?>>? review,
    List<List<Object?>>? excluded,
    Map<String, LoanWordRef>? originals,
  }) => LoanBook(
    loans ?? this.loans,
    drafts: drafts ?? this.drafts,
    pending: pending ?? this.pending,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    review: review ?? this.review,
    excluded: excluded ?? this.excluded,
    originals: originals ?? this.originals,
  );
  int get rowCount => loans.fold(0, (sum, l) => sum + l.rows.length);
  int get heldCount => excluded.map((r) => r.first).toSet().length;
  int week(DateTime today) => loans
      .expand((l) => l.rows)
      .where(
        (r) => !r.due.isBefore(today) && r.due.difference(today).inDays < 7,
      )
      .fold(0, (n, r) => n + r.open);
  List<Loan> forCompany(String? id) =>
      id == null ? [] : loans.where((l) => l.companyId == id).toList();

  LoanBook withDrafts(List<LoanDraft> next) {
    if (next.map((d) => d.id).toSet().length != next.length) {
      throw const FormatException('Нооргийн дугаар давхардлаа.');
    }
    return copyWith(drafts: next);
  }

  // Historical tracker imports can share a number. Leave their payment
  // links alone, but never assign that number to a newly issued agreement.
  void checkNewNumber(String number, {Loan? replacing}) {
    final key = loanNumberKey(number);
    if (key.isEmpty || key.contains('№')) {
      throw const FormatException('Гэрээний дугаарыг шалгана уу.');
    }
    if (loans.any((l) => l != replacing && l.numberKeys.contains(key)) ||
        review.any(
          (r) =>
              r.length > 1 &&
              (loanNumberKey(r[1]?.toString()) == key ||
                  loanLabelNumber(r.first?.toString()) == key),
        )) {
      throw const FormatException(loanNumberInUse);
    }
  }

  bool canEditHeader(Loan loan) =>
      loan.serverId == null &&
      loan.agreement?.id.startsWith('local-') == true &&
      loan.agreement?.trackerSource == null &&
      !originals.containsKey(loan.agreement?.id) &&
      loan.rows.every((r) => r.serverId == null);

  /// Correct only a POS-issued, unsent contract. The agreed payment dates,
  /// receipts, product details and account linkage must survive the change.
  LoanBook editHeader(Loan loan, String number, DateTime date) {
    if (!loans.contains(loan) || !canEditHeader(loan)) {
      throw const FormatException('Гэрээ өөрчлөгдсөн байна. Дахин нээнэ үү.');
    }
    final draft = loan.agreement!._copy(
      loan.companyId,
      loanEntryNumber(number),
      date,
    );
    draft.validate();
    checkNewNumber(draft.contractNumber, replacing: loan);
    if (drafts.any(
      (d) =>
          loanNumberKey(d.contractNumber) ==
          loanNumberKey(draft.contractNumber),
    )) {
      throw const FormatException('Энэ дугаартай ноорог байна.');
    }
    final edited = Loan(draft.source, loan.rows, agreement: draft)
      ..companyId = loan.companyId;
    return copyWith(loans: [for (final l in loans) l == loan ? edited : l]);
  }

  void _checkDraft(LoanDraft draft) {
    draft.validate();
    checkNewNumber(draft.contractNumber);
    String key(String s) =>
        s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final contract = loanContractKey(draft.borrower, draft.contractNumber);
    bool same(String name, String? number, String? company) =>
        contract != null &&
        (company != null && draft.companyId != null
            ? company == draft.companyId &&
                  loanContractKey(draft.borrower, number) == contract
            : loanContractKey(name, number) == contract);
    if (drafts.any(
          (d) =>
              d.id != draft.id &&
              same(d.borrower, d.contractNumber, d.companyId),
        ) ||
        loans.any(
          (l) =>
              l.agreement?.id == draft.id ||
              key(l.source) == key(draft.source) ||
              same(
                l.agreement?.borrower ?? l.source,
                l.agreement?.contractNumber ??
                    l.serverNumber ??
                    (l.source.contains('№') ? l.source.split('№').last : null),
                l.companyId ?? l.agreement?.companyId,
              ),
        ) ||
        review.any(
          (r) => r.length > 1 && same('${r[0] ?? ''}', r[1]?.toString(), null),
        )) {
      throw const FormatException(
        'Энэ худалдан авагчийн ижил дугаартай гэрээ эсвэл ноорог бүртгэлтэй байна.',
      );
    }
  }

  // Always return a new book so a failed disk write cannot change balances.
  LoanBook saveDraft(LoanDraft draft) {
    _checkDraft(draft);
    return withDrafts([draft, ...drafts.where((d) => d.id != draft.id)]);
  }

  LoanBook confirmDraft(String id) {
    final draft = drafts.where((d) => d.id == id).firstOrNull;
    if (draft == null) throw const FormatException('Ноорог олдсонгүй.');
    _checkDraft(draft);
    return copyWith(
      loans: [
        ...loans,
        Loan(draft.source, draft.rows, agreement: draft)
          ..companyId = draft.companyId,
      ],
      drafts: drafts.where((d) => d.id != id).toList(),
    );
  }

  // Reuse local links only when the entire ordered schedule still matches.
  // Dates alone are ambiguous when a source lists the same day twice.
  ({int replaced, int conflicts, int kept}) reconcile(LoanBook previous) {
    // A server snapshot must leave pending local agreements intact.
    if (identical(previous, this)) return (replaced: 0, conflicts: 0, kept: 0);
    if (pending.isNotEmpty)
      throw const FormatException('Хүлээгдэж буй төлөлттэй байна.');
    pending.addAll(previous.pending);
    lastSyncedAt ??= previous.lastSyncedAt;
    drafts
      ..clear()
      ..addAll(previous.drafts);
    final old = {for (final loan in previous.loans) loan.source: loan};
    final held = {
      for (final loan in previous.loans)
        if (previous.hasPending(loan)) loan.serverId: loan,
    };
    int matched = 0, conflicts = 0, kept = 0;
    for (final (index, loan) in loans.indexed) {
      final existing = held[loan.serverId] ?? old[loan.source];
      if (existing != null && previous.hasPending(existing)) {
        if (loan.serverId != null && loan.serverId != existing.serverId) {
          throw const FormatException(
            'Хүлээгдэж буй төлөлтийн гэрээ зөрж байна.',
          );
        }
        loans[index] = existing;
        held.remove(existing.serverId);
        matched++;
        kept += pending.where((p) => p.loanId == existing.serverId).length;
        continue;
      }
      if (existing?.agreement != null && !loan.sameSchedule(existing!)) {
        throw FormatException(
          '${loan.name} гэрээний хуваарь зөрж байна. Импорт хийгдээгүй.',
        );
      }
      if (existing == null || !loan.sameSchedule(existing)) continue;
      matched++;
      loan.companyId = existing.companyId;
      for (final (i, row) in loan.rows.indexed) {
        final previousRow = existing.rows[i];
        if (previousRow.received == null) continue;
        if (row.received == null) {
          row.received = previousRow.received;
          row.paidDate = previousRow.paidDate;
          kept++;
        } else if (row.received != previousRow.received ||
            (row.paidDate != null &&
                previousRow.paidDate != null &&
                row.paidDate != previousRow.paidDate)) {
          conflicts++;
        } else if (row.paidDate == null && previousRow.paidDate != null) {
          row.paidDate = previousRow.paidDate;
          kept++;
        }
      }
      if (existing.agreement != null) {
        loans[index] = existing.withRows(loan.rows);
      }
    }
    loans.addAll(held.values);
    matched += held.length;
    final names = loans.map((loan) => loan.source.toLowerCase()).toSet();
    for (final loan in previous.loans.where((l) => l.agreement != null)) {
      if (names.contains(loan.source.toLowerCase())) continue;
      loans.add(loan);
      matched++;
    }
    return (replaced: old.length - matched, conflicts: conflicts, kept: kept);
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    if (lastSyncedAt != null)
      'lastSyncedAt': lastSyncedAt!.toUtc().toIso8601String(),
    if (pending.isNotEmpty) 'pending': [for (final p in pending) p.toJson()],
    if (originals.isNotEmpty)
      'originals': {
        for (final e in originals.entries)
          e.key: {'digest': e.value.digest, 'filename': e.value.filename},
      },
    'drafts': [for (final draft in drafts) draft.toJson()],
    'loans': [
      for (final l in loans)
        {
          'source': l.source,
          'company': l.companyId,
          'server': ?l.serverId,
          'serverSource': ?l.serverSource,
          'serverNumber': ?l.serverNumber,
          'serverFile': ?l.serverFile,
          if (l.agreement != null) 'agreement': l.agreement!.toJson(),
          'rows': [for (final r in l.rows) r.toLedgerRow()],
        },
    ],
    'review': review,
    'excluded': excluded,
  };
  factory LoanBook.restore(String text) {
    final data = jsonDecode(text) as Map;
    if (data['version'] != 1) throw const FormatException();
    return LoanBook(
      [
        for (final entry in data['loans'])
          Loan(
              entry['source'],
              [for (final r in entry['rows']) Installment.fromRow(r)],
              agreement: entry['agreement'] == null
                  ? null
                  : LoanDraft.fromJson(entry['agreement']),
            )
            ..companyId = entry['company']
            ..serverId = entry['server']
            ..serverSource = entry['serverSource']
            ..serverNumber = entry['serverNumber']
            ..serverFile = entry['serverFile'],
      ],
      lastSyncedAt: data['lastSyncedAt'] == null
          ? null
          : DateTime.parse(data['lastSyncedAt']).toUtc(),
      originals: {
        for (final e in (data['originals'] as Map? ?? const {}).entries)
          e.key: (
            digest: e.value['digest'] as String,
            filename: e.value['filename'] as String,
          ),
      },
      pending: [
        for (final p in data['pending'] ?? const [])
          PendingLoanPayment.fromJson(p),
      ],
      drafts: [
        for (final d in data['drafts'] ?? const []) LoanDraft.fromJson(d),
      ],
      review: List<List<Object?>>.from(data['review']),
      excluded: List<List<Object?>>.from(data['excluded']),
    );
  }
}
