import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loans.dart';

import 'cashier_fixture.dart';

void main() {
  LoanDraft draft(List<LoanProduct> products) => LoanDraft(
    id: 'test',
    contractNumber: 'S-12',
    borrower: 'Clinic',
    agreementDate: DateTime.utc(2026, 1, 1),
    firstDue: DateTime.utc(2026, 2, 1),
    months: 3,
    total: 120000,
    products: products,
  );

  test(
    'Stock serials retain leading zeros and never use a lot or a barcode',
    () {
      expect(
        loanStockSerials({
          'serial_number': '000012',
          'serials': [
            {'serialNumber': '000012'},
            {'number': 'U-92'},
            'U-93',
          ],
        }),
        ['000012', 'U-92', 'U-93'],
      );
      expect(loanStockSerials({'serialNo': '007,099'}), ['007', '099']);
      expect(
        loanStockSerials({
          'variant_id': 'A',
          'warehouse_id': '1',
          'variants': [
            {'id': 'A', 'warehouse_id': '1', 'serial': 'U1'},
            {'id': 'A', 'warehouse_id': '2', 'serial': 'U2'},
            {'id': 'B', 'warehouse_id': '1', 'serial': 'U3'},
          ],
        }),
        ['U1'],
      );
      expect(
        loanStockSerials({'lot_number': 'L1', 'barcode': '01234', 'sku': 'S1'}),
        isEmpty,
      );
    },
  );

  test('Contract products survive edits, approval and a local restart', () {
    final sample = draft([
      const LoanProduct(
        name: 'Scanner',
        serial: '00001',
        productId: 'P',
        variantId: 'V',
        variant: 'XL',
        reference: 'A1',
      ),
      const LoanProduct(name: 'Adapter', quantity: 3),
    ]);
    final saved = LoanBook.restore(jsonEncode(LoanBook([]).saveDraft(sample)));
    expect(saved.drafts.single.products.first.serial, '00001');
    final loan = LoanBook.restore(jsonEncode(saved.confirmDraft('test')))
        .loans
        .single;
    expect(loan.agreement!.products.last.quantity, 3);
    expect(
      loan.agreement!.products.first.toJson(),
      sample.products.first.toJson(),
    );
    expect(loan.agreement!.productText, contains('00001'));
    expect(loan.total, sample.total);
    expect(LoanDraft.fromJson(draft([]).toJson()).products, isEmpty);
  });

  test('Only one device per serial with no duplicate contract entries', () {
    for (final rows in const [
      [LoanProduct(name: '')],
      [LoanProduct(name: 'A', quantity: 0)],
      [LoanProduct(name: 'A', quantity: 2, serial: 'X-1')],
      [
        LoanProduct(name: 'A', serial: ' X-1'),
        LoanProduct(name: 'B', serial: 'x-1 '),
      ],
    ]) {
      expect(draft(rows).validate, throwsFormatException);
    }
  });

  testWidgets(
    'Choose a known serial or enter a device manually, edit and remove',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1190, 780);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> type(String key, String value) async {
        final f = find.byKey(ValueKey(key));
        await tester.ensureVisible(f);
        await tester.enterText(f, value);
        await tester.pumpAndSettle();
      }

      final save = find.byKey(const ValueKey('loan-product-save'));
      await withCashier(
        tester,
        () async {
          await tap(find.text('Зээл').first);
          await tap(find.text('Шинэ зээл').first);
          await type('Гэрээний дугаар', 'S-12');
          await type('Зээлдэгчийн нэр', 'Clinic');
          await type('Нийт үнэ (₮)', '1200');
          await tap(find.text('Бараа нэмэх'));
          await type('loan-product-search', '00019');
          expect(find.text('S/N  00018'), findsNothing);
          await tap(find.text('S/N  00019'));
          await tap(save);
          expect(find.textContaining('Серийн дугаар  00019'), findsOneWidget);
          await tap(find.text('Бараа нэмэх'));
          await tap(find.text('Гараар оруулах'));
          await type('loan-product-name', 'Handpiece');
          await type('loan-product-serial', '00019');
          await tap(save);
          expect(find.textContaining('Энэ серийн дугаар'), findsOneWidget);
          await type('loan-product-serial', 'H-1');
          await tap(save);
          await tap(find.text('Ноорог хадгалах'));
          await tap(find.text('Clinic №S-12'));
          expect(find.textContaining('Серийн дугаар  H-1'), findsOneWidget);
          await tap(find.byTooltip('Бараа засах').last);
          await type('loan-product-serial', 'H-2');
          await tap(save);
          expect(find.textContaining('Серийн дугаар  H-2'), findsOneWidget);
          await tap(find.byTooltip('Бараа хасах').first);
          await tap(find.text('Хуваарь хянах'));
          expect(find.textContaining('Серийн дугаар  00019'), findsNothing);
          expect(find.textContaining('Серийн дугаар  H-2'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        extraStock: [
          {
            'product_id': 'p3',
            'product_name': 'Scanner',
            'variant_id': 'v3',
            'branch_id': 'b',
            'warehouse_id': 'w',
            'warehouse_name': 'River Garden',
            'unit_price': 200,
            'quantity': 2,
            'serial_numbers': ['00018', '00019'],
          },
        ],
      );
    },
  );
}
