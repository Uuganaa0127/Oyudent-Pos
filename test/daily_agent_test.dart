import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/daily_agent.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/payment_register.dart';

void main() {
  const day = '2026-12-27';

  group('Daily agent', () {
    late Directory root;
    late Directory share;
    late DateTime now;
    late List<String> generated;

    DailyAgent start() => DailyAgent(
      settings: File('${root.path}/settings.json'),
      local: Directory('${root.path}/reports'),
      account: 'private-user',
      machine: 'private-machine',
      clock: () => now,
    )..initialize();

    Future<RecordRow> build(String date) async {
      generated.add(date);
      return {'branches': []};
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync('daily-agent-test');
      share = Directory('${root.path}/main-computer');
      now = DateTime.utc(2026, 12, 27, 10);
      generated = [];
    });

    tearDown(() => root.deleteSync(recursive: true));

    test(
      'generates at 18:00 UTC+8 exactly once across ticks and restarts',
      () async {
        now = DateTime.utc(2026, 12, 27, 9, 59, 59);
        final agent = start();
        await agent.run(build);
        expect(generated, isEmpty);
        expect(agent.nextDay, day);

        now = now.add(const Duration(seconds: 1));
        await agent.run(build);
        await agent.run(build);
        await start().run(build);
        expect(generated, [day]);
        expect(agent.nextDay, '2026-12-28');
        expect(agent.lastSaved, day);
        expect(agent.lastCopied, isNull);
        expect(agent.pending, 0);
        final text = agent.report(day).readAsStringSync();
        expect(text, isNot(contains('private-user')));
        expect(text, isNot(contains('private-machine')));
        expect(jsonDecode(text), {
          'branches': [],
          'schema': 'oyudent-daily-1',
          'date': day,
          'source': agent.source,
          'generatedUtc': now.toIso8601String(),
          'timeZone': 'Asia/Ulaanbaatar',
          'currency': 'MNT',
          'minorUnitsPerMnt': 100,
        });
      },
    );

    test('catches up through yesterday before 18:00 and retries only missing reports', () async {
      now = DateTime.utc(2026, 12, 31, 9);
      start();
      now = DateTime.utc(2027, 1, 3, 9);
      final agent = start();
      await agent.run((date) async {
        if (date == '2027-01-01') throw const SocketException('offline');
        return build(date);
      });
      expect(generated, ['2026-12-31', '2027-01-02']);
      expect(agent.nextDay, '2027-01-03');
      expect(agent.pending, 1);
      expect(agent.issue, isNotNull);

      generated.clear();
      final resumed = start();
      await resumed.run(build);
      expect(generated, ['2027-01-01']);
      expect(resumed.lastSaved, '2027-01-02');
      expect(resumed.pending, 0);
      expect(resumed.issue, isNull);
    });

    test(
      'missing share keeps a durable copy and restart retries the exact bytes',
      () async {
        final agent = start()..configure(active: true, folder: share.path);
        await agent.run(build);
        expect(share.existsSync(), isFalse);
        expect(agent.pending, 1);
        expect(agent.lastSaved, day);
        expect(agent.lastCopied, isNull);
        expect(agent.issue, isNotNull);
        final bytes = agent.report(day).readAsBytesSync();

        now = now.add(const Duration(hours: 2));
        share.createSync();
        final resumed = start();
        expect(resumed.pending, 1);
        expect(resumed.destination, share.path);
        await resumed.run(build);
        await start().run(build);
        expect(generated, [day]);
        expect((share.listSync().single as File).readAsBytesSync(), bytes);
        expect(resumed.issue, isNull);
        expect(start().lastCopied, day);
        expect(start().pending, 0);
      },
    );

    test(
      'changing the recipient drops queued copies for the old destination',
      () async {
        final agent = start()..configure(active: true, folder: share.path);
        await agent.run(build);
        final other = Directory('${root.path}/new-share')..createSync();
        agent.configure(active: true, folder: other.path);
        await start().run(build);
        expect(other.listSync(), isEmpty);
        expect(start().pending, 0);
        expect(agent.report(day).existsSync(), isTrue);
      },
    );

    test('new recipient gets current sales while older generation failures stay local', () async {
      final agent = start()..configure(active: true, folder: share.path);
      await agent.run((_) async => throw const SocketException('offline'));
      expect(agent.pending, 1);
      now = DateTime.utc(2026, 12, 29, 10);
      final next = Directory('${root.path}/next')..createSync();
      agent.configure(active: true, folder: next.path);
      final resumed = start();
      await resumed.run(build);
      expect(resumed.report(day).existsSync(), isTrue);
      expect(resumed.report('2026-12-28').existsSync(), isTrue);
      expect(resumed.pending, 0);
      final saved = next.listSync().single as File;
      expect(jsonDecode(saved.readAsStringSync())['date'], '2026-12-29');
    });

    test(
      'off survives a restart and enabling skips days while disabled',
      () async {
        start().configure(active: false, folder: null);
        now = DateTime.utc(2026, 12, 30, 10);
        final agent = start();
        expect(agent.enabled, isFalse);
        await agent.run(build);
        expect(generated, isEmpty);
        agent.configure(active: true, folder: null);
        await start().run(build);
        expect(generated, ['2026-12-30']);
      },
    );

    test(
      'overlapping runs and sign-out cannot publish a stale report',
      () async {
        final agent = start();
        final waiting = Completer<RecordRow>();
        final work = agent.run((_) => waiting.future);
        expect(agent.busy, isTrue);
        await agent.run(build);
        agent.stopped = true;
        waiting.complete({'branches': []});
        await work;
        expect(generated, isEmpty);
        expect(agent.busy, isFalse);
        expect(agent.report(day).existsSync(), isFalse);
        await start().run(build);
        expect(generated, [day]);
      },
    );
  });

  test(
    'business date prefers the invoice date and handles UTC midnight rollover',
    () {
      expect(
        reportInvoiceDay({
          'invoice_date': day,
          'created_at': '2026-12-28T16:00:00Z',
        }),
        day,
      );
      expect(
        reportInvoiceDay({'created_at': '2026-12-26T15:59:59Z'}),
        '2026-12-26',
      );
      expect(reportInvoiceDay({'created_at': '2026-12-26T16:00:00Z'}), day);
      expect(reportInvoiceDay({'created_at': '2026-12-27 23:00:00'}), day);
      expect(reportInvoiceDay({'invoice_date': '2026/12/27'}), day);
      expect(reportInvoiceDay({'invoice_date': '2026.1.7'}), '2026-01-07');
      expect(
        reportInvoiceDay({'invoice_date': '2026-01-07T23:00:00Z'}),
        '2026-01-07',
      );
      expect(
        reportInvoiceDay({'invoice_date': '2026-1-7 10:00:00'}),
        '2026-01-07',
      );
      expect(reportInvoiceDay({'invoice_date': '2026-02-30'}), isNull);
    },
  );

  test('exports only selected sales fields and separates delivery from actual collections', () {
    const delivered = 'ORDER_STATUS_DELIVERED';
    RecordRow sale(
      Object? gross,
      InvoicePayment payment, {
      String status = delivered,
    }) => dailyInvoice(
      {
        'id': '1',
        'invoice_number': '2026-001/001/01',
        'company_name': 'Clinic',
        'status_code': status,
        'total_gross': gross,
        'contact_phone_number': 'private-phone',
        'vat_bank_account_number': 'private-account',
        'note': 'private-note',
        'staff': {'name': 'private-user'},
      },
      payment,
      [
        {
          'product_name': 'Resin',
          'variant_code': 'A',
          'quantity': 2,
          'unit_price': '12.75',
          'serial_number': 'private-serial',
        },
      ],
    );

    final invoices = [
      sale('100.25', const InvoicePayment(PaymentState.paid)),
      sale(
        '250.75',
        const InvoicePayment(PaymentState.partial, remaining: 12550),
      ),
      sale(50, const InvoicePayment(PaymentState.unpaid)),
      sale(null, InvoicePayment.unknown),
      sale(
        999,
        const InvoicePayment(PaymentState.unpaid),
        status: 'ORDER_STATUS_PENDING',
      ),
    ];
    expect(invoices.first, {
      'id': '1',
      'number': '2026-001/001/01',
      'customer': 'Clinic',
      'delivery': delivered,
      'loan': false,
      'payment': 'paid',
      'gross': 10025,
      'outstanding': 0,
      'items': [
        {
          'product': 'Resin',
          'variant': 'A',
          'quantity': '2',
          'unitPrice': 1275,
        },
      ],
    });

    RecordRow receipt(
      String id,
      int amount, {
      String branch = 'c',
      String date = day,
    }) => {
      'kind': 'payment',
      'id': id,
      'order': 'order-$id',
      'number': 'invoice-$id',
      'branch': branch,
      'day': date,
      'amount': amount,
      'method': 'bank',
      'bankNumber': 'private-number',
      'actor': 'private-cashier',
    };
    final report = dailyBranch(
      id: 'c',
      name: 'Centech',
      day: day,
      invoices: invoices,
      transfers: 1,
      cancelled: 2,
      register: RegisterSnapshot([
        receipt('active', 12525),
        receipt('other', 100, branch: 'o'),
        receipt('old', 100, date: '2026-12-26'),
        receipt('voided', 100),
        {'kind': 'reverse', 'target': 'voided'},
        {'kind': 'close', 'branch': 'c', 'day': day},
      ]),
    );
    expect(report['delivered'], 4);
    expect(report['unfinished'], 1);
    expect(report['transfers'], 1);
    expect(report['cancelledOrReturned'], 2);
    expect(report['deliveredGross'], 40100);
    expect(report['knownOutstanding'], 17550);
    expect(report['grossUnknown'], 1);
    expect(report['balanceUnknown'], 1);
    expect(report['paymentCounts'], {
      'paid': 1,
      'partial': 1,
      'unpaid': 1,
      'unknown': 1,
    });
    expect(report['collected'], {'cash': 0, 'bank': 12525, 'card': 0});
    expect(report['closed'], isTrue);
    expect(report['receipts'], [
      {
        'id': 'active',
        'invoice': 'invoice-active',
        'amount': 12525,
        'method': 'bank',
      },
    ]);
    expect(jsonEncode(report), isNot(contains('private-')));
  });

  test('loan totals distinguish cumulative paid, scheduled, overdue and unverified', () {
    final today = DateTime.utc(2026, 12, 27);
    final book = LoanBook([
      Loan('private-borrower', [
        Installment(
          DateTime.utc(2026, 10, 27),
          50000,
          received: 10000,
          paidDate: today,
        ),
        Installment(DateTime.utc(2026, 11, 27), 30000),
        Installment(today, 20000, received: 0),
        Installment(DateTime.utc(2027, 1, 27), 10000),
      ]),
      Loan('other', [
        Installment(DateTime.utc(2026, 11, 10), 10000, received: 10000),
      ]),
    ]);
    expect(dailyLoans(book, day, today), {
      'scheduledForDay': 20000,
      'asOf': day,
      'loans': 2,
      'recordedPaid': 20000,
      'recordedBalance': 100000,
      'confirmedOverdue': 40000,
      'unverifiedInstallments': 1,
    });
  });
}
