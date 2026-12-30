import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loans.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'Regular payments recalculate the last month, survive save and allow manual edits',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1190, 780);
      addTearDown(tester.view.reset);

      Finder field(String name) => find.byKey(ValueKey(name));
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> type(String name, String value) async {
        await tester.ensureVisible(field(name));
        await tester.enterText(field(name), value);
        await tester.pumpAndSettle();
      }

      const monthly = 'Сар бүр төлөх дүн (₮)';
      await withCashier(tester, () async {
        await tap(find.text('Зээл').first);
        await tap(find.text('Шинэ зээл'));
        await type('Гэрээний дугаар', 'R-01');
        await type('Зээлдэгчийн нэр', 'Sample');
        await type('Нийт үнэ (₮)', '1350000');
        await tap(find.text('12 сар').first);
        await tap(field('loan-mode-regular'));
        await type(monthly, '100000');
        expect(find.textContaining('₮250,000'), findsOneWidget);
        await type('Урьдчилгаа (₮)', '100000');
        expect(find.textContaining('₮150,000'), findsOneWidget);

        await type(monthly, '120000');
        await tap(find.text('Хуваарь хянах'));
        expect(find.text('Баталж бүртгэх'), findsNothing);
        expect(field(monthly), findsOneWidget);
        await type(monthly, '100000');
        await tap(find.text('Хуваарь хянах'));
        expect(find.text('₮100,000'), findsNWidgets(11));
        expect(find.text('₮150,000'), findsOneWidget);
        await tap(find.text('Ноорог хадгалах'));
        await tap(find.text('Sample №R-01'));
        final editor = tester.widget<EditableText>(
          find.descendant(
            of: field(monthly),
            matching: find.byType(EditableText),
          ),
        );
        expect(loanMinorUnits(editor.controller.text), 100000 * 100);
        expect(find.textContaining('₮150,000'), findsOneWidget);

        await tap(find.text('Хуваарь хянах'));
        await tap(find.text('Хуваарь засах'));
        await type('loan-payment-0', '90000');
        await type('loan-payment-11', '160000');
        await tap(find.text('Хуваарь хянах'));
        expect(find.text('₮90,000'), findsOneWidget);
        expect(find.text('₮100,000'), findsNWidgets(10));
        expect(find.text('₮160,000'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );
}
