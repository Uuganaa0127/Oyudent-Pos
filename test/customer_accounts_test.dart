import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

Map<String, dynamic> _sale(String id, String buyer) => {
  'id': id,
  'invoice_number': 'POS-$id',
  'branch_id': 'b',
  'company_id': buyer,
  'company_name': buyer,
  'total_gross': '100',
  'invoice_date': '2026-01-01',
  'status_code': 'ORDER_STATUS_DELIVERED',
};

void main() {
  testWidgets(
    'Buyer filters, history and search use delivered sales on this branch only',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> filter(String name) async {
        await tester.tap(find.byKey(ValueKey('buyer-filter-$name')));
        await tester.pumpAndSettle();
      }

      await withCashier(
        tester,
        () async {
          await tester.tap(find.textContaining('Харилцагч').first);
          await tester.pump();
          for (int i = 0; i < 50; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 8)),
            );
            await tester.pump(const Duration(milliseconds: 30));
            if (find
                .byKey(const ValueKey('buyer-filter-all'))
                .evaluate()
                .isNotEmpty)
              break;
          }
          await tester.pumpAndSettle();
          expect(
            find.text('3 харилцагч · 4 хүргэгдсэн баримт'),
            findsOneWidget,
          );
          expect(find.text('Борлуулалт ₮400'), findsOneWidget);
          expect(find.text('Үлдэгдэл ₮60'), findsOneWidget);
          expect(find.text('Төлсөн ₮140'), findsOneWidget);
          expect(find.text('Баримтын түүх · 2'), findsOneWidget);
          expect(find.text('99000009'), findsOneWidget);
          expect(
            tester.getTopLeft(find.text('POS-102')).dy,
            lessThan(tester.getTopLeft(find.text('POS-101')).dy),
          );

          await filter('settled');
          expect(
            find.text('1 харилцагч · 1 хүргэгдсэн баримт'),
            findsOneWidget,
          );
          expect(find.text('POS-104'), findsOneWidget);
          await filter('review');
          expect(find.text('Үлдэгдэл —'), findsOneWidget);
          expect(find.text('Төлсөн ₮0'), findsNothing);
          expect(find.text('POS-103'), findsOneWidget);
          await filter('partial');
          expect(find.text('Үлдэгдэл ₮60'), findsOneWidget);
          await filter('repeat');
          expect(
            find.text('1 харилцагч · 2 хүргэгдсэн баримт'),
            findsOneWidget,
          );
          await filter('all');

          for (final query in ['99000009', 'pos-101', '1234567', 'bold']) {
            await tester.enterText(find.byType(EditableText).first, query);
            await tester.pumpAndSettle();
            expect(
              find.text('1 харилцагч · 2 хүргэгдсэн баримт'),
              findsOneWidget,
            );
            expect(find.text('POS-102'), findsOneWidget);
          }
          tester.view.physicalSize = const Size(810, 860);
          await tester.pumpAndSettle();
          final buyer = find.byKey(const ValueKey('buyer-id:customer'));
          await tester.tap(buyer);
          await tester.pumpAndSettle();
          expect(find.text('Баримтын түүх · 2'), findsOneWidget);
          await tester.tap(find.text('Жагсаалт руу буцах'));
          await tester.pumpAndSettle();
          expect(buyer, findsOneWidget);
          await tester.tap(buyer);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Борлуулах'));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('buyer-filter-all')), findsNothing);
          expect(tester.takeException(), isNull);
        },
        orders: [
          {
            ..._sale('101', 'customer'),
            'is_paid': true,
            'company_register_number': '1234567',
          },
          {
            ..._sale('102', 'customer'),
            'paid_amount': '40',
            'contact_name': 'Bold',
            'contact_phone_number': '99000009',
            'invoice_date': '2026-02-01',
          },
          _sale('103', 'Second'),
          {..._sale('104', 'Third'), 'is_paid': true},
          {..._sale('105', 'Unknown'), 'branch_id': 'elsewhere'},
          {..._sale('106', 'Unknown'), 'status_code': 'ORDER_STATUS_CREATED'},
          {..._sale('107', 'Unknown'), 'status_code': 'ORDER_STATUS_CANCELLED'},
          {..._sale('108', 'Unknown'), 'destination_branch_id': 'other'},
          {..._sale('109', 'Unknown'), 'status_code': 'ORDER_STATUS_RETURNED'},
        ],
      );
    },
  );
}
