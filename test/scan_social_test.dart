import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';
import 'social_replies_test.dart' show byId, field, tap;

void main() {
  testWidgets(
    'Social scans local stock without an image and requires a selection before drafting',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      addTearDown(tester.view.reset);
      const scanner = MethodChannel('oyudent/scanner');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(scanner, (call) async {
        expect(call.method, 'devices');
        return {
          'readers': ['USB QR Reader'],
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(scanner, null));

      final rows = <Map<String, dynamic>>[
        for (final name in ['Another variant', 'Expired lot'])
          {
            'product_id': 'p',
            'product_name': name,
            'variant_id': name,
            'barcode': '10001001',
            'qr_code': 'QR-001',
            'lot_number': 'LOT-PRIVATE',
            'warehouse_id': 'w',
            'branch_id': 'b',
            'unit_price': 250,
            'quantity': 2,
            if (name == 'Expired lot') 'expiration_date': '2001-01-01',
          },
      ];
      await withCashier(tester, () async {
        await tap(tester, find.text('AI хариу'));
        expect(find.byKey(const ValueKey('photo-open-file')), findsOneWidget);
        const question = 'Do you have this in stock?';
        await tester.enterText(byId('input'), question);

        Future<void> scan(String code) async {
          await tap(tester, byId('scan'));
          expect(find.text('USB QR Reader'), findsOneWidget);
          await tester.enterText(
            find.byKey(const ValueKey('scan-input')),
            code,
          );
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }

        await scan('10001001');
        expect(byId('draft'), findsNothing);
        expect(find.text('Other branch'), findsNothing);
        expect(find.text('Expired lot'), findsNothing);
        expect(find.text('Another variant'), findsOneWidget);
        await tap(tester, find.text('Composite'));
        final draft = field(tester, 'draft');
        expect(draft, contains('4 in stock'));
        expect(draft, contains('100 ₮'));
        expect(tester.widget<FilledButton>(byId('copy')).onPressed, isNull);
        await scan('10001001');
        rows.first['quantity'] = 0;
        await tap(tester, find.text('Another variant'));
        expect(field(tester, 'draft'), draft);
        await scan('010001001');
        expect(find.byType(SimpleDialog), findsNothing);
        expect(field(tester, 'draft'), draft);
        for (final data in [
          'OYSH1-1234567890ABCDEF',
          'https://example.test/QR-001',
        ]) {
          await scan(data);
          final preview = find.byKey(const ValueKey('scan-text'));
          expect(preview, findsOneWidget);
          await tap(
            tester,
            find.descendant(of: preview, matching: find.text('Хаах')),
          );
          expect(field(tester, 'draft'), draft);
        }
        rows.first['quantity'] = 2;
        for (final code in ['QR-001', 'LOT-PRIVATE']) {
          await scan(code);
          final choices = find.byType(SimpleDialog);
          expect(
            find.descendant(of: choices, matching: find.text('Composite')),
            findsNothing,
          );
          await tap(
            tester,
            find.descendant(
              of: choices,
              matching: find.text('Another variant'),
            ),
          );
          expect(field(tester, 'draft'), contains('250 ₮'));
          expect(field(tester, 'draft'), isNot(contains(code)));
        }
        expect(field(tester, 'input'), question);
        expect(tester.takeException(), isNull);
      }, extraStock: rows);
    },
  );
}
