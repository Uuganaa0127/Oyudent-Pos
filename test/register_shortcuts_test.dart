import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets('Sign-in fits a small window and a desktop', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final size in [const Size(360, 600), const Size(1280, 720)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(const OyudentPosApp());
      await tester.pumpAndSettle();
      expect(find.text('Кассанд нэвтрэх'), findsOneWidget);
      expect(find.text('Нэвтрэх').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Cashier shortcuts keep the cart and only open a preview', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await withCashier(tester, () async {
      final search = find.widgetWithText(
        TextField,
        'Барааны нэр, код эсвэл баркод',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
      await tester.tap(find.text('Composite'));
      await tester.pumpAndSettle();
      expect(find.text('1 ш'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.f4);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Customer'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // The invoice number is painted into the receipt bitmap. Verify the
      // checkout dialog and its buyer label rather than searching the bitmap.
      expect(find.text('Баримтын ноорог'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp(r'Худалдан авагч: Customer\nУтас: 99000001'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Сагс руу буцах'));
      await tester.pumpAndSettle();
      expect(find.text('1 ш'), findsOneWidget);
      await tester.tap(find.text('НӨАТ-гүй'));
      await tester.pumpAndSettle();
      expect(find.text('Тооцооны хуудас'), findsOneWidget);
      expect(find.text('Нэхэмжлэх'), findsNothing);
      expect(find.text('Төлбөрийн баримт'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Тооцооны хуудас'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          RegExp(
            r'^Тооцооны хуудас № [^\n]+\nОгноо: [^\n]+\nХудалдан авагч: Customer\nУтас: 99000001$',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Сагс руу буцах'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('НӨАТ-тай'));
      await tester.pumpAndSettle();
      expect(find.text('Нэхэмжлэх'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
