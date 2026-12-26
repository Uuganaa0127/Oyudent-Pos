import 'dart:convert';
import 'dart:typed_data';

import 'invoice_excel.dart';
import 'loans.dart';
import 'payment_register.dart';

String normalized(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-zа-яёөү0-9]+'), ' ').trim();

class Deposit {
  Deposit(
    this.day,
    this.amount,
    this.payer,
    this.memo,
    this.reference, {
    this.time = '',
    this.account = '',
    this.source = 1,
  });
  final String time, account;
  final int source;
  String get sourceLabel => account.length < 4
      ? 'Файл $source'
      : 'Файл $source · Данс •${account.substring(account.length - 4)}';
  String get dateTime => time.isEmpty ? day : '$day $time';
  final String day, payer, memo, reference;
  final int amount;
  // Keep the original day key readable by older cashier installations.
  late final dayKey = fingerprint(
    reference.isNotEmpty
        ? ['ref', reference.trim().toLowerCase()]
        : [day, amount, normalized(payer), normalized(memo)],
  );
  late final key = reference.isNotEmpty || time.isEmpty
      ? dayKey
      : fingerprint([dayKey, time, account]);
  bool recorded(RegisterSnapshot book) => book.hasBankPayment(dayKey, key);
  bool legacyOverlap(RegisterSnapshot book) =>
      recorded(book) && !book.bankKeys.contains(key);
}

class Statement {
  Statement(this.deposits, this.skipped, {this.fileCount = 1});
  final int fileCount;
  factory Statement.combine(List<Statement> imports) {
    final deposits = <Deposit>[];
    var skipped = 0;
    for (final (index, statement) in imports.indexed) {
      skipped += statement.skipped;
      for (final d in statement.deposits) {
        deposits.add(
          Deposit(
            d.day,
            d.amount,
            d.payer,
            d.memo,
            d.reference,
            account: d.account,
            time: d.time,
            source: index + 1,
          ),
        );
      }
    }
    return Statement(deposits, skipped, fileCount: imports.length);
  }
  final List<Deposit> deposits;
  final int skipped;
}

const _labels = {
  'day': [
    'date',
    'transaction date',
    'огноо',
    'гүйлгээний огноо',
    'гүйлгээ хийсэн огноо',
    'огноо цаг',
    'гүйлгээний өдөр',
  ],
  'credit': [
    'credit',
    'credit amount',
    'кредит гүйлгээ',
    'кредит',
    'deposit',
    'income',
    'орлого',
    'орлогын дүн',
    'орлого төгрөг',
    'орлого mnt',
    'орлогын гүйлгээ',
  ],
  'amount': ['amount', 'дүн', 'гүйлгээний дүн'],
  'debit': [
    'debit',
    'debit amount',
    'дебит гүйлгээ',
    'дебит',
    'зарлага',
    'зарлагын дүн',
    'withdrawal',
  ],
  'type': ['type', 'direction', 'төрөл', 'гүйлгээний төрөл'],
  'payer': [
    'name',
    'payer',
    'sender',
    'харьцсан дансны нэр',
    'илгээгч',
    'шилжүүлэгч',
    'дансны нэр',
    'харилцагч',
    'төлөгч',
    'шилжүүлэгчийн нэр',
  ],
  'memo': [
    'утга',
    'гүйлгээний утга',
    'description',
    'details',
    'memo',
    'narrative',
    'invoice',
    'нэхэмжлэх',
  ],
  'ref': [
    'гүйлгээний дугаар',
    'гүйлгээний дд',
    'лавлах дугаар',
    'transaction id',
    'transaction number',
    'txn id',
    'reference',
    'журналын дугаар',
    'журнал',
  ],
  'currency': ['валют', 'currency'],
};
String? bankColumn(String title) {
  final key = normalized(title);
  return _labels.entries.where((e) => e.value.contains(key)).firstOrNull?.key;
}

List<List<String>> _csv(String source, String delimiter) {
  final rows = <List<String>>[];
  var row = <String>[], buffer = StringBuffer(), quoted = false;
  for (int i = 0; i < source.length; i++) {
    final c = source[i];
    if (c == '"') {
      if (quoted && i + 1 < source.length && source[i + 1] == '"') {
        buffer.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && (c == delimiter || c == '\n' || c == '\r')) {
      row.add(buffer.toString().trim());
      buffer.clear();
      if (c != delimiter) {
        if (row.any((v) => v.isNotEmpty)) rows.add(row);
        row = [];
      }
    } else {
      buffer.write(c);
    }
  }
  if (quoted) throw const FormatException('CSV хашилтыг шалгана уу.');
  if (buffer.isNotEmpty || row.isNotEmpty) {
    row.add(buffer.toString().trim());
    rows.add(row);
  }
  return rows;
}

bool _header(Iterable<String> row) {
  final keys = row.map(bankColumn).toSet();
  return keys.contains('day') &&
      (keys.contains('credit') || keys.contains('amount'));
}

Statement readStatement((Uint8List, String) input) {
  final (bytes, ext) = input;
  if (bytes.length > 12 * 1024 * 1024)
    throw const FormatException('Файлын дээд хэмжээ 12 МБ.');
  if (ext == 'xlsx') {
    final grid = excelRows(bytes, '', rawColumns: true);
    final cols = grid.expand((e) => e.keys).toSet().toList();
    return parseRows([
      for (final row in grid) [for (final c in cols) row[c] ?? ''],
    ]);
  }
  final text = utf8.decode(bytes);
  for (final d in ['\t', ';', ',']) {
    final grid = _csv(text, d);
    if (grid.take(60).any(_header)) return parseRows(grid);
  }
  throw const FormatException(
    'Огноо, Орлого, Гүйлгээний утга багана хэрэгтэй. CSV файлыг UTF-8 хэлбэрээр хадгална уу.',
  );
}

bool _isMnt(String currency) =>
    const ['', 'MNT', '₮', 'ТӨГРӨГ'].contains(currency.trim().toUpperCase());

Statement parseRows(List<List<String>> rows) {
  final start = rows.indexWhere(_header);
  if (start < 0)
    throw const FormatException(
      'Огноо, Орлого, Гүйлгээний утга багана олдсонгүй.',
    );
  // Both exports put the receiving IBAN above the table. The account
  // opposite each transaction is a counterparty, never a transaction ID.
  String account = '';
  for (final row in rows.take(start)) {
    for (final (i, field) in row.indexed) {
      if (normalized(field) == 'валют' &&
          i + 1 < row.length &&
          !_isMnt(row[i + 1])) {
        throw const FormatException('Зөвхөн төгрөгийн хуулга оруулна уу.');
      }
      if (normalized(field) == 'дансны дугаар' && i + 1 < row.length) {
        final currency = RegExp(r'\[([A-Za-z]{3})\]').firstMatch(row[i + 1]);
        if (currency != null && !_isMnt(currency[1]!)) {
          throw const FormatException('Зөвхөн төгрөгийн хуулга оруулна уу.');
        }
      }
      final iban = RegExp(r'^(?:IBAN:?)?(MN\d{18})$')
          .firstMatch(field.toUpperCase().replaceAll(RegExp(r'\s+'), ''));
      if (iban != null) account = iban[1]!;
    }
  }
  final cols = <String, int>{};
  for (final (i, label) in rows[start].indexed) {
    final c = bankColumn(label);
    if (c == null) continue;
    if (cols.containsKey(c))
      throw FormatException('Давхардсан багана • $label');
    cols[c] = i;
  }
  if (!cols.containsKey('credit') && !cols.containsKey('type')) {
    throw const FormatException(
      'Орлого эсвэл гүйлгээний төрлийн багана шаардлагатай.',
    );
  }
  final tx = <Deposit>[];
  var skipped = 0;
  for (final row in rows.skip(start + 1)) {
    if (_header(row) || row.every((v) => v.trim().isEmpty)) continue;
    String cell(String c) =>
        cols[c] == null || cols[c]! >= row.length ? '' : row[cols[c]!].trim();
    final rawDay = cell('day');
    if (['нийт дүн', 'нийт', 'total'].contains(normalized(rawDay))) continue;
    final stamp = rawDay.split(RegExp(r'[T\s]')).first;
    final clock = RegExp(
      r'^[^T\s]+[T\s]+([01]\d|2[0-3]):([0-5]\d)(?::([0-5]\d))?(?:\.\d+)?$',
    ).firstMatch(rawDay);
    final time = clock == null
        ? ''
        : '${clock[1]}:${clock[2]}:${clock[3] ?? '00'}';
    final serial = double.tryParse(stamp);
    final day =
        parseLoanDate(stamp) ??
        (serial != null && serial.isFinite
            ? parseLoanDate(serial.floor().toString(), excel: true)
            : null);
    final value = loanMinorUnits(
      cell(cols.containsKey('credit') ? 'credit' : 'amount')
          .replaceFirst(RegExp(r'^\+'), ''),
    );
    final currency = cell('currency').toUpperCase();
    final type = normalized(cell('type'));
    final credit = [
      'credit',
      'income',
      'deposit',
      'орлого',
      'cr',
      'in',
    ].contains(type);
    if (day == null ||
        day.isAfter(loanToday()) ||
        value == null ||
        value <= 0 ||
        (type.isNotEmpty && !credit) ||
        (!cols.containsKey('credit') && !credit) ||
        (cell('debit').isNotEmpty &&
            !['-', '—'].contains(cell('debit')) &&
            loanMinorUnits(cell('debit')) != 0) ||
        !_isMnt(currency) ||
        [cell('memo'), cell('payer'), cell('ref')].every((s) => s.isEmpty)) {
      skipped++;
      continue;
    }
    tx.add(
      Deposit(
        loanDate(day),
        value,
        cell('payer'),
        cell('memo'),
        cell('ref'),
        time: time,
        account: account,
      ),
    );
  }
  if (tx.isEmpty)
    throw FormatException(
      'Тохирох төгрөгийн орлого олдсонгүй. Алгассан мөр $skipped.',
    );
  return Statement(tx, skipped);
}

String invoiceVatLabel(RecordRow r) {
  final tax = num.tryParse('${r['tax']}');
  final flag = '${r['is_vat'] ?? r['isVat']}'.toLowerCase();
  if (['true', '1'].contains(flag) || (tax ?? 0) > 0) return 'НӨАТ-тай';
  if (['false', '0'].contains(flag) || tax == 0) return 'НӨАТ-гүй';
  return 'НӨАТ тодорхойгүй';
}

// Keep whole-token boundaries. A registration number inside a longer phone
// or account number must not count, even if the amounts happen to agree.
final _legal = RegExp(r'\b(?:llc|ltd)\b|(?:^| )(?:ххк|хк|ббсб)(?= |$)');
final _personalPrefix = RegExp(r'^[а-яёөүa-z]{2}$');
final _prefix = RegExp(
  r'(^| )(?:рд|регистр|rd|reg|invoice|нэхэмжлэх|баримт)(?=\d)',
);
String _name(String value) =>
    normalized(value).replaceAll(_legal, ' ').replaceAll(' ', '');

const _roman = {
  'а': 'a',
  'б': 'b',
  'в': 'v',
  'г': 'g',
  'д': 'd',
  'е': 'e',
  'ё': 'yo',
  'ж': 'j',
  'з': 'z',
  'и': 'i',
  'й': 'i',
  'к': 'k',
  'л': 'l',
  'м': 'm',
  'н': 'n',
  'о': 'o',
  'ө': 'o',
  'п': 'p',
  'р': 'r',
  'с': 's',
  'т': 't',
  'у': 'u',
  'ү': 'u',
  'ф': 'f',
  'х': 'kh',
  'ц': 'ts',
  'ч': 'ch',
  'ш': 'sh',
  'щ': 'sh',
  'ъ': '',
  'ы': 'i',
  'ь': '',
  'э': 'e',
  'ю': 'yu',
  'я': 'ya',
};
String _latin(String s) =>
    s.split('').map((c) => _roman[c] ?? c).join().replaceAll('kh', 'h');

class _Evidence {
  _Evidence(Deposit tx) {
    // The bank's own transaction ID is for duplicate detection only.
    for (final raw in [tx.memo, tx.payer]) {
      final clean = normalized(raw).replaceAll(_prefix, ' ').trim();
      if (clean.isEmpty) continue;
      final words = clean.split(RegExp(r' +'));
      for (var i = 0; i < words.length; i++) {
        var joined = '';
        for (var j = i; j < words.length && j < i + 6; j++) {
          joined += words[j];
          codes.add(joined);
          if (joined.length >= 4) latin.add(_latin(joined));
          // Do not concatenate separate groups of digits as a company ID.
          if (i == j || (j == i + 1 && _personalPrefix.hasMatch(words[i]))) {
            registers.add(joined);
          }
        }
      }
    }
  }
  final codes = <String>{}, registers = <String>{}, latin = <String>{};
}

typedef Suggestion = ({RecordRow row, int score, String reason});

class _InvoiceLookup {
  _InvoiceLookup(this.row, this.due)
    : number = normalized('${row['invoice_number'] ?? ''}').replaceAll(' ', ''),
      reg = normalized('${row['company_register_number'] ?? ''}')
          .replaceAll(' ', ''),
      names = {
        for (final field in [
          'company_name',
          'buyer_name',
          'customer_name',
          'contact_name',
        ])
          if (row[field] is String) _name(row[field]),
      },
      date = DateTime.tryParse('${row['invoice_date']}');
  final RecordRow row;
  final int due;
  final String number, reg;
  final Set<String> names;
  late final romanNames = names.where((n) => n.length >= 5).map(_latin).toSet();
  final DateTime? date;
  late final issueDay = date == null ? null : loanDate(date!);
  bool accepts(Deposit tx) =>
      due >= tx.amount &&
      (issueDay == null || issueDay!.compareTo(tx.day) <= 0);

  Suggestion? match(Deposit tx, _Evidence evidence) {
    final invoice = number.length >= 3 && evidence.codes.contains(number);
    final register = reg.length >= 6 && evidence.registers.contains(reg);
    final buyer = names.any((n) => n.length >= 3 && evidence.codes.contains(n));
    final similar = !buyer && romanNames.any(evidence.latin.contains);
    final exact = tx.amount == due;
    final score =
        (invoice ? 80 : 0) +
        (register ? 40 : 0) +
        (buyer
            ? 20
            : similar
            ? 6
            : 0) +
        (exact ? 10 : 0);
    if (score == 0) return null;
    return (
      row: row,
      score: score,
      reason: [
        if (invoice) 'Баримтын №',
        if (register) 'Регистр',
        if (buyer) 'Нэр',
        if (similar) 'Нэр төстэй',
        if (exact) 'Дүн' else 'Хэсэгчилсэн',
      ].join(' · '),
    );
  }
}

// Build the outstanding list once per snapshot, not once per bank row.
class BankMatcher {
  BankMatcher(Iterable<RecordRow> orders, RegisterSnapshot book) {
    for (final order in orders) {
      final due = book.bankDue(order);
      if (due != null && due > 0) _open.add(_InvoiceLookup(order, due));
    }
  }
  final _open = <_InvoiceLookup>[];
  Iterable<RecordRow> options(Deposit tx) =>
      _open.where((o) => o.accepts(tx)).map((o) => o.row);
  List<Suggestion> rank(Deposit tx) {
    final evidence = _Evidence(tx);
    final result = <Suggestion>[];
    for (final order in _open) {
      if (!order.accepts(tx)) continue;
      final match = order.match(tx, evidence);
      if (match != null) result.add(match);
    }
    return result..sort((a, b) => b.score.compareTo(a.score));
  }
}

bool needsReview(List<Suggestion> ranked) {
  if (ranked.isEmpty || ranked.first.score < 20) return true;
  final best = ranked.first;
  return ranked
      .skip(1)
      .any(
        (other) =>
            other.score == best.score ||
            (best.score >= 80 &&
                other.score >= 20 &&
                (other.score >= 40 ||
                    other.row['company_id'] != best.row['company_id'])) ||
            (best.score < 80 &&
                other.score >= 20 &&
                other.row['company_id'] != best.row['company_id']),
      );
}

List<Suggestion> candidates(
  Deposit tx,
  Iterable<RecordRow> rows,
  RegisterSnapshot book,
) => BankMatcher(rows, book).rank(tx);
