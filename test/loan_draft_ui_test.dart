import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'Cashier edits, reviews and confirms a local draft without posting an order',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1190, 780);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Future<void> tap(String label) async {
        final item = find.text(label).first;
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> type(String label, String value) async {
        final field = find.byKey(ValueKey(label));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
      }

      // The mock rejects every POST, including any loan or invoice update.
      await withCashier(tester, () async {
        await tap('Зээл');
        expect(find.text('Гэрээ шалгах'), findsOneWidget);
        await tap('Шинэ зээл');
        await type('Гэрээний дугаар', 'D-01');
        await type('Зээлдэгчийн нэр', 'Sample');
        await type('Нийт үнэ (₮)', '1234');
        await type('Урьдчилгаа (₮)', '34');
        await tap('4 сар');
        await tap('Ноорог хадгалах');
        expect(find.text('Зээлийн ноорог (1)'), findsOneWidget);
        expect(find.text('Нийт гэрээ'), findsNothing);
        expect(find.text('Excel татах'), findsNothing);
        await tap('Sample №D-01');
        await type('Зээлдэгчийн нэр', 'Edited');
        await tap('Хуваарь хянах');
        expect(find.text('₮300'), findsNWidgets(4));
        expect(find.text('Ноорог хэвлэх'), findsOneWidget);
        await tester.ensureVisible(find.text('Ноорог хэвлэх'));
        await tester.tap(find.text('Ноорог хэвлэх'));
        for (var i = 0; i < 120 && find.byType(Image).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Зээлийн гэрээ · Ноорог'), findsOneWidget);
        expect(find.text('PDF хадгалах'), findsOneWidget);
        expect(find.byType(Image), findsWidgets);
        await tap('Хаах');
        await tap('Хуваарь засах');
        await type('loan-payment-0', '200.01');
        await tap('Хуваарь хянах');
        expect(
          find.textContaining('гэрээний нөхцөлтэй тохирохгүй'),
          findsOneWidget,
        );
        await type('loan-payment-1', '399.99');
        await tap('Хуваарь хянах');
        expect(find.text('₮200.01'), findsOneWidget);
        expect(find.text('₮399.99'), findsOneWidget);
        await tap('Засах');
        await tap('Ноорог хадгалах');
        expect(find.text('Edited №D-01'), findsOneWidget);
        await tap('Edited №D-01');
        await tap('Хуваарь хянах');
        expect(find.text('₮399.99'), findsOneWidget);
        await tap('Баталж бүртгэх');
        expect(find.text('Нийт гэрээ'), findsOneWidget);
        expect(find.textContaining('Excel'), findsNothing);
        expect(find.text('Зээлийн ноорог (1)'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('Edited №D-01'),
          180,
          scrollable: find
              .descendant(
                of: find.byType(ListView).last,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.text('Edited №D-01'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );
}
