import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';

typedef Row = Map<String, dynamic>;

const summary = <String, dynamic>{
  'id': 'one',
  'branch_id': 'a',
  'company_id': 'buyer',
  'company_name': 'Clinic A',
  'invoice_number': 'SERVER-101',
  'status_code': 'ORDER_STATUS_RETURNED',
  'total_gross': 1100,
};
const detail = <String, dynamic>{
  ...summary,
  'items': [
    {'product_name': 'Composite', 'quantity': 1, 'unit_price': 1100},
  ],
};
Row localOrder(
  String number, {
  String id = 'queued',
  String branch = 'a',
  bool sent = false,
}) => {
  'body': {
    'branchId': branch,
    'companyId': 'buyer',
    'requestId': id,
    'total': 1100,
    'invoiceNumber': number,
    'invoiceDate': '2026-12-01',
    'items': [
      {'quantity': 1},
    ],
  },
  'receipt': {'buyer': 'Clinic B', 'register': 'queue-fixture'},
  'sent': sent,
  if (!sent) 'issue': 'Check stock',
};

void main() {
  late Directory dir;
  final requests = <String>[];
  var status = 200;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('oyudent-invoice-offline-');
    requests.clear();
    status = 200;
  });
  tearDown(() => dir.deleteSync(recursive: true));
  MockClient client() => MockClient((r) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    requests.add('${r.method} $path');
    if (status != 200) return http.Response('{}', status);
    if (path == '/pos/register') return http.Response('{}', 404);
    final data = switch (path) {
      '/order/list' => [
        summary,
        {
          ...summary,
          'id': 'two',
          'branch_id': 'other',
          'invoice_number': 'OTHER-102',
        },
      ],
      '/order/detail/one' => detail,
      _ => throw StateError(path),
    };
    return http.Response.bytes(utf8.encode(jsonEncode({'data': data})), 200);
  });

  Future<void> open(
    WidgetTester t, {
    bool offline = false,
    String user = 'cashier',
    List<Row> local = const [],
    ValueChanged<Row>? onOpen,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1150, 900);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ZarlagaInvoicePage(
            key: UniqueKey(),
            accountId: user,
            apiToken: 'fixture',
            branchId: 'a',
            directory: dir,
            offline: offline,
            localOrders: local,
            onLocalOpen: onOpen,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'offline opens cached lines, PDF and returned order in read-only mode with no requests',
    (t) async {
      await http.runWithClient(() async {
        await open(t);
        expect(find.text('SERVER-101'), findsOneWidget);
        expect(find.text('OTHER-102'), findsNothing);
        expect(find.text('Буцаагдсан захиалгыг засах'), findsOneWidget);
        await t.tap(find.text('Захиалга харах'));
        // The online card shows progress for the duration of the dialog.
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        // The card also previews the product after opening its details.
        final productInDialog = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Composite'),
        );
        expect(productInDialog, findsOneWidget);
        await t.tap(find.text('Хаах'));
        await t.pumpAndSettle();
        requests.clear();
        await open(t, offline: true);
        expect(find.textContaining('Офлайн'), findsOneWidget);
        expect(find.text('SERVER-101'), findsOneWidget);
        expect(find.text('Буцаагдсан захиалгыг засах'), findsNothing);
        expect(find.byTooltip('Хүргэлтийн төлөв солих'), findsNothing);
        await t.tap(find.text('Захиалга харах'));
        await t.pumpAndSettle();
        expect(productInDialog, findsOneWidget);
        expect(find.text('Буцаагдсан захиалгыг засах'), findsNothing);
        await t.tap(find.text('Хаах'));
        await t.pumpAndSettle();
        await t.tap(find.text('Хэвлэх / PDF'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('PDF хадгалах'), findsOneWidget);
        await t.tap(find.text('Хаах'));
        await t.pumpAndSettle();
        await open(t, user: 'other', offline: true);
        expect(find.text('SERVER-101'), findsNothing);
        expect(requests, isEmpty);
        expect(t.takeException(), isNull);
      }, client);
    },
  );

  testWidgets(
    'disconnection falls back to cached list, session denial hides it, reconnect restores actions',
    (t) async {
      await http.runWithClient(() async {
        await open(t);
        status = 503;
        requests.clear();
        await open(t);
        expect(find.textContaining('Офлайн'), findsOneWidget);
        expect(find.text('SERVER-101'), findsOneWidget);
        expect(find.byTooltip('Хүргэлтийн төлөв солих'), findsNothing);
        expect(find.text('Захиалга харах'), findsNothing);
        expect(find.text('Хэвлэх / PDF'), findsNothing);
        expect(
          find.textContaining('Барааны мөр хадгалагдаагүй'),
          findsOneWidget,
        );
        expect(requests, ['GET /order/list']);
        status = 403;
        await t.tap(find.byTooltip('Баримтуудыг шинэчлэх'));
        await t.pumpAndSettle();
        expect(find.text('SERVER-101'), findsNothing);
        status = 200;
        await t.tap(find.byTooltip('Баримтуудыг шинэчлэх'));
        await t.pumpAndSettle();
        expect(find.text('SERVER-101'), findsOneWidget);
        expect(find.text('Буцаагдсан захиалгыг засах'), findsOneWidget);
        expect(t.takeException(), isNull);
      }, client);
    },
  );

  testWidgets(
    'Category shows every matching shelf and filters within a queued invoice',
    (t) async {
      await http.runWithClient(() async {
        await open(t);
        requests.clear();
        Row invoice(String number, String code, String branch) {
          final row = localOrder(number, id: number, branch: branch);
          final lines = [
            for (final lot in ['01', '02', '03'])
              {
                'name': 'Composite',
                'category_code': code,
                'category_name': 'Resin',
                'lot': lot,
                if (lot != '02') 'shelf_label': 'A-$lot',
              },
            {'name': 'Needle', 'category_name': 'Tools', 'shelf_label': 'B-44'},
          ];
          row['receipt'] = {...row['receipt'] as Map, 'lines': lines};
          return row;
        }

        await open(
          t,
          offline: true,
          local: [
            invoice('POS-400', 'A', 'a'),
            invoice('POS-401', 'HIDDEN', 'other'),
          ],
        );
        Future<void> press(String id) async {
          await t.tap(find.byKey(ValueKey('invoice-$id')));
          await t.pumpAndSettle();
        }

        await press('category');
        expect(
          find.byKey(const ValueKey('invoice-category-code:HIDDEN')),
          findsNothing,
        );
        await press('category-code:A');
        expect(find.textContaining('POS-400'), findsOneWidget);
        expect(find.textContaining('POS-401'), findsNothing);
        expect(find.textContaining('3/4 мөр'), findsOneWidget);
        expect(find.textContaining('LOT 03'), findsOneWidget);
        expect(find.textContaining('Тавиур A-01'), findsOneWidget);
        expect(find.textContaining('Тавиур A-03'), findsOneWidget);
        expect(find.text('Байршил тодорхойгүй'), findsOneWidget);
        expect(find.textContaining('B-44'), findsNothing);
        await t.enterText(find.byType(TextField), 'B-44');
        await t.pumpAndSettle();
        expect(find.textContaining('POS-400'), findsNothing);
        await press('category');
        await press('category-name:tools');
        expect(find.textContaining('POS-400'), findsOneWidget);
        expect(find.textContaining('Тавиур B-44'), findsOneWidget);
        expect(find.textContaining('LOT 03'), findsNothing);
        await press('reset');
        expect(find.text('SERVER-101'), findsOneWidget);
        expect(requests, isEmpty);
        expect(t.takeException(), isNull);
      }, client);
    },
  );

  testWidgets(
    'queued and confirmed sales are searchable and reprintable without duplicate server cards',
    (t) async {
      await http.runWithClient(() async {
        final queued = localOrder('POS-200');
        Row? selected;
        final local = [
          queued,
          localOrder('HIDDEN', branch: 'other'),
          localOrder('SERVER-101', id: 'one', sent: true),
        ];
        await open(
          t,
          offline: true,
          local: [queued],
          onOpen: (entry) => selected = entry,
        );
        expect(find.textContaining('POS-200'), findsOneWidget);
        expect(find.text('Check stock'), findsOneWidget);
        await t.tap(find.text('Хэвлэх / PDF'));
        await t.pumpAndSettle();
        expect(selected, same(queued));
        expect(requests, isEmpty);
        await open(t, local: local);
        expect(find.textContaining('HIDDEN'), findsNothing);
        expect(find.textContaining('SERVER-101'), findsOneWidget);
        expect(find.textContaining('POS-200'), findsOneWidget);
        await t.enterText(find.byType(TextField), 'QUEUE-FIXTURE');
        await t.pumpAndSettle();
        expect(find.textContaining('SERVER-101'), findsNothing);
        expect(find.textContaining('POS-200'), findsOneWidget);
        await t.tap(find.text('Хүргэгдсэн · Төлбөр'));
        await t.pumpAndSettle();
        expect(find.textContaining('POS-200'), findsNothing);
        expect(requests.every((path) => path.startsWith('GET ')), isTrue);
        expect(t.takeException(), isNull);
      }, client);
    },
  );
}
