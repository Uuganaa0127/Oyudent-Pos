import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'compact cashier can edit gross price then switch invoice tax mode',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 768);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await withCashier(tester, () async {
        final search = find.widgetWithText(
          TextField,
          'Барааны нэр, код эсвэл баркод',
        );
        await tester.enterText(search, '10001001');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('НӨАТ-тай ₮'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'НӨАТ-тай нэгж үнэ (₮)'),
          '1100',
        );
        await tester.tap(find.text('Хэрэглэх'));
        await tester.pumpAndSettle();
        expect(find.text('НӨАТ-тай ₮1 100'), findsOneWidget);
        await tester.ensureVisible(find.text('НӨАТ-гүй'));
        await tester.tap(find.text('НӨАТ-гүй'));
        await tester.pumpAndSettle();
        expect(find.text('НӨАТ-гүй ₮1 000'), findsOneWidget);
        expect(find.text('Баримт шалгах').hitTestable(), findsOneWidget);
      });
    },
  );
}
