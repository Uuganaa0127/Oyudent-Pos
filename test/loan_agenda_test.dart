import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loans.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'Today starts with open amounts only and a confirmed payment refreshes the agenda',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1180, 800);
      addTearDown(tester.view.reset);
      final today = loanToday();
      final ledger = LoanBook([
        Loan('Paid №1', [Installment(today, 59000, received: 59000)]),
        Loan('Partial №2', [
          Installment(today, 60000, received: 10000),
          Installment(today.add(const Duration(days: 1)), 10000),
        ]),
        Loan('Tomorrow №3', [
          Installment(today.add(const Duration(days: 1)), 20000),
        ]),
        Loan('Unknown №4', [
          Installment(today.subtract(const Duration(days: 1)), 40000),
        ]),
      ]);
      late File saved;
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Finder key(String key) => find.byKey(ValueKey(key));
      await withCashier(
        tester,
        () async {
          await tap(find.text('Зээл').first);
          expect(key('loan-agenda'), findsOneWidget);
          expect(tester.widget<Text>(key('loan-due-total')).data, '₮500');
          expect(find.text('Paid №1'), findsNothing);
          expect(find.text('Unknown №4'), findsNothing);
          expect(find.text('Тулгах мөр'), findsOneWidget);
          expect(find.text('Хэтэрсэн дүн'), findsNothing);
          expect(
            tester.getTopLeft(find.text('Partial №2')).dy,
            lessThan(tester.getTopLeft(find.text('Tomorrow №3')).dy),
          );
          expect(find.text('₮600'), findsOneWidget);
          await tap(key('loan-due-payment-Partial №2'));
          await tap(find.text('Болих'));
          expect(tester.widget<Text>(key('loan-due-total')).data, '₮500');
          await tap(key('loan-due-payment-Partial №2'));
          await tap(find.text('Бүтэн төлсөн'));
          await tap(find.text('Хадгалах'));
          expect(
            LoanBook.restore(saved.readAsStringSync()).loans[1].recordedBalance,
            10000,
          );
          expect(find.text('Өнөөдөр төлөх гэрээ алга'), findsOneWidget);
          expect(find.text('Tomorrow №3'), findsOneWidget);
          expect(key('loan-due-payment-Partial №2'), findsNothing);
          expect(tester.takeException(), isNull);
        },
        prepare: (dir) {
          final file = base64Url.encode(utf8.encode(jsonEncode(['cashier'])));
          saved = File('${dir.path}/loan-tracker/$file.json')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(jsonEncode(ledger));
        },
      );
    },
  );
}
