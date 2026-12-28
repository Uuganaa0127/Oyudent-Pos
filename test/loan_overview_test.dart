import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:oyudent_pos/services/loan_overview.dart';
import 'package:oyudent_pos/services/loans.dart';

import 'cashier_fixture.dart';

void main() {
  test('Every minor unit is counted once, including overdue partials, zero and unknown payments', () {
    final day = DateTime.utc(2026, 12, 28);
    final loans = [
      Loan('A', [
        Installment(DateTime.utc(2026, 10, 1), 10000, received: 2400),
        Installment(DateTime.utc(2026, 11, 1), 2500, received: 0),
        Installment(DateTime.utc(2026, 12, 1), 3000),
        Installment(day, 4000),
        Installment(DateTime.utc(2027, 1, 1), 3567, received: 2000),
        Installment(DateTime.utc(2027, 1, 6), 10000),
      ]),
      Loan('B', [Installment(day, 6000, received: 6000)]),
    ];
    final data = LoanOverview(loans, day);
    expect(data.total.amounts, [10400, 11667, 14000, 3000]);
    expect(data.total.total, loans.first.total + loans.last.total);
    expect(
      data.months.values.fold<int>(0, (s, v) => s + v.total),
      data.total.total,
    );
    expect(data.months[DateTime.utc(2027, 1)]!.unpaid, 1567);
    expect(data.total.overdue, 10100);
    expect(data.week, 5567);
    expect(data.settled, 1);
    expect(data.total.checks, 1);
    expect(data.dateIssues, 0);
    expect(LoanOverview([], day).total.total, 0);
  });

  testWidgets(
    'Offline cashier opens local contracts and remembers the saved AI preference',
    (tester) async {
      tester.view.physicalSize = const Size(1180, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await withCashier(
        tester,
        () async {
          Future<void> tap(Finder f) async {
            await tester.tap(f.first);
            await tester.pumpAndSettle();
          }

          final loans = find.text('Зээл');
          final toggle = find.byKey(const ValueKey('local-loan-ai'));
          await tap(loans);
          expect(find.text('Зээлийн гэрээ'), findsOneWidget);
          expect(find.textContaining('Excel'), findsNothing);
          expect(find.text('Төлөх сараар'), findsOneWidget);
          expect(tester.widget<Switch>(toggle).value, isFalse);
          await tap(toggle);
          expect(tester.widget<Switch>(toggle).value, isTrue);
          await tap(find.text('Борлуулалт'));
          await tap(loans);
          expect(tester.widget<Switch>(toggle).value, isTrue);
          await tap(toggle);
          expect(tester.widget<Switch>(toggle).value, isFalse);
          expect(find.textContaining('AI асаалттай'), findsNothing);
          expect(tester.takeException(), isNull);
        },
        prepare: (dir) {
          final key = base64Url.encode(utf8.encode(jsonEncode(['cashier'])));
          File('${dir.path}/loan-settings/$key.json')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('{"localAi":false}');
        },
      );
    },
  );
}
