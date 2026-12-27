import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cashier_fixture.dart';

void main() {
  testWidgets(
    'a signed-in till automatically publishes at 18:00 UB without pressing save',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var now = DateTime.utc(2026, 12, 27, 9, 59, 30);
      await withCashier(
        tester,
        () async {
          await tester.tap(find.text('Өдрийн тайлан'));
          await tester.pumpAndSettle();
          final folder = Directory(
            tester.widget<SelectableText>(find.byType(SelectableText)).data!,
          );
          expect(folder.listSync(), isEmpty);
          now = now.add(const Duration(seconds: 60));
          await tester.pump(const Duration(minutes: 1));
          for (int i = 0; i < 80; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 12)),
            );
            await tester.pump(const Duration(milliseconds: 100));
            if (find.text('Сүүлийн тайлан харах').evaluate().isNotEmpty) break;
          }
          expect(find.text('Сүүлийн тайлан харах'), findsOneWidget);
          final file = folder.listSync().whereType<File>().single;
          expect(file.path, contains('Oyudent-2026-12-27-'));
          expect(file.readAsStringSync(), contains('POS-101'));
        },
        reportClock: () => now,
        orders: [
          {
            'id': '101',
            'branch_id': 'b',
            'invoice_number': 'POS-101',
            'company_id': 'customer',
            'status_code': 'ORDER_STATUS_PENDING',
            'invoice_date': '2026-12-27',
            'total_gross': '45',
          },
        ],
      );
    },
  );

  testWidgets(
    'daily report saves an itemized customer invoice and excludes unrelated sales',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final row = {
        'id': '101',
        'branch_id': 'b',
        'invoice_number': '2026-001/001/01',
        'company_id': 'customer',
        'status_code': 'ORDER_STATUS_DELIVERED',
        'total_gross': '200',
        'balance': '70',
        'invoice_date': '2026-12-27',
        'items': [
          {
            'product_name': 'Composite',
            'quantity': '2',
            'unit_price': '100',
            'variant_name': 'A2',
          },
        ],
      };
      await withCashier(
        tester,
        () async {
          await tester.tap(find.text('Өдрийн тайлан'));
          await tester.pumpAndSettle();
          expect(find.text('18:00'), findsOneWidget);
          expect(find.text('Энэ компьютер дээр хадгална'), findsOneWidget);
          final toggle = find.byKey(const ValueKey('daily-enabled'));
          expect(tester.widget<Switch>(toggle).value, isTrue);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<Switch>(toggle).value, isFalse);
          final save = find.byKey(const ValueKey('daily-run'));
          await tester.tap(save);
          await tester.pump();
          for (int i = 0; i < 70; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 12)),
            );
            await tester.pump(const Duration(milliseconds: 40));
            if (find
                .text('Өнөөдрийн тайлан хадгалагдлаа.')
                .evaluate()
                .isNotEmpty)
              break;
          }
          expect(find.text('Өнөөдрийн тайлан хадгалагдлаа.'), findsOneWidget);
          final folder = Directory(
            tester.widget<SelectableText>(find.byType(SelectableText)).data!,
          );
          expect(folder.path, startsWith(Directory.systemTemp.path));
          final report = folder
              .listSync()
              .whereType<File>()
              .single
              .readAsStringSync();
          expect(report, contains('2026-001/001/01'));
          expect(report, contains('Customer'));
          expect(report, contains('Composite'));
          expect(report, contains('"knownOutstanding": 7000'));
          expect(report, isNot(contains('DO-NOT-EXPORT')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Сүүлийн тайлан харах'));
          await tester.pump();
          for (int i = 0; i < 60; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 40));
            if (find.textContaining('2026-001/001/01').evaluate().isNotEmpty)
              break;
          }
          await tester.pumpAndSettle();
          await tester.tap(find.text('2026-001/001/01  ·  Customer'));
          await tester.pumpAndSettle();
          expect(find.text('Composite · A2'), findsOneWidget);
        },
        orders: [
          {...row, 'bank_account': 'DO-NOT-EXPORT'},
          {...row, 'invoice_number': 'DO-NOT-EXPORT', 'branch_id': 'unrelated'},
          {
            ...row,
            'invoice_number': 'DO-NOT-EXPORT',
            'invoice_date': '2001-01-01',
          },
          {
            ...row,
            'invoice_number': 'DO-NOT-EXPORT',
            'is_internal_transfer': true,
          },
          {
            ...row,
            'invoice_number': 'DO-NOT-EXPORT',
            'status_code': 'ORDER_STATUS_CANCELLED',
          },
        ],
      );
    },
  );
}
