import 'package:flutter/services.dart';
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
  testWidgets('Tab, back-to-back Enter, multiple lots, cancel and retry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1366, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await withCashier(
      tester,
      () async {
        final field = find.widgetWithText(
          TextField,
          'Барааны нэр, код эсвэл баркод',
        );
        await tester.enterText(field, '00123');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(find.text('1 ш'), findsWidgets);
        for (var i = 0; i < 2; i++) {
          await tester.enterText(field, '00123');
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        await tester.pumpAndSettle();
        expect(find.text('3 ш'), findsWidgets);
        for (final cancel in [true, false]) {
          await tester.enterText(field, '10001001');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.text('Баркодын бараа сонгох'), findsOneWidget);
          await tester.tap(
            cancel ? find.text('Болих') : find.textContaining('LOT-B').last,
          );
          await tester.pumpAndSettle();
          expect(find.text(cancel ? '3 ш' : '4 ш'), findsWidgets);
          expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
        }
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeException(), isNull);
      },
      extraStock: [
        for (final code in ['00123', '10001001'])
          {
            'product_id': code,
            'product_name': 'Extra $code',
            'bar_code': code,
            'lot_number': 'LOT-B',
            'variant_id': code,
            'warehouse_id': 'w',
            'branch_id': 'b',
            'unit_price': 100,
            'quantity': '4.000',
          },
      ],
    );
  });
}
