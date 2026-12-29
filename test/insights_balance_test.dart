import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/invoice_cache.dart';
import 'package:oyudent_pos/services/payment_register.dart';

const _sale = <String, dynamic>{
  'id': 'sale',
  'branch_id': 'b',
  'company_id': 'c',
  'company_name': 'Demo',
  'invoice_number': 'INV-1',
  'invoice_date': '2026-12-30',
  'updated_at': 'v1',
  'status_code': 'ORDER_STATUS_DELIVERED',
  'total': 100,
  'is_paid': false,
  'payment_source': 'ledger',
  'items': [
    {
      'product_id': 'p',
      'variant_id': 'v',
      'product_name': 'Filler',
      'quantity': 1,
    },
  ],
};
final _loan = <String, dynamic>{
  ..._sale,
  'id': 'credit',
  'invoice_number': 'INV-2',
  'total': 200,
  'is_loan': true,
  'payment_source': '',
};

class _ReportApi {
  bool offline = false, noRegister = false, missingLoan = false;
  bool denyPayments = false;
  int loanReads = 0;
  List<RecordRow> invoices = [_sale, _loan];

  Future<http.Response> respond(http.Request req) async {
    expect(req.method, 'GET');
    final path = req.url.path.replaceFirst('/admin/api/v1', '');
    if (denyPayments &&
        (path == '/pos/register' || path == '/order-loan/list')) {
      return http.Response('{}', 403);
    }
    if (req.url.host == 'api.github.com' ||
        path == '/pos/invoice-number' ||
        noRegister && path == '/pos/register')
      return http.Response('{}', 404);
    if (offline && path == '/order/get-available-stocks')
      return http.Response('{}', 503);
    if (path == '/order-loan/list') loanReads++;
    final data = switch (path) {
      '/company/ref' => [
        {'id': 'c', 'name': 'Demo'},
      ],
      '/branch/ref' => [
        {'id': 'b', 'name': 'Centech'},
      ],
      '/warehouse/ref/list' => [
        {'id': 'w', 'name': 'River Garden', 'branch_id': 'b'},
      ],
      '/order/get-available-stocks' => {'items': []},
      '/order/list' => invoices,
      '/pos/register' => {
        'entries': [
          {
            'id': 'first',
            'seq': 1,
            'orderId': 'sale',
            'kind': 'payment',
            'stamp': invoiceStamp(_sale),
            'branch': 'b',
            'amount': 4000,
            'method': 'cash',
            'day': '2026-12-30',
          },
        ],
      },
      '/order-loan/list' => [
        {
          'id': 'loan',
          'order_id': missingLoan ? 'other' : 'credit',
          'total_amount': '200',
          'paid_amount': '70',
          'balance': '130',
          'status_code': 'LOAN_ACTIVE',
        },
      ],
      _ => [],
    };
    return http.Response(
      jsonEncode({'data': data, 'status': 'success'}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

void main() {
  late Directory dir;
  late _ReportApi server;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('insights-balances-');
    server = _ReportApi();
  });
  tearDown(() => dir.deleteSync(recursive: true));
  Future<void> report(
    WidgetTester t,
    String outstanding,
    int unknown, {
    bool offline = false,
  }) async {
    t.view.physicalSize = const Size(1400, 920);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    server.offline = offline;
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(
      MaterialApp(
        home: PosShell(
          initialToken: 'test',
          accountId: 'one',
          draftDirectory: dir,
          reportClock: () => DateTime.utc(2026, 12, 30, 5),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Хяналт').first);
    await t.pumpAndSettle();
    expect(find.text('Бүх хүргэлт · Тулгах $unknown'), findsOneWidget);
    expect(find.text('₮$outstanding'), findsWidgets);
    expect(t.takeException(), isNull);
  }

  void cache(List<RecordRow> rows) {
    final target = Directory('${dir.path}/invoice-cache')
        .listSync()
        .whereType<File>()
        .single;
    InvoiceCache(target, 'one', 'b').save(rows);
  }

  Future<void> invoices(
    WidgetTester t, {
    bool offline = false,
    bool includeLoans = true,
  }) async {
    t.view.physicalSize = const Size(1440, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ZarlagaInvoicePage(
            key: UniqueKey(),
            accountId: 'one',
            branchId: 'b',
            directory: dir,
            apiToken: offline ? '' : 'test',
            offline: offline,
            allowSavedLoanBalances: includeLoans,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets(
    'Outgoing invoices keep reconciled balances offline only for authorized exact revisions',
    (t) async {
      await http.runWithClient(() async {
        await invoices(t);
        expect(find.text('₮60'), findsOneWidget);
        expect(find.text('₮130'), findsOneWidget);
        await invoices(t, offline: true);
        expect(find.text('₮60'), findsOneWidget);
        expect(find.text('₮130'), findsOneWidget);
        expect(server.loanReads, 1);
        await t.tap(find.text('Хүргэгдсэн · Төлбөр'));
        await t.pumpAndSettle();
        expect(find.text('Хэсэгчлэн (2)'), findsOneWidget);
        expect(find.text('Төлөөгүй (0)'), findsOneWidget);
        await invoices(t, offline: true, includeLoans: false);
        expect(find.text('₮60'), findsOneWidget);
        expect(find.text('₮130'), findsNothing);
        expect(find.text('Тулгах'), findsOneWidget);
        cache([
          {..._sale, 'updated_at': 'v2'},
          {..._loan, 'balance': 20, 'paid_amount': 180},
        ]);
        await invoices(t, offline: true);
        expect(find.text('₮60'), findsNothing);
        expect(find.text('₮20'), findsOneWidget);
        expect(find.text('Тулгах'), findsOneWidget);
        expect(find.text('Төлөөгүй'), findsNothing);
      }, () => MockClient(server.respond));
    },
  );

  testWidgets(
    'Order headers do not invent unpaid balances when the ledger and schedules fail',
    (t) async {
      await http.runWithClient(() async {
        await invoices(t);
        server.denyPayments = true;
        await invoices(t);
        expect(find.text('Тулгах'), findsNWidgets(2));
        expect(find.text('Төлөөгүй'), findsNothing);
        expect(find.text('Төлсөн болгох'), findsNothing);
        await invoices(t, offline: true);
        expect(find.text('Тулгах'), findsNWidgets(2));
        server.invoices = [
          {..._sale, 'is_paid': true},
          {..._loan, 'balance': 20, 'paid_amount': 180},
        ];
        await invoices(t);
        expect(find.text('Төлсөн'), findsOneWidget);
        expect(find.text('₮20'), findsOneWidget);
      }, () => MockClient(server.respond));
    },
  );

  testWidgets(
    'Reconcile partial POS and order loan payments once and use exact saved states offline',
    (t) async {
      await http.runWithClient(() async {
        await report(t, '190', 0);
        expect(find.text('₮40'), findsWidgets);
        await report(t, '190', 0, offline: true);
        expect(server.loanReads, 1);
        expect(find.text('₮40'), findsWidgets);
        cache([
          {..._sale, 'updated_at': 'v2'},
          _loan,
        ]);
        await report(t, '130', 1, offline: true);
        cache([
          {..._sale, 'is_paid': true},
          {..._loan, 'paid_amount': 180, 'balance': 20},
        ]);
        await report(t, '20', 0, offline: true);
        expect(server.loanReads, 1);
      }, () => MockClient(server.respond));
    },
  );
  testWidgets('Unknown ledger and unmatched loan never become full debt', (
    t,
  ) async {
    server.noRegister = true;
    server.missingLoan = true;
    await http.runWithClient(() async {
      await report(t, '0', 2);
      await report(t, '0', 2, offline: true);
    }, () => MockClient(server.respond));
  });
  testWidgets(
    'Loan-only till saves partial balances even without a payment register',
    (t) async {
      server.noRegister = true;
      server.invoices = [_loan];
      await http.runWithClient(() async {
        await report(t, '130', 0);
        await report(t, '130', 0, offline: true);
        expect(server.loanReads, 1);
      }, () => MockClient(server.respond));
    },
  );
}
