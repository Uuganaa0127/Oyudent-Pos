import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';

import 'cashier_fixture.dart';

void main() {
  for (final width in [1024.0, 1366.0]) {
    testWidgets('POS only shows sales, invoices and loans at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 840);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await withCashier(tester, () async {
        Future<void> navigate(String label) async {
          if (width < 1060) {
            await tester.tap(find.byIcon(Icons.menu));
            await tester.pumpAndSettle();
          }
          final nav = find
              .ancestor(
                of: find.text('ҮНДСЭН ЦЭС'),
                matching: find.byType(Column),
              )
              .first;
          Finder item(String text) =>
              find.descendant(of: nav, matching: find.text(text));
          for (final warehouse in ['Орлого', 'Бараа', 'Туслах утга']) {
            expect(item(warehouse), findsNothing);
          }
          for (final pos in ['Борлуулалт', 'Зарлага', 'Зээл']) {
            expect(item(pos), findsOneWidget);
          }
          await tester.tap(item(label));
          await tester.pumpAndSettle();
        }

        await navigate('Зарлага');
        expect(find.byType(ZarlagaInvoicePage), findsOneWidget);
        await navigate('Зээл');
        expect(find.text('Зээлийн гэрээ'), findsOneWidget);
        expect(find.text('Excel оруулах'), findsNothing);
        await navigate('Борлуулалт');
        expect(
          find.widgetWithText(TextField, 'Барааны нэр, код эсвэл баркод'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets(
    'Failed stock loads cannot show sample inventory or submit orders',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 840);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await withCashier(tester, () async {
        expect(
          find.text('Салбарын бараа ачаалагдаагүй байна.'),
          findsOneWidget,
        );
        expect(find.text('0 бараа'), findsOneWidget);
        final submit = find.widgetWithText(FilledButton, 'Баримт шалгах');
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      }, stockUnavailable: true);
    },
  );
}
