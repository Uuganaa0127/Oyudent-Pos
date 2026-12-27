import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'loan_review.dart';
import 'loans.dart';

/// Read a single Word agreement into the same review format as the Drive
/// importer. Only the cashier can confirm it or attach it to a company.
ReviewedAgreement parseLoanDocx(List<int> bytes, String filename) {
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

  return parseLoanContent(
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
}) {
  String clean(String text) => text
      .replaceAll(RegExp(r'[\u200B\uFEFF]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final paragraphs = lines
      .expand(const LineSplitter().convert)
      .map(clean)
      .where((line) => line.isNotEmpty)
      .toList();
  final report = _LoanContent();
  for (final raw in tables) {
    final table = [
      for (final row in raw)
        if (row.any((s) => s.trim().isNotEmpty)) row.map(clean).toList(),
    ];
    if (table.isEmpty) continue;
    if (!report.readTable(table)) {
      // A report may use a two-column form for the borrower and terms.
      paragraphs.addAll(
        table.where((row) => row.length == 2).map((row) => row.join(': ')),
      );
    }
  }
  if (report.rows.isEmpty) {
    throw const FormatException(
      'Төлөх огноо, дүн бүхий зээлийн хуваарь олдсонгүй.',
    );
  }
  return report.review(
    paragraphs,
    filename.split(RegExp(r'[/\\]')).last,
    digest,
  );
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
    r'20\d{2}(?:[./-]\d{1,2}[./-]\d{1,2}|\s*он(?:ы)?\s*\d{1,2}\s*сар(?:ын)?\s*\d{1,2}(?:\s*өдөр)?)';
String? _iso(String date) {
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
  final warnings = <String>{};
  final goods = <String>{};
  final currencyHints = <String>[];
  int? goodsTotal;
  int? statedSchedule;
  bool hasSchedule = false;

  bool readTable(List<List<String>> table) {
    final header = table.first.map((s) => s.toLowerCase()).toList();
    currencyHints.add(header.join(' '));
    final date = _pattern(r'огноо|хугацаа|өдөр');
    final paid = _pattern(r'төлсөн|төлөгдсөн|хүлээн авсан');
    final due = header.indexWhere((s) => date.hasMatch(s) && !paid.hasMatch(s));
    final amount = header.indexWhere(
      (s) =>
          !date.hasMatch(s) &&
          !paid.hasMatch(s) &&
          _pattern(r'төлөх|төлбөрийн (?:хэмжээ|дүн)|төлөлтийн дүн').hasMatch(s),
    );
    if (due != -1 && amount != -1) {
      if (hasSchedule) {
        throw const FormatException(
          'Нэг файлд хэд хэдэн төлөлтийн хуваарь байна. Гэрээ бүрийг тусад нь оруулна уу.',
        );
      }
      hasSchedule = true;
      final paidAmount = header.indexWhere(
        (s) =>
            !date.hasMatch(s) &&
            paid.hasMatch(s) &&
            _pattern(r'дүн|хэмжээ|төлбөр|₮|төгрөг|mnt').hasMatch(s),
      );
      final paidDate = header.indexWhere(
        (s) => date.hasMatch(s) && paid.hasMatch(s),
      );
      final status = header.indexWhere((s) => s.contains('төлөв'));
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
          'amount': scheduled,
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

  bool _isTotal(List<String> row) =>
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
