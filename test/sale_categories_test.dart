import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'Category totals count product cards and preserve barcode search',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await withCashier(
        tester,
        () async {
          expect(find.text('3 бараа'), findsOneWidget);
          await tester.tap(find.byTooltip('Ангилал сонгох'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Ангилалгүй'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Composite'), findsOneWidget);
          expect(find.text('Bond'), findsNothing);
          await tester.tap(find.text('Ангилалгүй'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Цемент').first);
          await tester.pumpAndSettle();
          expect(find.text('1 бараа'), findsOneWidget);
          expect(find.text('Bond'), findsOneWidget);
          expect(find.text('Composite'), findsNothing);
          final search = find.widgetWithText(
            TextField,
            'Барааны нэр, код эсвэл баркод',
          );
          await tester.enterText(search, '10001001');
          await tester.pumpAndSettle();
          expect(find.text('0 бараа'), findsOneWidget);
          await tester.tap(find.text('Цемент').first);
          await tester.pumpAndSettle();
          expect(find.text('1 бараа'), findsOneWidget);
          expect(find.text('Composite'), findsOneWidget);
          expect(find.text('Bond'), findsNothing);
          expect(tester.takeException(), isNull);
        },
        extraStock: [
          for (final variant in ['b1', 'b2', 's1'])
            {
              'product_id': variant[0],
              'variant_id': variant,
              'product_name': variant == 's1' ? 'Scaler' : 'Bond',
              'category_code': variant == 's1' ? 'tools' : 'cement',
              'category_name': variant == 's1' ? 'Багаж' : 'Цемент',
              'warehouse_id': 'w',
              'branch_id': 'b',
              'unit_price': 200,
              'quantity': 4,
            },
        ],
      );
    },
  );

  testWidgets(
    'Cashiers can find an off-screen category by code and clear it on a narrow register',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(810, 860);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const end = 'Урт нэртэй шүдний эмчилгээний туслах материал';
      await withCashier(
        tester,
        () async {
          await tester.tap(find.byTooltip('Ангилал сонгох'));
          await tester.pumpAndSettle();
          final search = find.widgetWithText(
            TextField,
            'Ангиллын нэр эсвэл код',
          );
          await tester.enterText(search, 'missing');
          await tester.pumpAndSettle();
          expect(find.text('Ангилал олдсонгүй'), findsOneWidget);
          await tester.enterText(search, 'cat-18');
          await tester.pumpAndSettle();
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('Item 18'), findsOneWidget);
          expect(find.text('1 бараа'), findsOneWidget);
          await tester.tap(find.text(end).first);
          await tester.pumpAndSettle();
          expect(find.text('20 бараа'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        extraStock: [
          for (int i = 0; i < 19; i++)
            {
              'product_id': 'item-$i',
              'variant_id': 'variant-$i',
              'product_name': 'Item $i',
              'category_code': 'CAT-$i',
              'category_name': i == 18 ? end : 'Group $i',
              'warehouse_id': 'w',
              'branch_id': 'b',
              'unit_price': 200,
              'quantity': 4,
            },
        ],
      );
    },
  );
}
