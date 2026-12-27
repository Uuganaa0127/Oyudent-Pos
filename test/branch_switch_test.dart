import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

Future<void> withBranches(
  WidgetTester tester,
  Future<void> Function() check, {
  bool failSwitch = false,
  double width = 1366,
}) async {
  final dir = Directory.systemTemp.createTempSync('pos-branch-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 840);
  addTearDown(tester.view.reset);
  await http.runWithClient(
    () async {
      await tester.pumpWidget(
        MaterialApp(
          home: PosShell(
            initialToken: 'fixture',
            accountId: 'cashier',
            draftDirectory: dir,
            reportClock: () => DateTime.utc(2026, 12, 27, 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await check();
      expect(tester.takeException(), isNull);
    },
    () => MockClient((request) async {
      if (request.url.host == 'api.github.com') return http.Response('', 404);
      expect(request.method, 'GET');
      final path = request.url.path.replaceFirst('/admin/api/v1', '');
      final branch = request.url.queryParameters['branch_id'];
      if (failSwitch && branch == 'o') {
        return http.Response('{"message":"Stock unavailable"}', 503);
      }
      final data = switch (path) {
        '/company/ref' => [
          {'id': 'buyer', 'name': 'Buyer'},
        ],
        '/branch/ref' => [
          {'id': 'c', 'name': 'Centech'},
          {'id': 'o', 'name': 'Oyudent'},
          {'id': 'o', 'name': 'Duplicate'},
          {'id': '', 'name': 'Invalid'},
        ],
        '/order/get-available-stocks' => {
          'items': [
            for (final location in ['River Garden', 'Oimon'])
              {
                'branch_id': branch,
                'product_id': location,
                'product_name': '$branch $location item',
                'warehouse_id': location,
                'warehouse_name': location,
                'variant_id': 'v',
                'unit_price': 100,
                'quantity': 10,
              },
          ],
        },
        '/order/list' || '/product/list' || '/ref-data/PRODUCT_CATEGORY' => [],
        _ => throw StateError(path),
      };
      return http.Response(
        jsonEncode({'status': 'success', 'data': data}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );
}

void main() {
  final menu = find.byKey(const ValueKey('menu-branch'));
  final toolbar = find.byKey(const ValueKey('toolbar-branch'));
  Finder option(String id) => find.byKey(ValueKey('branch-option-$id'));

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('Switch confirms cart, scopes stock and restores branch draft', (
    tester,
  ) async {
    await withBranches(tester, () async {
      expect(find.text('c Oimon item'), findsNothing);
      await press(tester, find.text('c River Garden item'));
      await press(tester, menu);
      expect(tester.widget<ListTile>(option('c')).selected, isTrue);
      expect(find.text('Агуулах · River Garden'), findsOneWidget);
      expect(find.text('Агуулах · Oimon'), findsOneWidget);
      expect(find.text('Duplicate'), findsNothing);
      expect(find.text('Invalid'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      expect(find.text('Баримтын ноорог'), findsNothing);
      await press(tester, option('o'));
      await press(tester, find.text('Захиалгаа үргэлжлүүлэх'));
      expect(find.text('1 ш'), findsWidgets);
      await press(tester, menu);
      await press(tester, option('o'));
      await press(tester, find.text('Салбар солих'));
      expect(find.text('o Oimon item'), findsOneWidget);
      expect(find.text('o River Garden item'), findsNothing);
      expect(find.text('c River Garden item'), findsNothing);
      expect(find.text('Захиалга хоосон байна'), findsOneWidget);
      expect(find.text('Байгууллага сонгох'), findsOneWidget);
      await press(tester, menu);
      await press(tester, option('c'));
      await press(tester, find.text('Ноорог сэргээх'));
      expect(find.text('1 ш'), findsWidgets);
      expect(find.text('Buyer'), findsOneWidget);
    });
  });

  testWidgets('Failed switch keeps the original branch and live cart', (
    tester,
  ) async {
    await withBranches(tester, () async {
      await press(tester, find.text('c River Garden item'));
      await press(tester, menu);
      await press(tester, option('o'));
      await press(tester, find.text('Салбар солих'));
      expect(find.textContaining('Салбар сольж чадсангүй'), findsOneWidget);
      expect(
        find.descendant(of: menu, matching: find.text('Centech')),
        findsOneWidget,
      );
      expect(find.text('1 ш'), findsWidgets);
      expect(find.text('o Oimon item'), findsNothing);
    }, failSwitch: true);
  });

  testWidgets(
    'Drawer and compact toolbar change branch without changing page',
    (tester) async {
      await withBranches(tester, () async {
        await press(tester, find.byIcon(Icons.menu));
        await press(tester, find.text('Зарлага'));
        await press(tester, find.byIcon(Icons.menu));
        await press(tester, menu);
        await press(tester, option('o'));
        expect(find.byType(ZarlagaInvoicePage), findsOneWidget);
        expect(
          tester
              .widget<ZarlagaInvoicePage>(find.byType(ZarlagaInvoicePage))
              .branchId,
          'o',
        );
        expect(
          find.descendant(of: toolbar, matching: find.text('Oimon')),
          findsOneWidget,
        );
        await press(tester, toolbar);
        await press(tester, option('c'));
        expect(
          tester
              .widget<ZarlagaInvoicePage>(find.byType(ZarlagaInvoicePage))
              .branchId,
          'c',
        );
        expect(
          find.descendant(of: toolbar, matching: find.text('River Garden')),
          findsOneWidget,
        );
        await press(tester, find.byIcon(Icons.menu));
        await press(tester, find.text('Борлуулалт'));
        expect(find.text('c River Garden item'), findsOneWidget);
      }, width: 980);
    },
  );
}
