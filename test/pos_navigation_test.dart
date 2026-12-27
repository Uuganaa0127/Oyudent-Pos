import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';

import 'cashier_fixture.dart';

void main() {
  for (final (branch, location, wrongLocation) in [
    ('Centech', 'River Garden', 'Oimon'),
    ('Oyudent', 'Oimon', 'River Garden'),
  ]) {
    testWidgets('Returned sales in $branch search only $location stock', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 920);
      addTearDown(tester.view.reset);
      await withCashier(
        tester,
        () async {
          await tester.tap(find.text('Зарлага').first);
          await tester.pumpAndSettle();
          // The order tile stays busy behind the editor until it closes.
          Future<void> animateDialog() async {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
          }

          await tester.tap(find.text('Буцаагдсан захиалгыг засах'));
          await animateDialog();
          await tester.tap(find.text('Бараа нэмэх'));
          await animateDialog();
          expect(find.text('Захиалгад бараа нэмэх'), findsOneWidget);
          expect(find.text('Sale material'), findsOneWidget);
          expect(find.text('Wrong stock'), findsNothing);
          expect(find.text('Other branch'), findsNothing);
          await tester.enterText(
            find.widgetWithText(
              TextField,
              'Барааны нэр, лавлах дугаар, хэмжээ эсвэл өнгө',
            ),
            'SKU-X99',
          );
          await animateDialog();
          expect(find.text('Sale material'), findsOneWidget);
          expect(find.text('Composite'), findsNothing);
          await tester.tap(find.text('Sale material'));
          await animateDialog();
          expect(find.text('Захиалгад бараа нэмэх'), findsNothing);
          expect(tester.takeException(), isNull);
        },
        branchName: branch,
        orders: [
          {
            'id': '101',
            'branch_id': 'b',
            'company_id': 'customer',
            'invoice_number': 'sale-101',
            'status_code': 'ORDER_STATUS_RETURNED',
            'total': 0,
            'tax': 0,
            'is_vat': false,
            'items': [],
          },
        ],
        extraStock: [
          for (final allowed in [true, false])
            {
              'product_id': allowed ? 'p3' : 'p4',
              'product_name': allowed ? 'Sale material' : 'Wrong stock',
              'variant_id': 'v3',
              'warehouse_id': allowed ? 'a1' : 'a2',
              'warehouse_name': allowed ? location : wrongLocation,
              'branch_id': 'b',
              'quantity': 3,
              'unit_price': 200,
              'variants': [
                {'sku': 'SKU-X99'},
              ],
            },
        ],
      );
    });
  }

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
