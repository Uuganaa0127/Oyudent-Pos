import 'dart:convert';
import 'dart:typed_data';

import 'invoice_excel.dart';
import 'loans.dart';
import 'payment_register.dart';

String normalized(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-zа-яёөү0-9]+'), ' ').trim();

class Deposit {
  Deposit(this.day, this.amount, this.payer, this.memo, this.reference);
  final String day, payer, memo, reference;
  final int amount;
  late final key = fingerprint(
    reference.isNotEmpty
        ? ['ref', reference.trim().toLowerCase()]
        : [day, amount, normalized(payer), normalized(memo)],
  );
}

class Statement {
  Statement(this.deposits, this.skipped);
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
    'deposit',
    'income',
    'орлого',
    'орлогын дүн',
    'орлого төгрөг',
    'орлого mnt',
    'орлогын гүйлгээ',
  ],
  'amount': ['amount', 'дүн', 'гүйлгээний дүн'],
  'debit': ['debit', 'debit amount', 'зарлага', 'зарлагын дүн', 'withdrawal'],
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

Statement parseRows(List<List<String>> rows) {
  final start = rows.indexWhere(_header);
  if (start < 0)
    throw const FormatException(
      'Огноо, Орлого, Гүйлгээний утга багана олдсонгүй.',
    );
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
    final stamp = cell('day').split(RegExp(r'[T\s]')).first;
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
        !['', 'MNT', '₮', 'ТӨГРӨГ'].contains(currency) ||
        [cell('memo'), cell('payer'), cell('ref')].every((s) => s.isEmpty)) {
      skipped++;
      continue;
    }
    tx.add(
      Deposit(loanDate(day), value, cell('payer'), cell('memo'), cell('ref')),
    );
  }
  if (tx.isEmpty)
    throw FormatException(
      'Тохирох төгрөгийн орлого олдсонгүй. Алгассан мөр $skipped.',
    );
  return Statement(tx, skipped);
}

typedef Suggestion = ({RecordRow row, int score, String reason});
List<Suggestion> candidates(
  Deposit tx,
  Iterable<RecordRow> rows,
  RegisterSnapshot book,
) {
  final hay = ' ${normalized('${tx.memo} ${tx.payer} ${tx.reference}')} ';
  final result = <Suggestion>[];
  for (final row in rows) {
    final due = book.due(row);
    if (due == null || due < tx.amount) continue;
    final date = DateTime.tryParse('${row['invoice_date']}');
    if (date != null && loanDate(date).compareTo(tx.day) > 0) continue;
    bool has(String key, int min) {
      final value = normalized(row[key]?.toString() ?? '');
      return value.length >= min && hay.contains(' $value ');
    }

    final invoice = has('invoice_number', 3),
        reg = has('company_register_number', 6),
        buyer = has('company_name', 4),
        exact = tx.amount == due;
    final score =
        (invoice ? 80 : 0) +
        (reg ? 40 : 0) +
        (buyer ? 20 : 0) +
        (exact ? 10 : 0);
    if (score == 0) continue;
    result.add((
      row: row,
      score: score,
      reason: [
        if (invoice) 'Баримтын №',
        if (reg) 'Регистр',
        if (buyer) 'Нэр',
        if (exact) 'Дүн' else 'Хэсэгчилсэн',
      ].join(' · '),
    ));
  }
  return result..sort((a, b) => b.score.compareTo(a.score));
}
