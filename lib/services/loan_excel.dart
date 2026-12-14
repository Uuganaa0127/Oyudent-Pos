import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'loans.dart';

int _serial(DateTime date) =>
    date.difference(DateTime.utc(1899, 12, 30)).inDays;

typedef _Formula = ({String expression, Object value});

Uint8List loanExcel(
  Uint8List template,
  List<Loan> loans,
  DateTime today, {
  List<List<Object?>> review = const [],
  List<List<Object?>> excluded = const [],
}) {
  if (loans.isEmpty) throw const FormatException('Гэрээ сонгоно уу.');
  final archive = ZipDecoder().decodeBytes(template);
  final result = Archive();
  final summary = <List<Object?>>[], ledger = <List<Object?>>[];
  final last = loans.fold(7, (n, loan) => n + loan.rows.length);
  String range(String col) => "'Төлөлт'!\$$col\$8:\$$col\$$last";
  final names = range('B'),
      dates = range('C'),
      amounts = range('D'),
      payments = range('E'),
      open = range('F'),
      states = range('G');
  for (final loan in loans) {
    final i = summary.length + 8;
    final key =
        'SUBSTITUTE(SUBSTITUTE(SUBSTITUTE(B$i,"~","~~"),"*","~*"),"?","~?")';
    final next = loan.next(today);
    final overdue = loan.rows
        .where((r) => r.due.isBefore(today) && r.received != null)
        .fold(0, (s, r) => s + r.open);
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
              'IF(AND(E$j<>"",F$j=0),"Төлсөн",IF(C$j<$asOf,IF(E$j="","Тулгах","Хугацаа хэтэрсэн"),IF(E$j>0,"Хэсэгчлэн төлсөн",IF(C$j=$asOf,"Өнөөдөр","Хүлээгдэж буй"))))',
          value: row.status(today),
        ),
        row.note,
      ]);
    }
  }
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
    final doc = XmlDocument.parse(utf8.decode(entry.content as List<int>));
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
          cell.children.addAll([_element('f', formula), _element('v', cached)]);
        }

        final end = summary.length + 7;
        final week = loans
            .expand((l) => l.rows)
            .where(
              (r) =>
                  !r.due.isBefore(today) && r.due.difference(today).inDays < 7,
            )
            .fold(0, (s, r) => s + r.open);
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
          if (col == 0) continue;
          final item = values[col - 1];
          if (item == null) continue;
          final value = item is _Formula ? item.value : item;
          if (item is _Formula)
            cell.children.add(_element('f', item.expression));
          if (value is String) cell.setAttribute('t', 'str');
          cell.children.add(_element('v', value));
        }
        data.children.add(row);
      }
      sample.remove();
      final end = 7 + rows.length;
      final right = isSummary
          ? 'J'
          : path.endsWith('sheet4.xml')
          ? 'G'
          : 'H';
      final filter = XmlDocument.parse('<x:autoFilter ref="B7:$right$end"/>')
          .rootElement
          .copy();
      doc.rootElement.children.insert(
        doc.rootElement.children.indexOf(data) + 1,
        filter,
      );
      if (isLedger) {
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
  return Uint8List.fromList(ZipEncoder().encode(result)!);
}

XmlElement _element(String tag, Object value) => XmlElement(
  XmlName.parts(tag, prefix: 'x'),
  [],
  [XmlText(value.toString())],
);
