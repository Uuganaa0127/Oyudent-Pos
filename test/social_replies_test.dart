import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/social_catalog.dart';
import 'package:oyudent_pos/services/social_examples.dart';

import 'cashier_fixture.dart';
import 'branch_switch_test.dart' show withBranches;

Finder byId(String id) => find.byKey(ValueKey('social-$id'));
Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String field(WidgetTester t, String id) =>
    t.widget<TextField>(byId(id)).controller!.text;

void main() {
  test('Sales inventory pools only lots of an identical variant with usable expiry', () {
    Product line(String variant, int qty, int price, String expiry) =>
        Product.fromApi({
          'product_name': 'Example',
          'product_id': 'p',
          'variant_id': variant,
          'warehouse_id': 'w',
          'quantity': qty,
          'unit_price': price,
          'expiration_date': expiry,
          'color_name': variant,
          'lot_number': 'PRIVATE',
          'note': 'NEVER SHARE',
          'supplier_name': 'EXCLUDE',
        });
    final rows = [
      line('A2', 2, 13000, '2026-12'),
      line('A2', 3, 13000, '2026-12-27T12:45:00'),
      line('A2', 100, 100, '2026-12-26'),
      line('A2', 90, 400, '2026-11'),
      line('A3', 7, 20000, ''),
      line('A3', 2, 21000, '2027-01-01'),
      line('A4', 25, 10, 'bad date'),
      Product.fromCatalog({'name': 'Catalog only'}),
    ];
    final stock = socialStock(rows, DateTime.utc(2026, 12, 26, 16));
    expect(stock, hasLength(2));
    expect(stock.first.stock, 5);
    expect(stock.first.price, 13000);
    expect(stock.first.variant, 'A2');
    expect(stock.first.aliases, 'Example');
    expect(stock.last.stock, 9);
    expect(stock.last.price, 0);
    expect(matchSocial('Example A3 үнэ?', stock).draft, isNot(contains('₮')));
  });

  test('Six fictional Messenger chats have independent demo stock', () {
    for (final centech in [true, false]) {
      final items = socialExamples(centech: centech);
      expect(items, hasLength(18));
      final answers = sampleMessages
          .map((m) => matchSocial(m.text, items))
          .toList();
      expect(answers.map((a) => a.status), [
        'unavailable',
        'available',
        'available',
        'clarify',
        'short',
        'clarify',
      ]);
      expect(answers.first.alternatives, hasLength(2));
      expect(answers[1].quantity, 2);
      expect(answers[3].draft, isNot(contains('A2')));
      expect(answers[4].quantity, 6);
    }
  });

  testWidgets(
    'A branch switch clears the prior inquiry and reloads the correct warehouse',
    (tester) async {
      await withBranches(tester, () async {
        await tap(tester, find.text('AI хариу'));
        await tap(tester, byId('ai-switch'));
        Future<String> reply(String text) async {
          await tester.enterText(byId('input'), text);
          await tester.pumpAndSettle();
          await tap(tester, byId('generate'));
          return field(tester, 'draft');
        }

        expect(await reply('c River Garden item price?'), contains('100 ₮'));
        await tap(tester, find.byKey(const ValueKey('menu-branch')));
        await tap(tester, find.byKey(const ValueKey('branch-option-o')));
        expect(byId('draft'), findsNothing);
        expect(field(tester, 'input'), isEmpty);
        expect(await reply('o River Garden item price?'), isNot(contains('₮')));
        expect(await reply('o Oimon item price?'), contains('100 ₮'));
      });
    },
  );

  testWidgets(
    'A branch reply must be reviewed again after editing and has no send path',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1150, 670);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await withCashier(tester, () async {
        await tap(tester, find.text('AI хариу'));
        await tap(tester, byId('ai-switch'));
        await tap(tester, find.text('Instagram'));
        await tester.enterText(
          byId('input'),
          'Do you have Composite in stock?',
        );
        await tester.pumpAndSettle();
        await tap(tester, byId('generate'));
        expect(field(tester, 'draft'), contains('4 in stock'));
        expect(field(tester, 'draft'), contains('100 ₮'));
        expect(field(tester, 'draft'), isNot(contains('500 ₮')));
        bool ready() =>
            tester.widget<FilledButton>(byId('copy')).onPressed != null;
        expect(ready(), isFalse);
        await tap(tester, byId('reviewed'));
        expect(ready(), isTrue);
        await tester.enterText(byId('draft'), 'Reviewed response');
        await tester.pumpAndSettle();
        expect(ready(), isFalse);
        await tap(tester, byId('reviewed'));
        await tap(tester, byId('copy'));
        expect(copied, 'Reviewed response');
        await tester.enterText(byId('input'), 'New message');
        await tester.pumpAndSettle();
        expect(byId('draft'), findsNothing);
        await tap(tester, byId('samples'));
        await tap(tester, byId('generate'));
        expect(field(tester, 'draft'), contains('DentaFlow'));
        expect(byId('copy'), findsNothing);
        await tap(tester, byId('live'));
        expect(byId('draft'), findsNothing);
        expect(field(tester, 'input'), isEmpty);
        await tester.enterText(byId('input'), 'NovaFlow A2');
        await tester.pumpAndSettle();
        await tap(tester, byId('generate'));
        expect(field(tester, 'draft'), isNot(contains('DentaFlow')));
        expect(field(tester, 'draft'), isNot(contains('₮')));
        await tap(tester, find.text('Борлуулалт'));
        await tap(tester, find.text('AI хариу'));
        expect(field(tester, 'input'), isEmpty);
        expect(tester.widget<Switch>(byId('ai-switch')).value, isFalse);
        expect(tester.takeException(), isNull);
      });
    },
  );
}
