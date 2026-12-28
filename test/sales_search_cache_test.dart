import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';

import 'cashier_fixture.dart';

void main() {
  test('Batch labels are searchable and preserve existing lot names', () {
    final stock = {'batch_number': 'A-232', 'expiration_date': '2027-03-01'};
    expect(Product.fromApi(stock).lotNumber, 'A-232');
    final lot = Product.fromApi({...stock, 'lot_no': 'L17'});
    expect(lot.lotNumber, 'L17');
    expect(lot.searchText, contains('a-232'));
  });

  testWidgets(
    'Appending, replacing and clearing a query keeps results scoped to one lot',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      await withCashier(
        tester,
        () async {
          final field = find.byWidgetPredicate(
            (widget) => widget is EditableText && widget.focusNode.hasFocus,
          );
          Future<void> search(String query, int count) async {
            await tester.enterText(field, query);
            await tester.pump(const Duration(milliseconds: 100));
            await tester.pumpAndSettle();
            expect(find.text('$count бараа'), findsOneWidget, reason: query);
          }

          await search('RED', 1);
          await search('red   blue', 0);
          await search('red', 1);
          await search('ReF-BLUE', 1);
          expect(find.text('Bond'), findsOneWidget);
          await search('ref-blue red', 0);
          await search('10001001', 1);
          expect(find.text('Composite'), findsOneWidget);
          await search('', 2);
          await search('bond', 1);
          await search('bond   blue', 1);
          await tester.tap(find.text('Bond'));
          await tester.pumpAndSettle();
          expect(find.text('1 ш'), findsWidgets);
          expect(tester.takeException(), isNull);
        },
        extraStock: [
          for (final shade in ['Red', 'Blue'])
            {
              'product_id': 'bond',
              'variant_id': shade,
              'product_name': 'Bond',
              'batch_number': 'LOT-$shade',
              'warehouse_id': 'w',
              'branch_id': 'b',
              'unit_price': 200,
              'quantity': 4,
              'variants': {
                'items': [
                  {'barCode': 'REF-$shade'},
                ],
              },
            },
        ],
      );
    },
  );
}
