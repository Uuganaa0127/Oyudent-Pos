import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'Bank practice reviews unpaid orders, delivery, replay and reset',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 650);
      addTearDown(tester.view.reset);

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final open = find.byKey(const ValueKey('bank-demo-open'));
      final pay = find.text('Төлбөрийг туршиж бүртгэх');
      final first = find.text('2026-001/001/01 · Жишээ Дент');
      final second = find.text('2026-001/001/02 · Жишээ Мед');
      final pending = find.textContaining('Зарлага · Хүлээгдэж буй');
      final deliver = find.text('Хүргэгдсэн болгох');

      await withCashier(tester, () async {
        await tester.tap(find.text('Банк тулгах').first);
        for (var i = 0; i < 100 && open.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tap(open);
        expect(pending, findsOneWidget);
        expect(find.textContaining('Баримтын №'), findsOneWidget);
        await tap(pay);
        expect(deliver, findsNothing);
        await tap(first);
        await tap(pay);
        await tap(find.text('Дараа'));
        expect(pending, findsOneWidget);
        expect(find.text('Бүрэн төлсөн'), findsOneWidget);
        await tap(find.text('Ижил гүйлгээг дахин оруулах'));
        expect(find.textContaining('Давхардсан гүйлгээ.'), findsOneWidget);
        expect(find.text('Бүртгэсэн 1 / 2'), findsOneWidget);

        await tap(find.text('РД 0000002'));
        expect(find.textContaining('Регистр'), findsOneWidget);
        await tap(second);
        await tap(pay);
        expect(deliver, findsNothing);
        expect(pending, findsOneWidget);
        expect(
          find.text('Хэсэгчлэн төлсөн · Хүргэлтийн төлөв өөрчлөгдөөгүй.'),
          findsOneWidget,
        );
        expect(find.text('₮200,000'), findsOneWidget);
        expect(find.text('Бүртгэсэн 2 / 2'), findsOneWidget);

        await tap(find.text('Эхнээс нь'));
        expect(find.text('Бүртгэсэн 0 / 2'), findsOneWidget);
        await tap(first);
        await tap(pay);
        await tap(deliver);
        expect(find.textContaining('Зарлага · Хүргэгдсэн'), findsOneWidget);
        await tap(find.byTooltip('Туршилтыг хаах'));
        await tap(open);
        expect(find.text('Бүртгэсэн 0 / 2'), findsOneWidget);
        expect(pending, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );
}
