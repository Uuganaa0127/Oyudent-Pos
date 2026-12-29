import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loans.dart';

void main() {
  final today = loanToday();
  LoanBook sample({int? payment}) => LoanBook(
    [
      Loan('Sample №1.docx', [
        Installment(
          today.subtract(const Duration(days: 1)),
          100000,
          received: payment,
        ),
        Installment(today, 150000, received: 50000),
        Installment(today, 90000),
      ]),
    ],
    review: [
      ['Held', '№2', 'Евро', 'EUR', 1, 500, 'Check'],
    ],
    excluded: [
      ['Held', 1, '2026-01-01', 'EUR', 500, 'Евро'],
    ],
  );

  test('Re-import retains local receipts and exact client links, reports conflicts', () {
    final current = sample(payment: 0);
    current.loans.single.companyId = 'buyer';
    final fresh = sample();
    expect(fresh.reconcile(current).kept, 1);
    expect(fresh.forCompany('buyer').single.overdue(today), 100000);
    expect(fresh.week(today), 190000);
    expect(fresh.loans.single.next(today)!.amount, 190000);
    expect(fresh.loans.single.scheduled(today), 240000);
    final different = sample(payment: 10);
    expect(different.reconcile(current).conflicts, 1);
    expect(different.loans.single.rows.first.received, 10);
    final changed = LoanBook([
      Loan('Sample №1.docx', [Installment(today, 1000)]),
    ]);
    expect(changed.reconcile(current).replaced, 1);
    expect(changed.forCompany('buyer'), isEmpty);
  });

  test('Only active rows enter totals, blanks remain unverified, invalid receipts rejected', () {
    final book = LoanBook.restore(jsonEncode(sample()));
    expect(book.rowCount, 3);
    expect(book.loans.single.unverified(today), 1);
    expect(book.loans.single.overdue(today), 0);
    expect(book.heldCount, 1);
    expect(book.review.single.last, 'Check');
    expect(
      () => book.loans.single.rows.first.recordPayment(100001, today, today),
      throwsFormatException,
    );
  });

  test('Suggest unique customer names without assigning links', () {
    final book = sample();
    expect(
      suggestLoanCompanies(book, {'a': 'Sample ХХК', 'b': 'sample'}),
      isEmpty,
    );
    expect(
      suggestLoanCompanies(book, {
        'a': 'Sample ХХК',
        'b': 'Sample clinic',
      })[book.loans.single],
      'a',
    );
    expect(book.loans.single.companyId, isNull);
  });
  testWidgets(
    'Link a company, reconcile the local schedule and restore on checkout for this account only',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 980);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final dir = Directory.systemTemp.createTempSync('pos-tracker-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final key = base64Url.encode(utf8.encode(jsonEncode(['one'])));
      final ledger = File('${dir.path}/loan-tracker/$key.json');
      ledger.parent.createSync(recursive: true);
      ledger.writeAsStringSync(jsonEncode(sample()));
      Installment firstRow() =>
          LoanBook.restore(ledger.readAsStringSync()).loans.single.rows.first;
      Future<void> tap(String label) async {
        final item = find.text(label).first;
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> login(String account, {LoanAccess? access}) async {
        await tester.pumpWidget(
          MaterialApp(
            home: PosShell(
              key: ValueKey(account),
              accountId: account,
              loanAccess: access,
              initialToken: 'fixture',
              draftDirectory: dir,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await login('one');
          await tap('Зээл');
          expect(find.text('Sample №1'), findsOneWidget);
          await tap('Sample №1');
          await tap('Байгууллагатай холбох');
          await tap('Customer');
          final edit = find.byIcon(Icons.edit_outlined).first;
          await tester.ensureVisible(edit);
          await tester.pumpAndSettle();
          await tester.tap(edit);
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextFormField), '700');
          await tester.pumpAndSettle();
          await tap('Хадгалах');
          expect(firstRow().received, 70000);
          expect(firstRow().paidDate, today);
          final restored = LoanBook.restore(ledger.readAsStringSync());
          expect(restored.forCompany('c').single.overdue(today), 30000);
          expect(find.textContaining('1 хоног хэтэрсэн'), findsOneWidget);
          final check = find.byType(Checkbox).first;
          await tester.ensureVisible(check);
          await tester.pumpAndSettle();
          await tester.tap(check);
          await tester.pumpAndSettle();
          await tap('Хадгалах');
          expect(firstRow().open, 0);
          expect(firstRow().paidDate, today);
          await tester.ensureVisible(edit);
          await tester.tap(edit);
          await tester.pumpAndSettle();
          await tap('Төлөөгүй (0 ₮)');
          await tap('Хадгалах');
          expect(firstRow().received, 0);
          expect(firstRow().paidDate, isNull);
          await tester.ensureVisible(edit);
          await tester.tap(edit);
          await tester.pumpAndSettle();
          await tap('Баталгаажаагүй');
          await tap('Хадгалах');
          expect(firstRow().received, isNull);
          expect(firstRow().paidDate, isNull);
          await login('other');
          await tap('Зээл');
          expect(find.text('Sample №1'), findsNothing);
          await login('one', access: LoanAccess({'roleCode': 'SUPER_ADMIN'}));
          expect(find.textContaining('Зээл (1)'), findsOneWidget);
          await tester.tap(find.textContaining('Зээл (1)'));
          await tester.pumpAndSettle();
          expect(find.text('Серверийн гэрээ'), findsOneWidget);
          expect(find.text('Sample №1'), findsOneWidget);
        },
        () => MockClient((request) async {
          final path = request.url.path;
          final data = path.endsWith('/company/ref')
              ? [
                  {'id': 'c', 'name': 'Customer'},
                ]
              : path.endsWith('/branch/ref')
              ? [
                  {'id': 'b', 'name': 'Branch'},
                ]
              : [];
          return http.Response(jsonEncode({'data': data}), 200);
        }),
      );
    },
  );
}
