import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'cashier_fixture.dart';

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:archive/archive.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:oyudent_pos/services/bank_match.dart';
import 'package:oyudent_pos/services/payment_register.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';
import 'package:oyudent_pos/services/statement_pdf.dart';

RecordRow sale(String id) => {
  'id': id,
  'invoice_number': 'POS-$id',
  'branch_id': 'b',
  'company_id': 'c',
  'company_name': 'Dental Art',
  'total_gross': '1234.50',
  'invoice_date': '2025-01-01',
  'status_code': 'ORDER_STATUS_DELIVERED',
};
void main() {
  test('Two cashiers synchronize, reject duplicate credits, stale edits and overpayment, reverse and close separately by branch', () async {
    final dir = await Directory.systemTemp.createTemp('oyudent-sync-');
    addTearDown(() => dir.delete(recursive: true));
    final a = PaymentRegister(dir, 'one', shared: true);
    await a.initialize();
    final b = PaymentRegister(dir, 'two', shared: true);
    final row = sale('101');
    const day = '2025-02-01';
    await a.record(
      row,
      revision: 0,
      day: day,
      amount: 23450,
      method: 'bank',
      bankKey: 'txn1',
    );
    final snapshot = await b.read();
    expect(snapshot.payment(row, shared: true)?.state, PaymentState.partial);
    expect(snapshot.due(row), 100000);
    expect(snapshot.due({...row, 'total_gross': 9999}), isNull);
    expect(snapshot.due({...row, 'is_loan': true}), isNull);
    expect(
      snapshot.due({...row, 'status_code': 'ORDER_STATUS_RETURNED'}),
      isNull,
    );
    expect(snapshot.due({...row, 'is_paid': true}), isNull);
    expect(snapshot.due({...row, 'branch_id': 'other'}), 123450);
    await expectLater(
      b.record(row, revision: 0, day: day, amount: 100000, method: 'cash'),
      throwsFormatException,
    );
    await expectLater(
      b.record(row, revision: 1, day: day, amount: 100001, method: 'cash'),
      throwsFormatException,
    );
    await expectLater(
      b.record(
        sale('102'),
        revision: 1,
        day: day,
        amount: 23450,
        method: 'bank',
        bankKey: 'txn1',
      ),
      throwsFormatException,
    );
    final full = await b.record(
      row,
      revision: 1,
      day: day,
      amount: 100000,
      method: 'cash',
    );
    expect(full.payment(row, shared: true)?.state, PaymentState.paid);
    final reversed = await a.reverse(full.entries.last, 2, 'Wrong method');
    expect(reversed.due(row), 100000);
    final updated = await b.record(
      row,
      revision: 3,
      day: day,
      amount: 100000,
      method: 'card',
    );
    expect(updated.totals('b', day), {
      'bank': 23450,
      'card': 100000,
      'cash': 0,
    });
    await expectLater(
      a.closeDay('b', day, 4, {'cash': 1, 'card': 100000, 'bank': 23450}, ''),
      throwsFormatException,
    );
    await a.closeDay('b', day, 4, updated.totals('b', day), '');
    await expectLater(
      b.reverse(updated.entries.last, 5, 'x'),
      throwsFormatException,
    );
    await expectLater(
      b.record(sale('102'), revision: 5, day: day, amount: 500, method: 'cash'),
      throwsFormatException,
    );
    expect((await b.read()).closed, hasLength(1));
    await a.file.writeAsString('bad', mode: FileMode.append);
    await expectLater(b.read(), throwsFormatException);
  });
  test('Only incoming MNT, exact invoice ahead of amount, missing and duplicate headers fail safely', () {
    final statement = readStatement((
      utf8.encode(
        'Банкны хуулга\nОгноо,Орлого,Зарлага,Шилжүүлэгч,Гүйлгээний утга,Гүйлгээний дугаар,Валют\n2025-01-02,"1,234.50",0,Dental Art,POS-101,TXN1,MNT\n2025-01-02,,100,,out,D1,MNT\n2025-01-03,100,0,,USD,U1,USD\n2025-01-02,100,40,,x,x,MNT',
      ),
      'csv',
    ));
    final deposit = statement.deposits.single;
    expect(statement.skipped, 3);
    expect(deposit.amount, 123450);
    final ranked = candidates(deposit, [
      sale('1011'),
      sale('101'),
      {...sale('102'), 'is_paid': true},
    ], RegisterSnapshot([]));
    expect(ranked.length, 2);
    expect(ranked.first.row['id'], '101');
    expect(ranked.last.reason, isNot(contains('Баримтын №')));
    expect(
      () => parseRows([
        ['date', 'amount', 'payer'],
        ['2025-01-01', '99', 'X'],
      ]),
      throwsFormatException,
    );
    expect(
      () => parseRows([
        ['date', 'credit', 'credit'],
        ['2025-01-01', '99', '99'],
      ]),
      throwsFormatException,
    );
  });

  test(
    'Spreadsheet import detects headers below title, normalizes Excel dates',
    () {
      final archive = Archive();
      void put(String path, String xml) =>
          archive.addFile(ArchiveFile.string(path, xml));
      put(
        'xl/workbook.xml',
        '<workbook xmlns:r="r"><sheets><sheet name="Account" r:id="s"/></sheets></workbook>',
      );
      put(
        'xl/_rels/workbook.xml.rels',
        '<Relationships><Relationship Id="s" Target="worksheets/sheet1.xml"/></Relationships>',
      );
      put(
        'xl/worksheets/sheet1.xml',
        '<worksheet><sheetData><row r="1"><c r="A1"><v>Title</v></c></row><row r="3"><c r="A3"><v>Date</v></c><c r="C3"><v>Credit</v></c><c r="D3"><v>Memo</v></c></row><row r="4"><c r="A4"><v>45658</v></c><c r="C4"><v>1000.50</v></c><c r="D4"><v>POS-101</v></c></row></sheetData></worksheet>',
      );
      final deposit = readStatement((
        Uint8List.fromList(ZipEncoder().encode(archive)),
        'xlsx',
      )).deposits.single;
      expect(deposit.amount, 100050);
      expect(deposit.day, '2025-01-01');
    },
  );
  test('Text PDF table reads credit separately from debit', () async {
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        build: (_) => pw.TableHelper.fromTextArray(
          headers: ['Date', 'Credit', 'Debit', 'Memo'],
          data: [
            ['2025-01-02', '1234.50', '0', 'POS-101'],
            ['2025-01-03', '0', '1234.50', 'OUT'],
          ],
        ),
      ),
    );
    final data = await statementPdf(await doc.save());
    expect(data.deposits.single.amount, 123450);
    expect(data.skipped, 1);
  });

  testWidgets(
    'Finance navigation, payment confirmation, customer and day totals stay on the active branch',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> waitIO() async {
        for (int i = 0; i < 50; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 8)),
          );
          await tester.pump(const Duration(milliseconds: 30));
          if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();
      }

      Future<void> openTab(String title) async {
        await tester.tap(find.text(title).first);
        await tester.pump();
        await waitIO();
      }

      await withCashier(
        tester,
        () async {
          await openTab('Төлбөр');
          expect(find.textContaining('POS-101'), findsOneWidget);
          expect(find.textContaining('POS-102'), findsNothing);
          expect(find.textContaining('POS-103'), findsOneWidget);
          expect(find.text('Төлбөр бүртгэх'), findsOneWidget);
          await tester.tap(find.text('Төлбөр бүртгэх'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Баталгаажуулах'));
          await tester.pump();
          await waitIO();
          expect(find.text('Төлсөн · Энэ төхөөрөмж'), findsOneWidget);
          await openTab('Харилцагч');
          expect(find.textContaining('1 харилцагч'), findsOneWidget);
          expect(find.textContaining('Үлдэгдэл ₮0'), findsOneWidget);
          await openTab('Банк тулгах');
          expect(find.text('Хуулга оруулах'), findsOneWidget);
          await openTab('Өдөр хаах');
          expect(find.textContaining('1 төлөлт'), findsOneWidget);
          await openTab('Зарлага');
          await tester.tap(find.text('Хүргэгдсэн · Төлбөр'));
          await tester.pumpAndSettle();
          expect(find.text('Төлсөн (1)'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        orders: [
          sale('101'),
          {...sale('102'), 'branch_id': 'other'},
          {...sale('103'), 'destination_branch_id': 'other'},
        ],
      );
    },
  );
  testWidgets(
    'Payments separate fulfillment from confirmed debt, partial and unknown payments',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Finder metric(String group) =>
          find.byKey(ValueKey('payment-filter-$group'));
      void count(String group, int value) {
        expect(
          find.descendant(of: metric(group), matching: find.text('$value')),
          findsOneWidget,
        );
      }

      Future<void> choose(String group) async {
        await tester.tap(metric(group));
        await tester.pumpAndSettle();
      }

      await withCashier(
        tester,
        () async {
          await tester.tap(find.text('Төлбөр').first);
          for (var i = 0; i < 60 && metric('all').evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 40));
          }
          await tester.pumpAndSettle();
          count('all', 9);
          count('pending', 3);
          count('delivered', 4);
          count('voided', 2);
          count('unpaid', 2);
          count('paid', 1);
          count('unknown', 2);
          count('partial', 1);
          await choose('pending');
          expect(find.textContaining('POS-101'), findsOneWidget);
          expect(find.textContaining('POS-102'), findsOneWidget);
          expect(find.textContaining('POS-103'), findsOneWidget);
          expect(find.text('Төлбөр бүртгэх'), findsNothing);
          await choose('unpaid');
          expect(find.textContaining('POS-102'), findsOneWidget);
          expect(find.textContaining('POS-104'), findsOneWidget);
          expect(find.textContaining('POS-108'), findsNothing);
          expect(find.text('Төлбөр бүртгэх'), findsOneWidget);
          await choose('partial');
          expect(find.textContaining('POS-105'), findsOneWidget);
          await choose('voided');
          expect(find.textContaining('POS-107'), findsOneWidget);
          expect(find.textContaining('POS-108'), findsOneWidget);
          expect(find.text('Төлбөр бүртгэх'), findsNothing);
          await choose('all');
          await tester.enterText(find.byType(TextField).first, 'POS-109');
          await tester.pumpAndSettle();
          count('all', 1);
          count('unpaid', 0);
          expect(find.text('POS-109 · Dental Art'), findsOneWidget);
          expect(find.text('Төлбөр бүртгэх'), findsNothing);
          expect(tester.takeException(), isNull);
        },
        orders: [
          {
            ...sale('101'),
            'status_code': 'ORDER_STATUS_PENDING',
            'is_paid': true,
          },
          {
            ...sale('102'),
            'status_code': 'ORDER_STATUS_PROCESSING',
            'is_paid': false,
          },
          {...sale('103'), 'status_code': 'ORDER_STATUS_FAILED_DELIVERY'},
          {...sale('104'), 'is_paid': false},
          {...sale('105'), 'paid_amount': 100},
          sale('106'),
          {
            ...sale('107'),
            'status_code': 'ORDER_STATUS_CANCELLED',
            'is_paid': true,
          },
          {
            ...sale('108'),
            'status_code': 'ORDER_STATUS_RETURNED',
            'is_paid': false,
          },
          {...sale('109'), 'destination_branch_id': 'other', 'is_paid': false},
          {...sale('110'), 'branch_id': 'other', 'is_paid': false},
        ],
      );
    },
  );

  test('Manual bank receipts validate account and preserve branch, date and source', () async {
    final dir = await Directory.systemTemp.createTemp('oyudent-bank-');
    addTearDown(() => dir.delete(recursive: true));
    final register = PaymentRegister(dir, 'one', shared: true);
    await register.initialize();
    final row = sale('101');
    Future<RegisterSnapshot> record(
      String account, {
      String day = '2025-02-01',
    }) => register.record(
      row,
      revision: 0,
      day: day,
      amount: 123450,
      method: 'bank',
      bankName: 'Example',
      bankNumber: account,
    );
    for (final invalid in ['', '123', '000ABC000', 'MN12']) {
      await expectLater(record(invalid), throwsFormatException);
    }
    await expectLater(
      record('0012345678', day: '2024-12-31'),
      throwsFormatException,
    );
    await record('00 1234-5678');
    final book = await PaymentRegister(dir, 'two', shared: true).read();
    expect(book.accounts('b'), {'0012345678': 'Example'});
    expect(book.accounts('other'), isEmpty);
    expect(book.due(row), 0);
    expect(book.entries.single['day'], '2025-02-01');
    expect(book.entries.single.containsKey('bankKey'), isFalse);
    expect(validBankNumber('MN12 3456 7890 1234 5678'), isTrue);
    expect(
      (await register.reverse(
        book.entries.single,
        1,
        'Correction',
      )).accounts('b'),
      isEmpty,
    );
  });

  testWidgets(
    'Zarlaga grid offers manual payment, masks bank account and shows provenance',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> waitFor(String text) async {
        for (
          var i = 0;
          i < 60 && find.textContaining(text).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pumpAndSettle();
        expect(find.textContaining(text), findsWidgets);
      }

      await withCashier(tester, () async {
        await tester.tap(find.text('Зарлага').first);
        await waitFor('Төлсөн болгох');
        expect(find.text('Хүлээн авсан орлогыг харах'), findsNothing);
        expect(find.byType(Table), findsWidgets);
        await tester.tap(find.text('Төлсөн болгох').first);
        await waitFor('Төлсөн огноо');
        await tester.tap(find.text('Шилжүүлэг').last);
        await tester.pumpAndSettle();
        final button = find.widgetWithText(FilledButton, 'Баталгаажуулах');
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        await tester.enterText(
          find.byKey(const ValueKey('bank-name')),
          'Example',
        );
        await tester.enterText(
          find.byKey(const ValueKey('bank-number')),
          '0012345678',
        );
        await tester.pumpAndSettle();
        await tester.tap(button);
        await waitFor('Гараар · Автоматаар тулгаагүй');
        expect(find.textContaining('•••• 5678'), findsWidgets);
        expect(find.textContaining('0012345678'), findsNothing);
        expect(find.text('Төлсөн болгох'), findsNothing);
        expect(tester.takeException(), isNull);
      }, orders: [sale('101')]);
    },
  );
}
