import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

import 'cashier_fixture.dart';

class _WordSave extends FilePicker {
  Uint8List? result;
  String? name;
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    expect(allowedExtensions, ['docx']);
    expect(lockParentWindow, isTrue);
    name = fileName;
    result = bytes;
    return fileName;
  }
}

void desktop(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

void main() {
  testWidgets(
    'Payments saves a local agreement and exports Mongolian director to Word',
    (tester) async {
      desktop(tester);
      final picker = _WordSave();
      FilePicker.platform = picker;
      Future<void> tap(Finder button) async {
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> type(String label, String value) async {
        final item = find.byKey(ValueKey(label));
        await tester.ensureVisible(item);
        await tester.enterText(item, value);
      }

      await withCashier(tester, () async {
        await tester.tap(find.text('Төлбөр').first);
        await tester.pump();
        for (
          var i = 0;
          i < 60 && find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pumpAndSettle();
        await tap(find.byKey(const ValueKey('payment-new-agreement')));
        await type('Гэрээний дугаар', 'TEST-018');
        await type('Зээлдэгчийн нэр', 'Туршилт ХХК');
        await type('Зээлдүүлэгчийн захирлын нэр (монголоор)', 'Б.Өлзий');
        await type('Нийт үнэ (₮)', '300000');
        await tap(find.text('Хуваарь хянах'));
        await tap(find.text('Баталж бүртгэх'));
        expect(find.text('Гэрээ бүртгэгдлээ'), findsOneWidget);
        await tap(find.text('Word хадгалах').last);
        final field = find.byKey(const ValueKey('word-director'));
        expect(tester.widget<TextField>(field).controller!.text, 'Б.Өлзий');
        final save = find.byKey(const ValueKey('word-file-save'));
        for (
          var i = 0;
          i < 40 && tester.widget<FilledButton>(save).onPressed == null;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.enterText(field, ' ');
        await tap(save);
        expect(
          find.text('Зээлдүүлэгчийн захирлын нэрийг оруулна уу.'),
          findsOneWidget,
        );
        expect(picker.result, isNull);
        await tester.enterText(field, 'Б.Өлзий');
        await tap(save);
        expect(picker.name, endsWith('.docx'));
        final xml = utf8.decode(
          ZipDecoder()
              .decodeBytes(picker.result!, verify: true)
              .findFile('word/document.xml')!
              .content,
        );
        for (final text in ['Б.Өлзий', 'Туршилт ХХК', 'TEST-018']) {
          expect(xml, contains(text));
        }
        expect(xml, isNot(contains('НООРОГ')));
        await tap(find.text('Хаах').last);
        await tap(find.text('Зээл').first);
        expect(find.text('Нийт гэрээ'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'Outgoing category, status, payment and date filters combine online and offline',
    (tester) async {
      desktop(tester);
      final dir = Directory.systemTemp.createTempSync('pos-category-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final lookup = ProductLookup(
        [
          Product.fromApi({
            'id': 's1',
            'branch_id': 'b',
            'product_id': 'p',
            'product_name': 'Composite',
            'product_mn_name': 'Композит',
            'variant_id': 'v',
            'warehouse_id': 'w',
            'warehouse_name': 'River Garden',
            'batch_number': '07B',
            'section_name': 'West',
            'shelf_label': 'R-23',
            'quantity': 5,
            'unit_price': 300,
          }),
        ],
        catalog: const [
          {
            'id': 'p',
            'name': 'Composite',
            'mn_name': 'Композит',
            'category_code': 'A',
          },
          {'id': 'q', 'name': 'Needle', 'category_code': 'B'},
        ],
        categories: const [
          {'code': 'A', 'name': 'Ломбо'},
          {'code': 'B', 'name': 'Багаж'},
        ],
        branchId: 'b',
      );
      var offline = false;
      var reads = 0;
      final all = <String>[];
      Future<void> show() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ZarlagaInvoicePage(
                apiToken: offline ? '' : 'fixture',
                offline: offline,
                accountId: 'staff',
                branchId: 'b',
                directory: dir,
                lookup: lookup,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('SALE-101'), findsOneWidget);
        expect(find.text('SALE-102'), findsOneWidget);
        expect(find.textContaining('LOT 07B'), findsOneWidget);
        expect(find.byKey(const ValueKey('invoice-category')), findsOneWidget);
        expect(find.textContaining('PRIVATE'), findsNothing);
        Future<void> press(String id) async {
          await tester.tap(find.byKey(ValueKey('invoice-$id')));
          await tester.pumpAndSettle();
        }

        for (final pair in [
          ('dates', '1'),
          ('status', 'ORDER_STATUS_PENDING'),
          ('payment', 'unpaid'),
          ('category', 'code:A'),
        ]) {
          await press(pair.$1);
          await press('${pair.$1}-${pair.$2}');
          expect(find.text('SALE-102'), findsNothing);
          expect(find.text('SALE-101'), findsOneWidget);
          await press('reset');
          expect(find.text('SALE-102'), findsOneWidget);
        }
        await press('status');
        await press('status-ORDER_STATUS_PENDING');
        await press('dates');
        await press('dates-7');
        await press('payment');
        await press('payment-unpaid');
        await press('category');
        expect(find.text('PRIVATE'), findsNothing);
        await press('category-code:B');
        expect(find.text('Тохирох баримт олдсонгүй.'), findsOneWidget);
        await press('category');
        await press('category-code:A');
        expect(find.text('SALE-102'), findsNothing);
        expect(find.text('SALE-101'), findsOneWidget);
        for (final label in [
          'Composite',
          'Композит',
          'River Garden',
          'West',
          'R-23',
          'LOT 07B',
        ]) {
          expect(find.textContaining(label), findsOneWidget, reason: label);
        }
        await tester.enterText(find.byType(TextField).first, 'R-23');
        await tester.pumpAndSettle();
        expect(find.text('SALE-101'), findsOneWidget);
        await tester.enterText(find.byType(TextField).first, 'Needle');
        await tester.pumpAndSettle();
        expect(find.text('SALE-101'), findsNothing);
        expect(tester.takeException(), isNull);
      }

      await http.runWithClient(
        () async {
          await show();
          expect(reads, 1);
          final n = all.length;
          await tester.pumpWidget(const SizedBox.shrink());
          offline = true;
          await show();
          expect(all, hasLength(n));
        },
        () => MockClient((req) async {
          final path = req.url.path.replaceFirst('/admin/api/v1', '');
          all.add(path);
          expect(req.method, 'GET');
          if (path.startsWith('/pos/')) return http.Response('', 404);
          if (path == '/order/item/list') {
            reads++;
            expect(req.url.queryParameters['branch_id'], 'b');
          }
          final data = switch (path) {
            '/order/list' => [
              for (final id in ['101', '102'])
                {
                  'id': id,
                  'branch_id': 'b',
                  'invoice_number': 'SALE-$id',
                  'status_code': id == '101'
                      ? 'ORDER_STATUS_PENDING'
                      : 'ORDER_STATUS_PROCESSING',
                  'is_paid': id != '101',
                  'invoice_date': id == '101'
                      ? DateTime.now()
                            .toUtc()
                            .add(const Duration(hours: 8))
                            .toIso8601String()
                            .split('T')
                            .first
                      : '2020-02-01',
                  'total': 300,
                },
            ],
            '/order/item/list' => [
              {
                'order_id': '101',
                'branch_id': 'b',
                'product_id': 'p',
                'product_name': 'Композит',
                'product_variant_id': 'v',
                'warehouse_id': 'w',
                'note': '[Падааны лот: 07B]',
              },
              {
                'order_id': '102',
                'branch_id': 'b',
                'product_id': 'q',
                'product_name': 'Needle',
              },
              {
                'order_id': '101',
                'branch_id': 'other',
                'product_name': 'PRIVATE',
                'category_name': 'PRIVATE',
              },
            ],
            _ => throw StateError(path),
          };
          return http.Response(
            jsonEncode({'status': 'success', 'data': data}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
    },
  );
}
