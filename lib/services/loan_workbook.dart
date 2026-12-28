import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'loans.dart';

int _serial(DateTime date) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).difference(DateTime.utc(1899, 12, 30)).inDays;

typedef _Formula = ({String expression, Object value});

/// Fill the bundled blank tracker with the selected schedules only. Raw
/// installments are authoritative. Never infer receipts from formula totals.
/// [excluded] and [heldReview] use the tracker sheet order and original
/// currency units. Held dates are literal text, even if incomplete or invalid.
Uint8List makeLoanWorkbook(
  Uint8List template,
  List<Loan> loans,
  DateTime today, {
  List<List<Object?>> excluded = const [],
  List<List<Object?>> heldReview = const [],
}) {
  if (loans.isEmpty && excluded.isEmpty) {
    throw const FormatException('Гэрээ сонгоно уу.');
  }
  final archive = ZipDecoder().decodeBytes(template);
  final result = Archive();
  final summary = <List<Object?>>[],
      ledger = <List<Object?>>[],
      review = <List<Object?>>[];
  final seen = <String>{};
  final includePaidDate = loans.any(
    (l) => l.rows.any((r) => r.paidDate != null),
  );
  final last = loans.fold(7, (n, loan) => n + loan.rows.length);
  String range(String col) => "'Төлөлт'!\$$col\$8:\$$col\$$last";
  final names = range('B'),
      dates = range('C'),
      amounts = range('D'),
      payments = range('E'),
      open = range('F'),
      states = range('G');
  for (final loan in loans) {
    if (loan.name.isEmpty || !seen.add(loan.name.toLowerCase())) {
      throw const FormatException('Гэрээний нэр дутуу эсвэл давхардсан байна.');
    }
    final agreement = loan.agreement;
    if (agreement != null) {
      agreement.validate();
      if (!loan.sameSchedule(Loan(agreement.source, agreement.rows))) {
        throw const FormatException(
          'Төлөлтийн хуваарь гэрээтэй тохирохгүй байна.',
        );
      }
    }
    review.add([
      loan.source,
      agreement?.contractNumber,
      'Орсон',
      'MNT',
      loan.rows.length,
      loan.total / 100,
      null,
    ]);
    final i = summary.length + 8;
    final key =
        '"="&SUBSTITUTE(SUBSTITUTE(SUBSTITUTE(B$i,"~","~~"),"*","~*"),"?","~?")';
    final next = loan.next(today);
    final overdue = loan.overdue(today);
    final conditions = '$names,$key,$dates,">="&\$C\$6,$open,">0"';
    summary.add([
      loan.source,
      (
        expression:
            'IF(COUNTIFS($conditions)=0,"",_xlfn.MINIFS($dates,$conditions))',
        value: next == null ? '' : _serial(next.due),
      ),
      (
        expression: 'IF(C$i="","",SUMIFS($open,$names,$key,$dates,C$i))',
        value: next == null ? '' : next.open / 100,
      ),
      (
        expression: 'SUMIFS($amounts,$names,$key,$dates,">="&\$C\$6)',
        value: loan.scheduled(today) / 100,
      ),
      (
        expression:
            'IF(COUNTIFS($names,$key,$payments,"<>")=0,"",SUMIFS($payments,$names,$key))',
        value: loan.rows.every((r) => r.received == null)
            ? ''
            : loan.paid / 100,
      ),
      (
        expression: 'IF(OR(H$i>0,F$i=""),"",ROUND(J$i-F$i,2))',
        value:
            loan.unverified(today) > 0 ||
                loan.rows.every((r) => r.received == null)
            ? ''
            : loan.recordedBalance / 100,
      ),
      (
        expression: 'COUNTIFS($names,$key,$states,"Тулгах")',
        value: loan.unverified(today),
      ),
      (
        expression:
            'IF(H$i>0,"",SUMIFS($open,$names,$key,$states,"Хугацаа хэтэрсэн"))',
        value: loan.unverified(today) > 0 ? '' : overdue / 100,
      ),
      (expression: 'SUMIFS($amounts,$names,$key)', value: loan.total / 100),
    ]);
    for (final row in loan.rows) {
      if (row.due.year < 2000 ||
          row.due.year > 2099 ||
          row.amount <= 0 ||
          row.amount >= 100000000000000 ||
          (row.received ?? 0) < 0 ||
          row.open < 0 ||
          (row.paidDate != null &&
              ((row.received ?? 0) <= 0 ||
                  row.paidDate!.year < 2000 ||
                  row.paidDate!.isAfter(today)))) {
        throw const FormatException('Төлөлтийн огноо, дүнг шалгана уу.');
      }
      final j = ledger.length + 8;
      const asOf = "'Зээл'!\$C\$6";
      ledger.add([
        loan.source,
        _serial(row.due),
        row.amount / 100,
        row.received == null ? null : row.received! / 100,
        (
          expression: 'IF(AND(E$j="",C$j<$asOf),"",ROUND(D$j-E$j,2))',
          value: row.received == null && row.due.isBefore(today)
              ? ''
              : row.open / 100,
        ),
        (
          expression:
              'IF(AND(E$j<>"",F$j=0),"Төлсөн",IF(C$j<$asOf,IF(E$j="","Тулгах","Хугацаа хэтэрсэн"),IF(E$j<>"",IF(E$j=0,"Төлөөгүй","Хэсэгчлэн төлсөн"),IF(C$j=$asOf,"Өнөөдөр","Хүлээгдэж буй"))))',
          value: row.status(today),
        ),
        row.note,
        if (includePaidDate)
          row.paidDate == null ? null : _serial(row.paidDate!),
      ]);
    }
  }
  final heldCurrencies = <String, String>{};
  for (final row in excluded) {
    if (row.length < 6 ||
        row.length > 9 ||
        row.first is! String ||
        (row.first as String).trim().isEmpty ||
        row[3] is! String ||
        (row[3] as String).trim().isEmpty) {
      throw const FormatException(
        'Тусдаа хуудасны нэр, валют, мөрийг шалгана уу.',
      );
    }
    final source = row.first as String;
    final currency = row[3] as String;
    if (heldCurrencies.putIfAbsent(source, () => currency) != currency) {
      throw const FormatException('Нэг гэрээнд өөр валют байна.');
    }
  }
  if (loans.any((l) => heldCurrencies.containsKey(l.source))) {
    throw const FormatException('Ижил гэрээ Тусдаа ба Төлөлт хуудсанд байна.');
  }
  for (final row in heldReview) {
    if (row.length != 7 ||
        !heldCurrencies.containsKey(row.first) ||
        row[3] != heldCurrencies[row.first]) {
      throw const FormatException(
        'Эх сурвалж болон Тусдаа хуудасны нэр, валют зөрлөө.',
      );
    }
    review.add(row);
  }
  final heldDetails = excluded.any((row) => row.length > 6);
  for (final entry in archive.files) {
    final path = entry.name;
    if (![
      'xl/worksheets/sheet1.xml',
      'xl/worksheets/sheet2.xml',
      'xl/worksheets/sheet3.xml',
      'xl/worksheets/sheet4.xml',
      'xl/workbook.xml',
    ].contains(path)) {
      result.addFile(entry);
      continue;
    }
    final doc = XmlDocument.parse(utf8.decode(entry.content));
    if (path == 'xl/workbook.xml') {
      doc.rootElement.children.add(
        XmlDocument.parse('<x:calcPr calcMode="auto" fullCalcOnLoad="1"/>')
            .rootElement
            .copy(),
      );
    } else {
      final isSummary = path.endsWith('sheet1.xml');
      final data = doc.findAllElements('x:sheetData').single;
      if (isSummary) {
        if (summary.isEmpty) {
          final info = data
              .findAllElements('x:c')
              .firstWhere((c) => c.getAttribute('r') == 'B5');
          info.children
            ..clear()
            ..add(
              _element(
                'v',
                'Хуваарийг “Тусдаа” хуудсанд эх валютаар нь харуулав. Төгрөгийн нийлбэрт оруулаагүй.',
              ),
            );
        }
        final asOf = data
            .findAllElements('x:c')
            .firstWhere((c) => c.getAttribute('r') == 'C6');
        asOf.removeAttribute('t');
        asOf.children.removeWhere(
          (n) => n is XmlElement && n.name.local == 'v',
        );
        asOf.children.add(_element('v', _serial(today)));
        void metric(String ref, String formula, num cached) {
          final cell = data
              .findAllElements('x:c')
              .firstWhere((c) => c.getAttribute('r') == ref);
          cell.removeAttribute('t');
          cell.children.clear();
          if (summary.isNotEmpty) cell.children.add(_element('f', formula));
          cell.children.add(_element('v', cached));
        }

        final end = summary.length + 7;
        final week = LoanBook(loans).week(today);
        metric(
          'E6',
          'SUMIFS($open,$dates,">="&C6,$dates,"<"&C6+7)',
          week / 100,
        );
        metric(
          'G6',
          'SUM(E8:E$end)',
          loans.fold<int>(0, (s, l) => s + l.scheduled(today)) / 100,
        );
        metric(
          'I6',
          'SUM(H8:H$end)',
          loans.fold<int>(0, (s, l) => s + l.unverified(today)),
        );
      }
      final sample = data.findElements('x:row').last;
      final isLedger = path.endsWith('sheet2.xml');
      final isHeld = path.endsWith('sheet4.xml');
      // Append after the original columns so older readers retain their layout.
      void appendColumn(String label, int styleIndex) {
        final number = sample.findElements('x:c').length + 1;
        final cols = doc.findAllElements('x:cols').single;
        final col = cols.findElements('x:col').elementAt(styleIndex).copy()
          ..setAttribute('min', '$number')
          ..setAttribute('max', '$number');
        cols.children.add(col);
        final header = data
            .findElements('x:row')
            .firstWhere((r) => r.getAttribute('r') == '7');
        final cell = header.findElements('x:c').last.copy()
          ..setAttribute('r', '${String.fromCharCode(64 + number)}7');
        cell.children
          ..clear()
          ..add(_element('v', label));
        header.children.add(cell);
        sample.children.add(
          sample.findElements('x:c').elementAt(styleIndex).copy(),
        );
      }

      if (isLedger && includePaidDate) appendColumn('Төлсөн огноо', 2);
      if (isHeld && heldDetails) {
        appendColumn('Төлсөн дүн', 5);
        appendColumn('Төлсөн огноо', 3);
        appendColumn('Тэмдэглэл', 1);
      }
      final rows = isSummary
          ? summary
          : isLedger
          ? ledger
          : path.endsWith('sheet3.xml')
          ? review
          : excluded;
      for (final (offset, values) in rows.indexed) {
        final row = sample.copy();
        final number = offset + 8;
        row.setAttribute('r', '$number');
        for (final (col, cell) in row.findElements('x:c').indexed) {
          cell.setAttribute('r', '${String.fromCharCode(65 + col)}$number');
          if (col == 0 || col > values.length) continue;
          final item = values[col - 1];
          if (item == null) continue;
          final value = item is _Formula ? item.value : item;
          if (item is _Formula)
            cell.children.add(_element('f', item.expression));
          if (value is String) {
            if (value.length > 32767 ||
                RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]').hasMatch(value)) {
              throw const FormatException('Excel нүдний текстийг шалгана уу.');
            }
            // Even formula-looking names and notes remain plain text.
            cell.setAttribute('t', 'str');
          } else if (value is! num || !value.isFinite) {
            throw const FormatException('Excel нүдний утгыг шалгана уу.');
          }
          cell.children.add(_element('v', value));
        }
        data.children.add(row);
      }
      final right = String.fromCharCode(64 + sample.findElements('x:c').length);
      sample.remove();
      final end = 7 + rows.length;
      final filter = XmlDocument.parse('<x:autoFilter ref="B7:$right$end"/>')
          .rootElement
          .copy();
      doc.rootElement.children.insert(
        doc.rootElement.children.indexOf(data) + 1,
        filter,
      );
      if (isLedger && rows.isNotEmpty) {
        final validation = XmlDocument.parse(
          '<x:dataValidations count="1"><x:dataValidation type="decimal" operator="between" allowBlank="1" showErrorMessage="1" error="Төлөх дүнг шалгана уу." sqref="E8:E$end"><x:formula1>0</x:formula1><x:formula2>D8</x:formula2></x:dataValidation></x:dataValidations>',
        ).rootElement.copy();
        doc.rootElement.children.insert(
          doc.rootElement.children.indexOf(filter) + 1,
          validation,
        );
      }
    }
    final bytes = utf8.encode(doc.toXmlString());
    result.addFile(ArchiveFile(path, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(result));
}

XmlElement _element(String tag, Object value) => XmlElement(
  XmlName.parts(tag, prefix: 'x'),
  [],
  [XmlText(value.toString())],
);
