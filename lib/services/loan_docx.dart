import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'loan_review.dart';
import 'loans.dart';
import 'local_loan_ai.dart';

typedef _Document = ({
  List<String> lines,
  List<List<List<String>>> tables,
  String filename,
  String digest,
});
typedef _Schedule = ({
  int table,
  int due,
  int amount,
  int paidDate,
  int paidAmount,
});

const _missingSchedule = FormatException(
  'Төлөх огноо, дүн бүхий зээлийн хуваарь олдсонгүй.',
);

/// Read a single Word agreement into the same review format as the Drive
/// importer. Only the cashier can confirm it or attach it to a company.
ReviewedAgreement parseLoanDocx(List<int> bytes, String filename) =>
    _parse(_word(bytes, filename));

/// Normal agreements never need inference. Only ask the offline model about
/// alternative schedule headings when the standard reader found no schedule.
Future<ReviewedAgreement> parseLoanDocxWithAi(
  List<int> bytes,
  String filename,
  LocalLoanAi ai,
) async {
  final document = _word(bytes, filename);
  try {
    return _parse(document);
  } on FormatException catch (error) {
    if (!identical(error, _missingSchedule)) rethrow;
  }
  final match = await _pickSchedule(document.tables, ai);
  if (match == null) throw _missingSchedule;
  return _parse(document, match);
}

_Document _word(List<int> bytes, String filename) {
  if (bytes.isEmpty || bytes.length > 12 * 1024 * 1024) {
    throw const FormatException('Word файл хоосон эсвэл 12 МБ-аас том байна.');
  }
  final body = _wordBody(bytes);
  final lines = <String>[];
  final tables = <List<List<String>>>[];
  for (final block in body.childElements) {
    switch (block.name.local) {
      case 'p':
        final line = _paragraph(block);
        if (line.isNotEmpty) lines.add(line);
      case 'tbl':
        final table = [
          for (final row in _children(block, 'tr'))
            [
              for (final cell in _children(row, 'tc'))
                _children(cell, 'p').map(_paragraph).join(' ').trim(),
            ],
        ];
        if (table.isNotEmpty) tables.add(table);
    }
  }

  return (
    lines: lines,
    tables: tables,
    filename: filename,
    digest: sha256.convert(bytes).toString(),
  );
}

/// Shared review rules for Word paragraphs and selectable PDF text.
/// Table columns retain their positions even when a receipt cell is empty.
ReviewedAgreement parseLoanContent({
  required List<String> lines,
  required List<List<List<String>>> tables,
  required String filename,
  required String digest,
}) =>
    _parse((lines: lines, tables: tables, filename: filename, digest: digest));

ReviewedAgreement _parse(_Document document, [_Schedule? chosen]) {
  String clean(String text) => text
      .replaceAll(RegExp(r'[\u200B\uFEFF]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final paragraphs = document.lines
      .expand(const LineSplitter().convert)
      .map(clean)
      .where((line) => line.isNotEmpty)
      .toList();
  final report = _LoanContent();
  for (final (index, raw) in document.tables.indexed) {
    final table = [
      for (final row in raw)
        if (row.any((s) => s.trim().isNotEmpty)) row.map(clean).toList(),
    ];
    if (table.isEmpty) continue;
    if (!report.readTable(table, chosen?.table == index ? chosen : null)) {
      // A report may use a two-column form for the borrower and terms.
      paragraphs.addAll(
        table.where((row) => row.length == 2).map((row) => row.join(': ')),
      );
    }
  }
  if (report.rows.isEmpty) throw _missingSchedule;
  if (chosen != null) {
    report.warnings.add(
      'Дотоод AI хуваарийн баганыг танилаа. Огноо, дүнг эх гэрээтэй тулгана уу.',
    );
  }
  return report.review(
    paragraphs,
    document.filename.split(RegExp(r'[/\\]')).last,
    document.digest,
  );
}

// A Word cell may contain arbitrary text, including names or instructions.
// Accept only a short sequence of structural words, never a partial match.
final _headingWords = {
  ...'due date day deadline installment instalment scheduled monthly amount sum payment repayment payable mnt'
      .split(' '),
  ...'огноо хугацаа өдөр тов сар сарын бүрийн хуваарь хуваарийн төлбөр төлбөрийн төлөлт төлөлтийн төлөх төлөгдөх эргэн дүн мөнгөн хэмжээ төгрөг төг'
      .split(' '),
};

final _receipt = _pattern(
  r'төлсөн|төлөгдсөн|хүлээн авсан|(?:^|\s)орсон(?:\s|$)|\b(paid|received|settled|collected)\b',
);
final _receiptDate = _pattern(r'огноо|хугацаа|өдөр|он\s*сар|date|day');
final _receiptSum = _pattern(r'дүн|хэмжээ|төлбөр|₮|төгрөг|mnt|amount|sum');

Future<_Schedule?> _pickSchedule(
  List<List<List<String>>> tables,
  LocalLoanAi ai,
) async {
  final pairs = <({String due, String amount})>[];
  final candidates = <_Schedule>[];
  final date = _pattern(r'огноо|хугацаа|өдөр|тов|date|day|deadline');
  final money = _pattern(
    r'дүн|хэмжээ|төлбөр|төлөлт|төлөх|төг|₮|mnt|amount|sum|payment|install?ment',
  );
  for (final (index, raw) in tables.indexed) {
    final table = raw.where((row) => row.any((s) => s.isNotEmpty)).toList();
    if (table.length < 2 || table.first.length > 16) continue;
    final headers = table.first.map((e) => e.toLowerCase()).toList();
    final dates = <int, String>{}, amounts = <int, String>{};
    final paidDates = <int>[], paidAmounts = <int>[];
    for (final (col, header) in headers.indexed) {
      if (_receipt.hasMatch(header)) {
        if (_receiptDate.hasMatch(header)) {
          paidDates.add(col);
        } else if (_receiptSum.hasMatch(header)) {
          paidAmounts.add(col);
        }
        continue;
      }
      final label = header.replaceAll(RegExp(r'[\s(),.:/₮-]+'), ' ').trim();
      if (label.length > 60 || !label.split(' ').every(_headingWords.contains))
        continue;
      if (date.hasMatch(label)) {
        dates[col] = label;
      } else if (money.hasMatch(label)) {
        amounts[col] = label;
      }
    }
    if (dates.isEmpty || amounts.isEmpty) continue;
    if (candidates.isNotEmpty ||
        paidDates.length > 1 ||
        paidAmounts.length > 1) {
      throw const FormatException(
        'Хуваарь эсвэл төлсөн дүнгийн багана давхардсан байна.',
      );
    }
    final rows = table
        .skip(1)
        .where((row) => !_LoanContent._isTotal(row))
        .toList();
    if (rows.isEmpty ||
        rows.length > 60 ||
        rows.any((row) => row.length != headers.length))
      return null;
    // Validate the actual cells locally. Neither data values nor receipt
    // headings are available for the model to use as a scheduled payment.
    for (final due in dates.keys) {
      if (rows.any((row) => parseLoanDate(row[due]) == null)) continue;
      for (final amount in amounts.keys) {
        if (rows.any((row) => (_amount(row[amount]) ?? 0) <= 0)) continue;
        pairs.add((due: dates[due]!, amount: amounts[amount]!));
        candidates.add((
          table: index,
          due: due,
          amount: amount,
          paidDate: paidDates.singleOrNull ?? -1,
          paidAmount: paidAmounts.singleOrNull ?? -1,
        ));
      }
    }
  }
  if (pairs.isEmpty ||
      pairs.length > 12 ||
      pairs.toSet().length != pairs.length)
    return null;
  final picked = await ai.pickSchedule(pairs);
  return picked != null && picked >= 0 && picked < candidates.length
      ? candidates[picked]
      : null;
}

// Read only the main XML part, never unpack media, follow relationships or
// process external entities. Bound expansion before decompressing the part.
XmlElement _wordBody(List<int> bytes) {
  try {
    final headers = ZipDirectory().headers(
      InputMemoryStream(bytes),
      verify: true,
    );
    ZipFileHeader? part;
    int count = 0;
    for (final header in headers) {
      if (++count > 1500) throw const FormatException();
      if (header.filename != 'word/document.xml') continue;
      if (part != null ||
          header.uncompressedSize <= 0 ||
          header.uncompressedSize > 4 * 1024 * 1024 ||
          !const {0, 8}.contains(header.compressionMethod) ||
          header.generalPurposeBitFlag.isOdd) {
        throw const FormatException();
      }
      part = header;
    }
    final entry = part?.file;
    if (entry == null ||
        entry.flags.isOdd ||
        entry.uncompressedSize != part!.uncompressedSize ||
        !const {
          CompressionType.none,
          CompressionType.deflate,
        }.contains(entry.compressionMethod)) {
      throw const FormatException();
    }
    entry.verify = true;
    entry.throwOnError = true;
    final xml = utf8.decode(entry.getStream().toUint8List());
    if (xml.contains('<!DOCTYPE') ||
        xml.contains('<!ENTITY') ||
        '<'.allMatches(xml).length > 120000) {
      throw const FormatException();
    }
    final doc = XmlDocument.parse(xml).rootElement;
    if (doc.name.local != 'document') throw const FormatException();
    return _children(doc, 'body').single;
  } catch (_) {
    throw const FormatException(
      'Word баримтыг нээж чадсангүй. Нууц үггүй .docx файл сонгоно уу.',
    );
  }
}

Iterable<XmlElement> _children(XmlElement node, String tag) =>
    node.childElements.where((child) => child.name.local == tag);

String _paragraph(XmlElement p) {
  final value = StringBuffer();
  for (final run in p.descendantElements) {
    switch (run.name.local) {
      case 't':
        value.write(run.innerText);
      case 'tab' || 'br' || 'cr':
        value.write(' ');
    }
  }
  return value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

RegExp _pattern(String re) => RegExp(re, caseSensitive: false);
String _match(String value, String re) =>
    _pattern(re).firstMatch(value)?.group(1)?.trim() ?? '';

const _date =
    r'20\d{2}(?:[./-]\d{1,2}[./-]\d{1,2}|\s*он(?:ы)?\s*\d{1,2}(?:\s*[-‑–]\s*(?:р|дугаар|дүгээр))?\s*сар(?:ын)?\s*\d{1,2}(?:\s*өдөр)?)';
String? _iso(String date) {
  // A US-style date is unambiguous only if the second field cannot be
  // a month. Never pick a year for a receipt marked e.g. "11.12".
  final us = RegExp(
    r'^(\d{1,2})/(1[3-9]|2\d|3[01])/(20\d{2})(?: (?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d)?)?$',
  ).firstMatch(date);
  if (us != null) {
    final day = parseLoanDate('${us[3]}-${us[1]}-${us[2]}');
    return day == null ? null : loanDate(day);
  }
  final parts = RegExp(r'\d+').allMatches(date).map((m) => m[0]).toList();
  if (parts.length != 3 || !_pattern('^$_date').hasMatch(date)) return null;
  final day = parseLoanDate(parts.join('-'));
  return day == null ? null : loanDate(day);
}

int? _amount(String value) => loanMinorUnits(
  value.replaceAll(
    _pattern(r'^(?:mnt|төгрөг|төг\.?)\s*|\s*(?:mnt|төгрөг|төг\.?)$'),
    '',
  ),
);

int? _moneyAfter(String text, String label) {
  final value = _match(
    text,
    label + r'\s*(?:нь\s*)?[:=]?\s*(?:₮|MNT)?\s*(\d[\d, ]*(?:\.\d{1,2})?)(?![\d,]|\s*%|\.\d)',
  );
  return _amount(value);
}

class _LoanContent {
  final rows = <Map<String, dynamic>>[];
  final _undatedReceipts = <int, int>{};
  final warnings = <String>{};
  final goods = <String>{};
  final currencyHints = <String>[];
  int? goodsTotal;
  int? statedSchedule;
  bool hasSchedule = false;

  bool readTable(List<List<String>> table, _Schedule? chosen) {
    final header = table.first.map((s) => s.toLowerCase()).toList();
    currencyHints.add(header.join(' '));
    final date = _pattern(r'огноо|хугацаа|өдөр');
    final due =
        chosen?.due ??
        header.indexWhere((s) => date.hasMatch(s) && !_receipt.hasMatch(s));
    final amount =
        chosen?.amount ??
        header.indexWhere(
          (s) =>
              !date.hasMatch(s) &&
              !_receipt.hasMatch(s) &&
              _pattern(r'төлөх|төлбөрийн (?:хэмжээ|дүн)|төлөлтийн дүн')
                  .hasMatch(s),
        );
    if (due != -1 && amount != -1) {
      if (hasSchedule) {
        throw const FormatException(
          'Нэг файлд хэд хэдэн төлөлтийн хуваарь байна. Гэрээ бүрийг тусад нь оруулна уу.',
        );
      }
      hasSchedule = true;
      final paidAmount =
          chosen?.paidAmount ??
          header.indexWhere(
            (s) =>
                !_receiptDate.hasMatch(s) &&
                _receipt.hasMatch(s) &&
                _receiptSum.hasMatch(s),
          );
      final paidDate =
          chosen?.paidDate ??
          header.indexWhere(
            (s) => _receiptDate.hasMatch(s) && _receipt.hasMatch(s),
          );
      final status = header.indexWhere((s) => s.contains('төлөв'));
      final note = header.indexWhere(
        (s) => const {'тэмдэглэл', 'тайлбар', 'note', 'notes'}.contains(s),
      );
      for (final row in table.skip(1)) {
        if (row.length == header.length &&
            row.indexed.every((e) => e.$2.toLowerCase() == header[e.$1]))
          continue;
        String cell(int index) =>
            index >= 0 && index < row.length ? row[index] : '';
        if (_isTotal(row)) {
          statedSchedule = _amount(cell(amount)) ?? _amount(row.last);
          continue;
        }
        if (rows.length >= 60)
          throw const FormatException('Төлөлтийн тоо 60-аас хэтэрсэн байна.');
        final dueDate = _iso(cell(due));
        final scheduled = _amount(cell(amount));
        currencyHints.add(cell(amount));
        if (dueDate == null || (scheduled ?? 0) <= 0)
          warnings.add('Хуваарийн огноо, дүнг шалгана уу.');
        // Blank receipt cells are unverified. A scheduled sum is never
        // evidence of payment, even if its due date is well in the past.
        final proof = cell(paidAmount);
        final unpaid = cell(status).toLowerCase() == 'төлөөгүй';
        var received = _amount(proof);
        final actual = _iso(cell(paidDate));
        if (received == null && unpaid && proof.isEmpty) received = 0;
        if (actual == null &&
            cell(paidDate).isNotEmpty &&
            !unpaid &&
            received != null &&
            received > 0 &&
            received <= (scheduled ?? 0)) {
          _undatedReceipts[rows.length] = received;
        }
        if ((proof.isNotEmpty && received == null) ||
            (unpaid && (received ?? 0) > 0) ||
            (received ?? 0) > (scheduled ?? 0) ||
            (cell(paidDate).isNotEmpty &&
                (actual == null || (received ?? 0) <= 0))) {
          warnings.add('${rows.length + 1}-р төлөлтийн баримтыг тулгана уу.');
          received = null;
        }
        rows.add({
          'due': dueDate,
          'rawDue': cell(due),
          'rawPaidDate': cell(paidDate),
          'amount': scheduled,
          if (cell(note).isNotEmpty) 'note': cell(note),
          if (received != null) 'received': received,
          if ((received ?? 0) > 0 && actual != null) 'paidDate': actual,
        });
      }
      return true;
    }

    final item = header.indexWhere(
      (s) => _pattern(
        r'бараа|бүтээгдэхүүн|тоног төхөөрөмж|материал|загвар|нэр төрөл',
      ).hasMatch(s),
    );
    if (item < 0) return false;
    for (final row in table.skip(1)) {
      if (_isTotal(row)) {
        goodsTotal = _amount(row.last);
      } else if (row.length > item && row[item].isNotEmpty) {
        goods.add(row[item]);
      }
    }
    return true;
  }

  static bool _isTotal(List<String> row) =>
      row.take(2).any((s) => _pattern(r'^(?:нийт|нийлбэр)').hasMatch(s));

  ReviewedAgreement review(List<String> lines, String filename, String digest) {
    final full = lines.join('\n');
    final front = lines.take(14).join(' ');
    final title =
        lines
            .take(14)
            .where(
              (line) => line.contains('№') && _pattern(_date).hasMatch(line),
            )
            .firstOrNull ??
        '';
    final number = _match(
      full,
      r'(?:гэрээний\s*(?:дугаар|№)|гэрээ\s*№|№)\s*[:.]?\s*([а-яөүa-z0-9][а-яөүa-z0-9./_-]{0,49})',
    );
    final explicit = _match(
      full,
      r'(?:гэрээний огноо|гэрээ байгуулсан (?:огноо|өдөр)|гэрээний өдөр|(?:^|\n)огноо)\s*[:.]?\s*(' +
          _date +
          ')',
    );
    final standalone = lines
        .take(6)
        .where(
          (s) => _pattern(
            '^($_date)'
            r'\.?$',
          ).hasMatch(s),
        );
    final day = _iso(
      explicit.isNotEmpty
          ? explicit
          : title.isNotEmpty
          ? _match(title, '($_date)')
          : standalone.length == 1
          ? standalone.single
          : '',
    );
    final supplier = _match(
      front,
      r'нэг\s+талаас\s+(.{1,90}?ххк)(?:\s|/|\(|,|$)',
    );
    final seller = supplier.isNotEmpty
        ? supplier
        : _match(
            full,
            r'(?:^|\n)(?:ханган нийлүүлэгч|зээлдүүлэгч)\s*[:\-]?\s+([^_\n][^\n]{0,119})',
          );
    final party = _match(
      front,
      r'нөгөө\s*(?:талаас\s*)?(.{1,300}?)(?:/\s*захиалагч|цаашид\s*/?\s*захиалагч|захиалагч гэх|нар дараах)',
    );
    const buyerLabel =
        r'(?:зээлдэгч|захиалагч|худалдан авагч|харилцагч|байгууллагын нэр)';
    final labelled = _match(
      full,
      r'(?:^|\n)' +
          buyerLabel +
          r'(?:ийн нэр|ийн нэршил)?\s*[:\-]\s*([^\n]{1,220})',
    );
    // The POS print form separates buyer name and phone by spacing,
    // without colons. Ignore the blank signature lines on the last page.
    final printedBuyer = _match(
      full,
      r'(?:^|\n)захиалагч\s+([^_\n][^\n]{0,148}?\s+утас[^\n]*)',
    );
    final buyer = labelled.isNotEmpty
        ? labelled
        : party.isNotEmpty
        ? party
        : printedBuyer;
    const reg = r'(?:р[./]?д|регистр(?:ийн)?(?: дугаар)?)(?=[\s.:/\d])';
    final name = buyer
        .split(
          _pattern(
            r'\s*(?:/|\(|,|төлөөлж|цаашид|(?:компани\s*)?' +
                reg +
                r'\s*(?:[:/]|(?=\d))|утас|\d{6,})',
          ),
        )
        .first
        .replaceFirst(_pattern(r'-(?:ийг|ыг|г|ийн|ны|н)$'), '')
        .replaceAll(RegExp(r'["“”«»]'), '')
        .trim();
    // Do not search the entire contract for a register number or phone.
    // Seller and buyer details often occur together on one line.
    String contact(String key) {
      final label = _match(
        full,
        r'(?:^|\n)' +
            buyerLabel +
            r'(?:ийн|ын)?\s+' +
            key +
            r'\s*[:./]?\s*([^\n]+)',
      );
      if (label.isNotEmpty) return label;
      final within = _match(buyer, key + r'\s*[:./]?\s*(.+)');
      if (within.isNotEmpty) return within;
      if (labelled.isNotEmpty) {
        final local = lines
            .skipWhile((s) => !s.contains(labelled))
            .skip(1)
            .take(2)
            .takeWhile(
              (s) =>
                  !_pattern(r'нийлүүлэгч|худалдагч|зээлдүүлэгч|данс')
                      .hasMatch(s),
            );
        for (final line in local) {
          final value = _match(line, '^' + key + r'\s*[:./]?\s*(.+)');
          if (value.isNotEmpty) return value;
        }
      }
      return '';
    }

    final registration = _match(contact(reg), r'^(\d{6,12})(?!\d)');
    final phone = _match(
      contact(r'утас(?:ны дугаар)?'),
      r'^(?:\+?976[- ]?)?([5-9]\d{3}[- ]?\d{4})(?!\d)',
    ).replaceAll(RegExp(r'[- ]'), '');
    if (goods.isEmpty) {
      final description = _match(
        full,
        r'(?:^|\n)бараа, материал, тоо хэмжээ\s+([^_\n][^\n]*)',
      );
      if (description.isNotEmpty) goods.add(description);
      final start = lines.indexWhere(
        (line) => line.toLowerCase() == 'бараа, тоо хэмжээ, серийн дугаар',
      );
      if (start >= 0) {
        for (final line in lines.skip(start + 1)) {
          final item = _match(line, r'^\d+\.\s+(.+)');
          if (item.isEmpty) break;
          goods.add(item);
        }
      }
    }
    final currencyText = [full, ...currencyHints].join(' ');
    final currency =
        _pattern(r'евро(?![а-яөү])|\beur\b|€').hasMatch(currencyText)
        ? 'EUR'
        : _pattern(r'доллар|\busd\b|\$').hasMatch(currencyText)
        ? 'USD'
        : _pattern(r'₮|төгрөг|төг\.|\bmnt\b').hasMatch(currencyText)
        ? 'MNT'
        : '';
    final written = _moneyAfter(
      full,
      r'(?:нийт\s+(?:[^\d\n]{1,55}?\s+)?(?:үнэ|дүн)|зээлийн дүн|гэрээний үнэ)',
    );
    final total = goodsTotal ?? written;
    final down = _moneyAfter(full, r'урьдчилгаа(?:нд| төлбөр)?');
    if (goodsTotal != null && written != null && goodsTotal != written)
      warnings.add('Барааны хүснэгт ба гэрээний дүн зөрсөн.');
    final sum = rows.fold<int>(0, (s, r) => s + ((r['amount'] as int?) ?? 0));
    if (statedSchedule != null && statedSchedule != sum)
      warnings.add('Хуваарийн нийлбэр ба нийт мөр зөрсөн.');
    if (total != sum + (down ?? 0))
      warnings.add('Хуваарь ба гэрээний дүнг тулгана уу.');
    if (currency != 'MNT') warnings.add('Валютыг шалгана уу.');
    // Held foreign schedules are evidence only. Preserve the literal
    // receipts even where the source gives no reliable calendar date.
    if (currency == 'EUR' || currency == 'USD') {
      for (final entry in _undatedReceipts.entries) {
        rows[entry.key]['received'] = entry.value;
      }
      String? previous;
      for (final row in rows) {
        final due = row['due'] as String?;
        if (due == null) continue;
        if (previous != null && due.compareTo(previous) <= 0) {
          warnings.add('Хуваарийн огнооны дарааллыг эх гэрээтэй тулгана уу.');
        }
        previous = due;
      }
    }
    if (day == null || number.isEmpty)
      warnings.add('Гэрээний огноо, дугаарыг шалгана уу.');
    if (name.isEmpty || name.length > 96)
      warnings.add('Зээлдэгчийн нэрийг шалгана уу.');
    return ReviewedAgreement({
      'id': digest,
      'filename': filename,
      'contractNumber': number,
      'borrower': name.length > 96 ? '' : name,
      'companyRegister': registration,
      'phone': phone,
      'seller': seller,
      'agreementDate': day,
      'description': goods.join('; '),
      'currency': currency,
      'total': total,
      'downPayment': down,
      'rows': rows,
      'warnings': warnings.toList(),
    });
  }
}
