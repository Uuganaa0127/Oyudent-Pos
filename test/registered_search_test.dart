import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

void main() {
  testWidgets(
    'registered catalog search shows selectable matches by reference and variant barcode',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1500, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final chosen = <String>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ProductsPage(
                  groups: const [],
                  warehouse: 'Branch',
                  apiToken: 'fixture',
                  onReload: () async {},
                  stockFor: (_) => 0,
                ),
              ),
            ),
          );
          Future<void> tap(String text) async {
            await tester.tap(find.text(text).last);
            await tester.pumpAndSettle();
          }

          await tap('Бараа нэмэх');
          await tap('Бүртгэлтэй бараанд хувилбар нэмэх');
          final search = find.widgetWithText(
            TextField,
            'Бүртгэлтэй бараа хайх',
          );
          await tester.enterText(search, '  ref-7  VITA  ');
          await tester.pumpAndSettle();
          expect(find.text('VITA Ceramic'), findsOneWidget);
          expect(find.text('Composite'), findsNothing);
          await tester.enterText(search, '009987');
          await tester.pumpAndSettle();
          await tap('VITA Ceramic');
          expect(chosen, ['p']);
          expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
          await tester.enterText(search, 'unknown');
          await tester.pumpAndSettle();
          expect(find.text('Тохирох бараа олдсонгүй.'), findsOneWidget);
        },
        () => MockClient((request) async {
          final path = request.url.path;
          dynamic data = [];
          if (path.endsWith('/product/list'))
            data = [
              {'id': 'p', 'name': 'VITA Ceramic', 'refNumber': 'REF-7'},
              {'id': 'q', 'name': 'Composite'},
            ];
          if (path.endsWith('/product/variant/list'))
            data = [
              {'id': 'v', 'product_id': 'p', 'barCode': '009987'},
            ];
          if (path.endsWith('/product/p')) {
            chosen.add('p');
            data = {'id': 'p', 'categoryCode': 'a', 'supplierCode': 'b'};
          }
          return http.Response(
            jsonEncode({'data': data}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
    },
  );
}
