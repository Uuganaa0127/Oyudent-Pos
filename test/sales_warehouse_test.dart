import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/sales_warehouse.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets('Oyudent scan uses the Oimon line for the same barcode', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1260, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await withCashier(
      tester,
      () async {
        expect(find.textContaining('Oimon'), findsWidgets);
        expect(find.text('Composite'), findsNothing);
        expect(find.text('Oimon item'), findsOneWidget);
        final search = find.widgetWithText(
          TextField,
          'Барааны нэр, код эсвэл баркод',
        );
        await tester.enterText(search, '10001001');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('1 ш'), findsWidgets);
        await tester.pump(const Duration(seconds: 2));
      },
      branchName: 'Оюудент ХХК',
      extraStock: [
        {
          'product_id': 'other',
          'product_name': 'Oimon item',
          'variant_id': 'alt',
          'warehouse_id': 'alt',
          'warehouse_name': 'Оймон',
          'branch_id': 'b',
          'barcode': '10001001',
          'unit_price': 1,
          'quantity': 88,
        },
      ],
    );
  });
  test('Use the selling branch, irrespective of buyer and parent label', () {
    for (final b in ['Centech LLC', 'Сэнтех ХХК', 'Сентек']) {
      expect(
        SalesWarehouse.forBranch({'name': b, 'company_name': 'Oyudent'}),
        SalesWarehouse.riverGarden,
      );
    }
    for (final b in ['OYUDENT', 'OyuDent LLC', 'Оюудент ХХК']) {
      expect(SalesWarehouse.forBranch({'name': b}), SalesWarehouse.oimon);
    }
    expect(SalesWarehouse.forBranch({'name': 'Other'}), isNull);
  });
  test('Oimon selection respects the branch, named IDs, unknown labels and contradictory locations', () async {
    final response = await SalesWarehouse.oimon.select(
      'o',
      [
        {
          'branch_id': 'o',
          'warehouse_id': 'w1',
          'warehouse_name': 'Оймон агуулах',
        },
        {
          'branch_id': 'o',
          'warehouse_id': 'w2',
          'warehouse_name': 'River Garden',
        },
        {'branch_id': 'c', 'warehouse_id': 'w3', 'warehouse_name': 'OIMON'},
        {'branch_id': 'o', 'warehouse_id': 'w1'},
        {'branch_id': 'o', 'warehouse_id': 'w4'},
        {'branch_id': 'o', 'warehouse_id': 'w5'},
        {'branch_id': 'o', 'warehouse_id': 'w6', 'warehouse_name': 'Oimon'},
        {
          'branch_id': 'o',
          'warehouse_id': 'w6',
          'warehouse_name': 'River Garden',
        },
      ],
      () async => [
        {'branch_id': 'o', 'id': 'w4', 'name': 'Oimon'},
        {'branch_id': 'c', 'id': 'w5', 'name': 'Oimon'},
      ],
    );
    expect(response.map((r) => r['warehouse_id']), ['w1', 'w1', 'w4']);
    expect(response.last['warehouse_name'], 'Oimon');
    expect(
      await SalesWarehouse.riverGarden.select('b', [
        {'warehouse_id': 'wrong', 'warehouse_name': 'Oimon'},
      ], () async => []),
      isEmpty,
    );
    expect(SalesWarehouse.riverGarden.matches('Ривер гарден'), true);
    expect(SalesWarehouse.riverGarden.matches('River-Garden'), true);
  });
  testWidgets(
    'Register excludes a different warehouse even when its barcode and branch match',
    (tester) async {
      tester.view.physicalSize = const Size(1260, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await withCashier(
        tester,
        () async {
          expect(find.textContaining('River Garden'), findsWidgets);
          expect(find.text('Wrong warehouse'), findsNothing);
          expect(find.text('Composite'), findsOneWidget);
          final search = find.widgetWithText(
            TextField,
            'Барааны нэр, код эсвэл баркод',
          );
          await tester.enterText(search, '10001001');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('1 ш'), findsWidgets);
          await tester.pump(const Duration(seconds: 2));
        },
        extraStock: [
          {
            'product_id': 'other',
            'product_name': 'Wrong warehouse',
            'variant_id': 'alt',
            'warehouse_id': 'alt',
            'warehouse_name': 'Оймон',
            'branch_id': 'b',
            'barcode': '10001001',
            'unit_price': 1,
            'quantity': 88,
          },
        ],
      );
    },
  );
}
