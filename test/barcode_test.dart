import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'keyboard scanner adds one unit per exact scan and caps at branch stock',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1550, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await withCashier(tester, () async {
        expect(find.text('Composite'), findsOneWidget);
        expect(find.text('Other branch'), findsNothing);
        final field = find.widgetWithText(
          TextField,
          'Барааны нэр, код эсвэл баркод',
        );
        Future<void> scan(String text) async {
          await tester.enterText(field, text);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }

        await scan('0010001001');
        expect(find.textContaining('Баркод олдсонгүй:'), findsOneWidget);
        for (var i = 0; i < 4; i++) {
          await scan('10001001');
        }
        expect(find.text('4 ш'), findsOneWidget);
        expect(find.textContaining('Сагсанд 4 ш'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        expect(find.textContaining('Сагсанд 4 ш'), findsNothing);
        await scan('10001001');
        expect(find.text('4 ш'), findsOneWidget);
      });
    },
  );
}
