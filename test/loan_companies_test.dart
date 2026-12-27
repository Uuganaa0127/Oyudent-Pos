import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loans.dart';

void main() {
  testWidgets(
    'Company balances combine schedules, separate unknown receipts and drill down on compact screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 920);
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-company-loans-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final key = base64Url.encode(utf8.encode(jsonEncode(['fixture'])));
      final file = File('${dir.path}/loan-tracker/$key.json');
      final today = loanToday();
      final before = today.subtract(const Duration(days: 3));
      final after = today.add(const Duration(days: 10));
      final book = LoanBook([
        Loan('First №101', [
          Installment(before, 10000, received: 2000),
          Installment(today, 2400, received: 400),
          Installment(after, 5000),
        ])..companyId = 'a',
        Loan('Second №102', [
          Installment(before, 7000),
          Installment(today, 8000),
        ])..companyId = 'a',
        Loan('Third №103', [Installment(before, 3000, received: 3000)])
          ..companyId = 'b',
        Loan('Walk-in №104', [Installment(before, 1500)]),
      ]);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(book));
      Finder byKey(String key) => find.byKey(ValueKey(key));
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'fixture',
                reportClock: () => DateTime.utc(2026, 12, 27, 1),
                draftDirectory: dir,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tap(find.text('Зээл'));
          await tap(byKey('loan-companies'));
          final company = byKey('loan-company-a');
          Finder detail(String value) =>
              find.descendant(of: company, matching: find.text(value));
          expect(detail('Dental A'), findsOneWidget);
          expect(detail('₮300'), findsOneWidget);
          expect(detail('₮80'), findsOneWidget);
          expect(detail('₮70'), findsOneWidget);
          expect(detail('₮150'), findsOneWidget);
          expect(
            detail('Дараагийн төлөлт\n${loanDate(today)}  ₮100'),
            findsOneWidget,
          );
          await tap(byKey('loan-company-filter-overdue'));
          expect(find.text('Хэтэрсэн ₮80'), findsOneWidget);
          expect(find.text('1 байгууллага · 2 гэрээ'), findsOneWidget);
          await tap(byKey('loan-company-filter-settled'));
          expect(byKey('loan-company-b'), findsOneWidget);
          expect(company, findsNothing);
          await tap(byKey('loan-company-filter-unlinked'));
          expect(find.text('Байгууллагатай холбоогүй'), findsOneWidget);
          await tap(byKey('loan-company-filter-review'));
          await tester.enterText(byKey('loan-company-search'), '№102');
          await tester.pumpAndSettle();
          expect(detail('₮300'), findsOneWidget);
          expect(find.text('Байгууллагатай холбоогүй'), findsNothing);
          tester.view.physicalSize = const Size(760, 780);
          await tester.pumpAndSettle();
          expect(detail('₮80'), findsOneWidget);
          tester.view.physicalSize = const Size(1440, 1150);
          await tester.pumpAndSettle();
          await tap(company);
          expect(find.text('First №101'), findsOneWidget);
          expect(find.text('Second №102'), findsOneWidget);
          expect(find.text('Walk-in №104'), findsNothing);
          expect(find.text('Third №103'), findsNothing);
          expect(LoanBook.restore(file.readAsStringSync()).loans.length, 4);
        },
        () => MockClient((r) async {
          final data = r.url.path.endsWith('/company/ref')
              ? [
                  {'id': 'a', 'name': 'Dental A'},
                  {'id': 'b', 'name': 'Dental B'},
                ]
              : r.url.path.endsWith('/branch/ref')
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
