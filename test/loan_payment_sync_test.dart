import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_offline.dart';
import 'package:oyudent_pos/services/loan_snapshot.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';

const _company = '0f0e0d0c-1111-4222-8333-444455556666';

Loan _loan({String name = 'Test №1'}) => Loan(name, [
  Installment(
    DateTime.utc(2026, 1, 3),
    12345,
    received: 2500,
    paidDate: DateTime.utc(2026, 1, 1),
  ),
  Installment(DateTime.utc(2026, 2, 3), 20000),
]);

class _Tracker {
  final loans = <LoanRow>[], payments = <LoanRow>[];
  final uploads = <LoanRow>[], marks = <LoanRow>[];
  final links = <LoanRow>[];
  bool conflict = false, stale = false;
  void add(Loan loan) {
    final id = 'loan-${loans.length}';
    loans.add({'id': id, 'name': loan.name, 'companyId': loan.companyId});
    for (final r in loan.rows.reversed) {
      payments.add({
        'id': 'payment-${payments.length}',
        'version': 9,
        'loanId': id,
        'name': loan.name,
        'amount': loanAmountText(r.amount),
        'dueDate': loanDate(r.due),
        'paidAmount': r.received == null ? null : loanAmountText(r.received!),
        'paidDate': r.paidDate == null ? null : loanDate(r.paidDate!),
      });
    }
  }

  Future<http.Response> call(http.Request request) async {
    http.Response ok(Object data) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': data})),
      200,
    );
    final path = request.url.path.replaceFirst('/admin/api/v1', '');
    if (!path.startsWith('/loan-tracker/')) return ok([]);
    expect(request.headers['Authorization'], 'Bearer fixture');
    if (request.method == 'GET') {
      if (path == '/loan-tracker/summary') return ok({});
      expect(path, anyOf('/loan-tracker/loans', '/loan-tracker/payments'));
      final items = path.endsWith('/loans') ? loans : payments;
      return ok({'items': items, 'total': items.length});
    }
    final body = jsonDecode(utf8.decode(request.bodyBytes)) as LoanRow;
    if (path.endsWith('/company')) {
      final id = path.split('/')[3];
      links.add({'id': id, ...body});
      final loan = loans.singleWhere((r) => r['id'] == id);
      expect(loan.containsKey('companyId'), isTrue);
      expect(loan['companyId'], isNull);
      if (!stale) {
        loan['companyId'] = body['companyId'];
        for (final row in payments.where((r) => r['loanId'] == id)) {
          row['version']++;
          row['companyId'] = body['companyId'];
        }
      }
      return ok(true);
    }
    if (path == '/loan-tracker/contracts') {
      uploads.add(body);
      final contract = (body['contracts'] as List).single;
      add(_loan(name: contract['name']));
      return ok({
        'created': [contract['name']],
      });
    }
    expect(path, '/loan-tracker/payments/mark');
    marks.add(body);
    if (conflict) return http.Response('{"message":"stale"}', 409);
    final selected = (body['rows'] as List).single;
    final payment = payments.singleWhere((r) => r['id'] == selected['id']);
    expect(payment['version'], selected['version']);
    if (!stale) {
      payment['version']++;
      payment['paidAmount'] = body['action'] == 'PAID'
          ? payment['amount']
          : body['amount'];
      payment['paidDate'] = body['paidDate'];
    }
    return ok(true);
  }
}

void main() {
  for (final canRead in [true, false]) {
    testWidgets(
      canRead
          ? 'Contracts-only reader checks numbers even without payment permission'
          : 'Cashier without contract access can save a draft only',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 850);
        addTearDown(tester.view.reset);
        final dir = Directory.systemTemp.createTempSync('agreement-number-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final tracker = _Tracker();
        Future<void> tap(String label) async {
          final item = find.text(label).first;
          await tester.ensureVisible(item);
          await tester.tap(item);
          await tester.pumpAndSettle();
        }

        Future<void> type(String label, String value) async {
          final item = find.byKey(ValueKey(label));
          await tester.ensureVisible(item);
          await tester.enterText(item, value);
          await tester.pumpAndSettle();
        }

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MaterialApp(
                home: PosShell(
                  initialToken: 'fixture',
                  accountId: 'cashier',
                  draftDirectory: dir,
                  loanAccess: LoanAccess({
                    'perms': [if (canRead) 'GET_API_V1_LOAN_TRACKER_LOANS'],
                  }),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tap('Зээл');
            await tester.tap(find.byKey(const ValueKey('loan-tab-local')));
            await tester.pumpAndSettle();
            await tap('Шинэ зээл');
            await type('Гэрээний дугаар', 'C-17');
            await type('Зээлдэгчийн нэр', 'Local test');
            await type('Нийт үнэ (₮)', '900000');
            await tap('Хуваарь хянах');
            if (!canRead) {
              expect(
                tester
                    .widget<FilledButton>(
                      find.widgetWithText(FilledButton, 'Баталж бүртгэх'),
                    )
                    .onPressed,
                isNull,
              );
              await tap('Ноорог хадгалах');
              expect(find.text('Зээлийн ноорог (1)'), findsOneWidget);
              expect(tracker.uploads, isEmpty);
              return;
            }
            tracker.add(_loan(name: 'Unrelated buyer №c-17'));
            await tap('Баталж бүртгэх');
            expect(find.text(loanNumberInUse), findsOneWidget);
            expect(
              find.byKey(const ValueKey('recent-agreement-word')),
              findsNothing,
            );
            await tap('Засах');
            await type('Гэрээний дугаар', 'C-18');
            await tap('Хуваарь хянах');
            await tap('Баталж бүртгэх');
            expect(
              find.byKey(const ValueKey('recent-agreement-word')),
              findsOneWidget,
            );
            expect(tracker.uploads, isEmpty);
            expect(tester.takeException(), isNull);
          },
          () => MockClient((r) async {
            if (r.url.path.endsWith('/branch/ref')) {
              return http.Response(
                '{"data":[{"id":"a","name":"Branch"}]}',
                200,
              );
            }
            return tracker.call(r);
          }),
        );
      },
    );
  }

  testWidgets(
    'Read-only access leaves local contracts queued and never records a full sync',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 720);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-restricted-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tracker = _Tracker();
      final key = base64Url.encode(utf8.encode(jsonEncode(['cashier'])));
      final file = File('${dir.path}/loan-tracker/$key.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(LoanBook([_loan()])));
      await http.runWithClient(
        () async {
          await t.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'cashier',
                draftDirectory: dir,
                loanAccess: LoanAccess({
                  'perms': [
                    'GET_API_V1_LOAN_TRACKER_LOANS',
                    'GET_API_V1_LOAN_TRACKER_PAYMENTS',
                  ],
                }),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(find.text('Гэрээ 1'), findsOneWidget);
          await t.tap(find.byKey(const ValueKey('sync-all')));
          await t.pumpAndSettle();
          expect(find.textContaining('Гэрээ илгээх эрх дутуу'), findsOneWidget);
          await t.tap(find.byKey(const ValueKey('sync-all-confirm')));
          await t.pumpAndSettle();
          expect(find.text('Шалгах зүйл байна'), findsOneWidget);
          expect(tracker.uploads, isEmpty);
          expect(
            LoanBook.restore(file.readAsStringSync()).loans.single.serverId,
            isNull,
          );
          final log = File('${dir.path}/sync-history/$key.json');
          final saved = jsonDecode(log.readAsStringSync());
          expect(saved['attempt'], isNotNull);
          expect(saved['lastSuccess'], isNull);
          expect(saved['issues'], isNotEmpty);
        },
        () => MockClient((r) async {
          if (r.url.path.endsWith('/branch/ref'))
            return http.Response('{"data":[{"id":"a","name":"Branch"}]}', 200);
          return tracker.call(r);
        }),
      );
    },
  );
  testWidgets(
    'Bottom sync sends the offline payment once and refreshes the saved book',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 720);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('bottom-loan-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tracker = _Tracker()..add(_loan());
      final key = base64Url.encode(utf8.encode(jsonEncode(['cashier'])));
      final file = File('${dir.path}/loan-tracker/$key.json')
        ..parent.createSync(recursive: true);
      await http.runWithClient(
        () async {
          final server = LoanApi(OyudentApi('fixture'));
          final initial = (await LoanSnapshot.fetch(server))
              .merge(LoanBook([]));
          final loan = initial.loans.single;
          final after = queueLoanPayment(
            initial,
            loan,
            loan.rows.first,
            loan.rows.first.amount,
            loanToday(),
          );
          file.writeAsStringSync(jsonEncode(after));
          await t.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'cashier',
                loanAccess: LoanAccess({'roleCode': 'SUPER_ADMIN'}),
                draftDirectory: dir,
                reportClock: () => DateTime.utc(2026, 12, 27, 1),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(tracker.marks, isEmpty);
          for (var i = 0; i < 2; i++) {
            await t.tap(find.byKey(const ValueKey('sync-all')));
            await t.pumpAndSettle();
            await t.tap(find.byKey(const ValueKey('sync-all-confirm')));
            await t.pumpAndSettle();
            expect(find.text('Синк дууслаа'), findsOneWidget);
            await t.tap(find.text('Хаах'));
            await t.pumpAndSettle();
            expect(tracker.marks, hasLength(1));
            final saved = LoanBook.restore(file.readAsStringSync());
            expect(saved.pending, isEmpty);
            expect(saved.loans.single.rows.first.received, 12345);
          }
        },
        () => MockClient((r) async {
          if (r.url.path.endsWith('/branch/ref'))
            return http.Response('{"data":[{"id":"a","name":"Branch"}]}', 200);
          return tracker.call(r);
        }),
      );
    },
  );
  Future<void> online(_Tracker tracker, Future<void> Function(LoanApi) run) =>
      http.runWithClient(
        () => run(LoanApi(OyudentApi('fixture'))),
        () => MockClient(tracker.call),
      );

  test('Background refresh never links another local contract, even when identical', () async {
    final tracker = _Tracker()
      ..add(_loan())
      ..add(_loan(name: 'Second'));
    final loan = _loan()..serverId = 'loan-0';
    final other = _loan(name: 'Second');
    final book = LoanBook([loan, other]);
    await online(tracker, (api) async {
      final refreshed = await api.syncBook(book, submitted: const {});
      expect(refreshed.loans.last.serverId, isNull);
      final prepared = (await api.preparePayment(book, loan, loan.rows.first))!;
      expect(prepared.row['id'], 'payment-1');
      expect(tracker.uploads, isEmpty);
      expect(tracker.marks, isEmpty);
    });
  });

  test(
    'Reject ambiguous, stale, unversioned and differently owned schedules',
    () async {
      for (final fault in [
        'sameName',
        'company',
        'otherReceipt',
        'version',
        'sameSlot',
        'repeatedId',
      ]) {
        final tracker = _Tracker()..add(_loan());
        final loan = _loan();
        switch (fault) {
          case 'sameName':
            tracker.add(_loan());
          case 'company':
            tracker.loans.single['companyId'] = 'unrelated';
          case 'otherReceipt':
            tracker.payments.first['paidAmount'] = '0';
          case 'version':
            tracker.payments.last.remove('version');
          case 'sameSlot':
            loan.rows.add(loan.rows.first);
          case 'repeatedId':
            tracker.payments.first['id'] = tracker.payments.last['id'];
        }
        await online(tracker, (api) async {
          await expectLater(
            api.preparePayment(
              LoanBook([loan]),
              loan,
              loan.rows.first,
              allowUpload: true,
            ),
            throwsFormatException,
            reason: fault,
          );
          expect(tracker.uploads, isEmpty);
          expect(tracker.marks, isEmpty);
        });
      }
    },
  );

  test('Word contracts use only the approved workbook, even when JSON is permitted', () async {
    final tracker = _Tracker();
    final draft = LoanDraft(
      id: 'docx-fixture',
      contractNumber: '1',
      borrower: 'Test',
      agreementDate: DateTime.utc(2025, 12, 3),
      total: 32345,
      months: 2,
      firstDue: DateTime.utc(2026, 1, 3),
      customRows: _loan().rows,
    );
    final loan = Loan(draft.source, draft.rows, agreement: draft)
      ..companyId = _company;
    final book = LoanBook([loan]);
    await online(tracker, (api) async {
      expect(
        await api.preparePayment(
          book,
          loan,
          loan.rows.first,
          allowUpload: true,
          uploadWord: () async => false,
        ),
        isNull,
      );
      expect(tracker.loans, isEmpty);
      final prepared = (await api.preparePayment(
        book,
        loan,
        loan.rows.first,
        allowUpload: true,
        uploadWord: () async {
          tracker.add(Loan(loan.source, loan.rows));
          return true;
        },
        approveCompanyLink: () async => true,
      ))!;
      expect(prepared.book.loans.single.serverId, 'loan-0');
      expect(prepared.book.loans.single.companyId, _company);
      expect(tracker.links.single, {'id': 'loan-0', 'companyId': _company});
      expect(prepared.row['id'], 'payment-1');
      expect(prepared.row['version'], 10);
      expect(tracker.uploads, isEmpty);
      expect(tracker.marks, isEmpty);
    });
  });

  test('Approved workbook links only the verified contract, once and without payment', () async {
    final tracker = _Tracker()
      ..add(_loan())
      ..add(_loan(name: 'Other'));
    final loan = _loan()..companyId = _company;
    await online(tracker, (api) async {
      await expectLater(
        api.linkVerifiedCompany(loan, expectedServerId: 'loan-1'),
        throwsFormatException,
      );
      expect(tracker.links, isEmpty);
      expect(await api.linkVerifiedCompany(loan), 'loan-0');
      expect(await api.linkVerifiedCompany(loan), 'loan-0');
      expect(tracker.links.single, {'id': 'loan-0', 'companyId': _company});
      expect(tracker.loans.last['companyId'], isNull);
      expect(tracker.marks, isEmpty);
      expect(tracker.uploads, isEmpty);
    });
  });

  test('Missing link permission, missing owner, conflicting data or failed verification blocks payment', () async {
    for (final fault in [
      'permission',
      'omitted',
      'conflict',
      'receipt',
      'raced',
      'stale',
    ]) {
      final tracker = _Tracker()..add(_loan());
      final loan = _loan()..companyId = _company;
      final book = LoanBook([loan]);
      final contract = tracker.loans.single;
      if (fault == 'omitted') contract.remove('companyId');
      if (fault == 'conflict') contract['companyId'] = 'other';
      if (fault == 'receipt') tracker.payments.first['paidAmount'] = '0';
      if (fault == 'stale') tracker.stale = true;
      var prompted = false;
      await online(tracker, (api) async {
        await expectLater(
          api.preparePayment(
            book,
            loan,
            loan.rows.first,
            approveCompanyLink: fault == 'permission'
                ? null
                : () async {
                    prompted = true;
                    if (fault == 'raced') contract['companyId'] = 'other';
                    return true;
                  },
          ),
          throwsFormatException,
          reason: fault,
        );
        expect(prompted, fault == 'raced' || fault == 'stale', reason: fault);
        if (fault == 'omitted') {
          final fresh = await api.syncBook(book, sendLinks: true);
          expect(fresh.loans.single.serverId, isNull);
        }
        expect(tracker.links.length, fault == 'stale' ? 1 : 0, reason: fault);
        expect(tracker.marks, isEmpty);
        expect(tracker.uploads, isEmpty);
        expect(loan.serverId, isNull);
        expect(loan.rows.first.received, 2500);
      });
    }
  });

  test('Conflict or stale readback never retries the mark or edits the local receipt', () async {
    for (final conflict in [true, false]) {
      final tracker = _Tracker()
        ..add(_loan())
        ..conflict = conflict
        ..stale = !conflict;
      final loan = _loan();
      await online(tracker, (api) async {
        final prepared = (await api.preparePayment(
          LoanBook([loan]),
          loan,
          loan.rows.first,
        ))!;
        final write = api.mark([prepared.row], 'PAID', '2026-01-03', '');
        if (conflict) {
          await expectLater(write, throwsA(isA<OyudentApiException>()));
        } else {
          final expected = (await write)!;
          await expectLater(
            api.refreshPayment(prepared.book, prepared.row, expected: expected),
            throwsFormatException,
          );
          // A different cashier updated this row during the readback.
          tracker.payments.last['version'] = 10;
          tracker.payments.last['paidAmount'] = '60.00';
          await expectLater(
            api.refreshPayment(prepared.book, prepared.row, expected: expected),
            throwsFormatException,
          );
        }
        expect(tracker.marks, hasLength(1));
        expect(tracker.uploads, isEmpty);
        expect(prepared.book.loans.single.rows.first.received, 2500);
      });
    }
  });

  testWidgets(
    'Paid survives offline restart and manual sync sends only the selected payment once',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1480, 1080);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('pos-payment-sync-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final key = base64Url.encode(utf8.encode(jsonEncode(['one'])));
      final file = File('${dir.path}/loan-tracker/$key.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(LoanBook([_loan(name: 'Other №2')])));
      LoanBook saved() => LoanBook.restore(file.readAsStringSync());
      Loan linked() => saved().loans.singleWhere((l) => l.serverId == 'loan-0');
      final tracker = _Tracker()..add(_loan()..companyId = _company);
      var connected = true;
      final offlineTrackerRequests = <String>[];
      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder);
        await t.pump();
        await t.tap(finder);
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
      }

      Future<void> openLoans() async {
        await t.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: PosShell(
              accountId: 'one',
              initialToken: 'fixture',
              loanAccess: LoanAccess({'roleCode': 'SUPER_ADMIN'}),
              draftDirectory: dir,
              reportClock: () => DateTime.utc(2026, 12, 27, 1),
            ),
          ),
        );
        await t.pumpAndSettle();
        await tap(find.text('Зээл').first);
        await t.pumpAndSettle();
      }

      Future<void> syncOnlyPayments() async {
        await tap(find.byKey(const ValueKey('loan-sync')));
        final other = find.widgetWithText(CheckboxListTile, 'Other №2');
        expect(t.widget<CheckboxListTile>(other).value, isTrue);
        await tap(other);
        expect(t.widget<CheckboxListTile>(other).value, isFalse);
        await tap(find.byKey(const ValueKey('loan-upload-confirm')));
        await t.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await openLoans();
          expect(saved().lastSyncedAt, isNotNull);
          expect(linked().companyId, _company);
          expect(linked().rows.first.serverId, 'payment-1');
          expect(linked().rows.first.version, 9);
          await tap(find.text('Test №1'));
          final paid = find.byType(Checkbox).first;
          await tap(paid);
          await tap(find.text('Болих'));
          expect(saved().pending, isEmpty);
          expect(linked().rows.first.received, 2500);
          await tap(paid);
          await tap(find.text('Хадгалах'));
          expect(saved().pending.single.original.received, 2500);
          expect(saved().pending.single.payment.received, 12345);
          expect(linked().rows.first.paidDate, loanToday());
          expect(tracker.marks, isEmpty);
          expect(tracker.uploads, isEmpty);
          expect(tracker.links, isEmpty);

          // Rebuild the entire shell with the network unavailable. No tracker
          // read or automatic write is needed to recover the queued receipt.
          connected = false;
          await openLoans();
          expect(find.text('Синк хүлээж байна'), findsOneWidget);
          expect(saved().pending.single.attempted, isFalse);
          expect(linked().rows.first.received, 12345);
          expect(offlineTrackerRequests, isEmpty);
          connected = true;
          await syncOnlyPayments();
          expect(tracker.marks.single, {
            'rows': [
              {'id': 'payment-1', 'version': 9},
            ],
            'action': 'PAID',
            'paidDate': loanDate(loanToday()),
            'note': '',
          });
          expect(saved().pending, isEmpty);
          expect(linked().rows.first.received, 12345);
          expect(linked().rows.first.version, 10);
          expect(linked().rows.first.paidDate, loanToday());
          expect(linked().rows.last.received, isNull);
          await syncOnlyPayments();
          expect(tracker.marks, hasLength(1));
          expect(tracker.uploads, isEmpty);
          expect(tracker.links, isEmpty);
          expect(
            saved().loans.singleWhere((l) => l.name == 'Other №2').serverId,
            isNull,
          );
        },
        () => MockClient((request) async {
          if (!connected) {
            if (request.url.path.contains('/loan-tracker/')) {
              offlineTrackerRequests.add(request.url.path);
            }
            throw http.ClientException('offline');
          }
          return tracker.call(request);
        }),
      );
    },
  );
}
