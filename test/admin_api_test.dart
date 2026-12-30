import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';
import 'package:oyudent_pos/main.dart';

http.Response success(Object? data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': data})),
  200,
);

void main() {
  final api = LoanApi(OyudentApi('fixture'));
  test('Go due-today can return a successful null on an empty day', () async {
    await http.runWithClient(
      () async {
        expect(await api.orderList(today: true), isEmpty);
        await expectLater(api.orderList(), throwsFormatException);
      },
      () => MockClient((r) async {
        expect(r.method, 'GET');
        return success(null);
      }),
    );
    for (final body in [
      '{}',
      '{"status":"success"}',
      '{"data":null}',
      '{"status":"success","data":"bad"}',
    ]) {
      await http.runWithClient(() async {
        await expectLater(api.orderList(today: true), throwsFormatException);
      }, () => MockClient((_) async => http.Response(body, 200)));
    }
  });
  final row = <String, dynamic>{
    'id': 1,
    'version': 3,
    'name': 'Зээл А',
    'loanId': 'a',
    'dueDate': '2026-02-15',
    'amount': '200.10',
    'paidAmount': null,
  };

  test('Server schedules keep blanks, explicit nonpayment and actual dates distinct', () {
    final due = loanDate(loanToday().subtract(const Duration(days: 4)));
    final day = loanToday().subtract(const Duration(days: 2));
    final receipt = '${loanDate(day)}T00:00:00.000Z';
    final paid = serverInstallment({
      ...row,
      'dueDate': due,
      'paidAmount': '200.10',
      'paidDate': receipt,
    })!;
    expect(paid.open, 0);
    expect(paid.paidDate, day);
    expect(serverInstallment({...row, 'paidAmount': '50'})!.paidDate, isNull);
    final zero = serverInstallment({
      ...row,
      'dueDate': due,
      'paidAmount': 0,
      'paidDate': receipt,
    })!;
    final blank = serverInstallment({
      ...row,
      'dueDate': due,
      'paidAmount': null,
      'paidDate': receipt,
    })!;
    expect(zero.paidDate, isNull);
    expect(blank.paidDate, isNull);
    final loan = Loan('Fixture', [paid, zero, blank]);
    expect(loan.lastPaidDate, day);
    expect(loan.unverified(loanToday()), 1);
    expect(loan.overdue(loanToday()), 20010);
    expect(serverInstallment({...row, 'paidAmount': 201}), isNull);
    final order = {'amount': '200.10', 'due_date': due, 'paid_date': receipt};
    final closed = serverInstallment({...order, 'is_paid': true}, order: true)!;
    expect(closed.open, 0);
    expect(closed.paidDate, day);
    final unpaid = serverInstallment({
      ...order,
      'is_paid': false,
    }, order: true)!;
    expect(unpaid.received, 0);
    expect(unpaid.paidDate, isNull);
  });

  test('Server payments need a version and exact amounts, stale writes are never retried', () async {
    var posts = 0;
    await http.runWithClient(
      () async {
        for (final rows in [
          [row, row],
          [
            {...row, 'version': null},
          ],
          [
            {...row, 'amount': '1.00'},
          ],
        ]) {
          await expectLater(
            api.mark(rows, 'AMOUNT', '2025-01-01', '', amount: '12.34'),
            throwsFormatException,
          );
        }
        await expectLater(
          api.mark([row], 'AMOUNT', '2025-01-01', ' note ', amount: '12.34'),
          throwsException,
        );
        expect(posts, 1);
      },
      () => MockClient((req) async {
        posts++;
        expect(req.url.path, endsWith('/loan-tracker/payments/mark'));
        expect(jsonDecode(req.body), {
          'rows': [
            {'id': 1, 'version': 3},
          ],
          'action': 'AMOUNT',
          'paidDate': '2025-01-01',
          'note': 'note',
          'amount': '12.34',
        });
        return http.Response('{"message":"changed"}', 409);
      }),
    );
  });

  test('Server copy preserves unconfirmed, confirmed zero and same-day rows across pages', () async {
    var repeat = false;
    await http.runWithClient(
      () async {
        final book = await api.fetchBook();
        expect(book.rowCount, 3);
        expect(
          book.loans.first.rows.map((r) => r.received),
          unorderedEquals([null, 0]),
        );
        expect(book.loans.last.paid, 1234);
        expect(book.loans.last.lastPaidDate, DateTime.utc(2025, 11, 12));
        expect(book.loans.map((l) => l.source).toSet(), hasLength(2));
        repeat = true;
        await expectLater(api.fetchBook(), throwsFormatException);
      },
      () => MockClient((r) async {
        expect(r.url.path, endsWith('/loan-tracker/payments'));
        final first = r.url.queryParameters['page'] == '1';
        return success({
          'total': 3,
          'items': first
              ? [row]
              : [
                  {...row, 'id': repeat ? 1 : 2, 'paidAmount': 0},
                  {
                    ...row,
                    'loanId': 'b',
                    'id': 3,
                    'paidAmount': '12.34',
                    'paidDate': '2025-11-12T09:22:00Z',
                  },
                ],
        });
      }),
    );
  });

  test(
    'Order schedule edits, partial and full payments have different payloads',
    () async {
      final writes = <String, dynamic>{};
      await http.runWithClient(
        () async {
          Future<void> submit(LoanRow record, bool editing) => api.saveOrderRow(
            record,
            editing: editing,
            date: '2025-03-01',
            amount: '200.10',
            note: '',
            requestId: editing ? null : 'request',
          );
          await expectLater(submit({'id': 1}, false), throwsFormatException);
          await expectLater(
            submit({...row, 'amount': 300, 'paid_amount': '99.91'}, false),
            throwsFormatException,
          );
          await expectLater(
            submit({...row, 'amount': 200}, false),
            throwsFormatException,
          );
          for (final (paid, editing) in [
            (1, true),
            ('0.01', true),
            ('unknown', true),
            ('unknown', false),
            // The row owes 200.10, so nothing may already be received.
            ('0.01', false),
          ]) {
            await expectLater(
              submit({...row, 'is_paid': false, 'paid_amount': paid}, editing),
              throwsFormatException,
            );
          }
          await expectLater(
            submit({...row, 'is_paid': true}, true),
            throwsFormatException,
          );
          expect(writes, isEmpty);
          await submit({...row, 'amount': 190, 'paid_amount': 0}, true);
          await submit({
            ...row,
            'is_paid': false,
            'amount': 300,
            'paid_amount': '99.90',
          }, false);
          expect(writes, {
            '/order-loan/pay': {
              'scheduleId': 1,
              'paidDate': '2025-03-01',
              'paidAmount': 200.1,
              'requestId': 'request',
              'note': '',
            },
            '/order-loan/schedule/edit': {
              'scheduleId': 1,
              'dueDate': '2025-03-01',
              'amount': 200.1,
              'note': '',
            },
          });
        },
        () => MockClient((r) async {
          writes[r.url.path.replaceFirst('/admin/api/v1', '')] = jsonDecode(
            r.body,
          );
          return success({});
        }),
      );
    },
  );

  testWidgets(
    'Server receipt edits show the recorded date and require confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('oyudent-api-edit');
      addTearDown(() => dir.deleteSync(recursive: true));
      Future<void> tap(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'demo',
                draftDirectory: dir,
                reportClock: () => DateTime.utc(2026, 12, 27, 1),
                loanAccess: LoanAccess({
                  'roles': ['SUPER_ADMIN'],
                }),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tap(find.text('Зээл').first);
          await tap(find.text('Төлөлт').first);
          await tap(find.byTooltip('Төлөлт засах').first);
          expect(find.text('Төлсөн огноо  2025-11-12'), findsOneWidget);
          expect(find.text('Тэмдэглэл A'), findsOneWidget);
          await tap(find.text('Болих'));
          await tap(find.byTooltip('Төлөлт засах').last);
          expect(find.text('Төлсөн огноо  Сонгох'), findsOneWidget);
          expect(
            tester
                .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Серверт хадгалах'),
                )
                .onPressed,
            isNull,
          );
          await tap(find.text('Болих'));
        },
        () => MockClient((r) async {
          expect(r.method, 'GET');
          if (r.url.path.endsWith('/summary'))
            return success({'unconfirmed': 0});
          if (r.url.path.endsWith('/loan-tracker/loans'))
            return success({'total': 0, 'items': []});
          if (r.url.path.endsWith('/loan-tracker/payments')) {
            return success({
              'total': 2,
              'items': [
                {
                  ...row,
                  'paidAmount': '110',
                  'paidDate': '2025-11-12',
                  'note': 'Тэмдэглэл A',
                },
                {...row, 'id': 2, 'paidAmount': '30'},
              ],
            });
          }
          return success([]);
        }),
      );
    },
  );

  testWidgets(
    'Payments-only users open live payments and can retry a failed read',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('oyudent-live-payments');
      addTearDown(() => dir.deleteSync(recursive: true));
      final reads = <String>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'payments',
                draftDirectory: dir,
                reportClock: () => DateTime.utc(2026, 12, 27, 1),
                loanAccess: LoanAccess({
                  'perms': ['GET_API_V1_LOAN_TRACKER_PAYMENTS'],
                }),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Зээл').first);
          await tester.pumpAndSettle();
          expect(find.text('Серверийн гэрээ'), findsNothing);
          expect(find.textContaining('Tracker unavailable'), findsOneWidget);
          expect(find.text('Шинэ зээл'), findsNothing);
          expect(find.text('Энэ компьютер'), findsOneWidget);
          await tester.tap(find.byTooltip('Серверээс шинэчлэх'));
          await tester.pumpAndSettle();
          expect(find.text('Зээл А'), findsOneWidget);
          expect(find.text('Partial installment'), findsOneWidget);
          expect(find.text('Already settled'), findsNothing);
          expect(
            find.textContaining('огноо эсвэл үлдэгдэл зөрсөн'),
            findsNothing,
          );
          expect(find.byTooltip('Төлөлт засах'), findsNothing);
          expect(reads, ['payments', 'payments', 'payments']);
        },
        () => MockClient((r) async {
          if (!r.url.path.contains('/loan-tracker/')) return success([]);
          expect(r.method, 'GET');
          expect(r.headers['Authorization'], 'Bearer fixture');
          final today = loanDate(loanToday());
          final args = r.url.queryParameters;
          expect(args['page'], reads.length < 2 ? '1' : '2');
          expect(args['status'], 'ALL');
          expect(args['from'], today);
          expect(args['to'], today);
          reads.add(r.url.pathSegments.last);
          if (reads.length == 1) {
            return http.Response('{"message":"Tracker unavailable"}', 503);
          }
          return success({
            'items': [
              if (args['page'] == '1') ...[
                {...row, 'dueDate': today},
                {
                  ...row,
                  'id': 2,
                  'dueDate': today,
                  'name': 'Already settled',
                  'paidAmount': '200.10',
                },
              ] else
                {
                  ...row,
                  'id': 3,
                  'dueDate': today,
                  'name': 'Partial installment',
                  'paidAmount': '50',
                  'status': 'PARTIAL',
                },
            ],
            'total': 3,
          });
        }),
      );
    },
  );

  testWidgets(
    'Contracts-only roles see server dues first without payment reads or inferred installment amounts',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('oyudent-contracts');
      addTearDown(() => dir.deleteSync(recursive: true));
      final reads = <String>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'contracts',
                draftDirectory: dir,
                reportClock: () => DateTime.utc(2026, 12, 27, 1),
                loanAccess: LoanAccess({
                  'perms': ['GET_API_V1_LOAN_TRACKER_LOANS'],
                }),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Зээл').first);
          await tester.pumpAndSettle();
          expect(find.text('Өнөөдрийн гэрээ · Сервер'), findsOneWidget);
          expect(find.text('Live due'), findsOneWidget);
          expect(find.text('Partial with older arrears'), findsOneWidget);
          expect(find.text('Settled'), findsNothing);
          expect(find.text('Төлөлт'), findsNothing);
          expect(find.byKey(const ValueKey('loan-due-total')), findsNothing);
          await tester.tap(find.text('Серверийн гэрээ'));
          await tester.pumpAndSettle();
          expect(find.text('Settled'), findsOneWidget);
          expect(reads, ['DUE_TODAY', 'PARTIAL', 'ALL']);
        },
        () => MockClient((request) async {
          if (!request.url.path.contains('/loan-tracker/')) return success([]);
          expect(request.method, 'GET');
          expect(request.url.path, endsWith('/loan-tracker/loans'));
          final args = request.url.queryParameters;
          final mode = args['status']!;
          reads.add(mode);
          final day = mode == 'ALL' ? '' : loanDate(loanToday());
          expect(args['from'], day);
          expect(args['to'], day);
          return success({
            'total': 2,
            'items': [
              {
                'id': 1,
                'name': 'Live due',
                'nextDue': loanDate(loanToday()),
                'balance': 1500,
              },
              if (mode == 'PARTIAL')
                {
                  'id': 3,
                  'name': 'Partial with older arrears',
                  'nextDue': loanDate(
                    loanToday().subtract(const Duration(days: 5)),
                  ),
                  'balance': 2500,
                }
              else
                {
                  'id': 2,
                  'name': 'Settled',
                  'nextDue': loanDate(loanToday()),
                  'balance': 0,
                },
            ],
          });
        }),
      );
    },
  );

  testWidgets(
    'Unified and filtered contracts use one cached, permission-aware schedule',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('oyudent-api');
      addTearDown(() => dir.deleteSync(recursive: true));
      final access = LoanAccess({
        'perms': [
          'GET_API_V1_LOAN_TRACKER_LOANS',
          'GET_API_V1_LOAN_TRACKER_PAYMENTS',
          'GET_API_V1_LOAN_TRACKER_SUMMARY',
          'GET_API_V1_LOAN_TRACKER_LOANS_ID',
          'POST_API_V1_LOAN_TRACKER_IMPORT_PREVIEW',
        ],
      });
      expect(access.upload, false);
      expect(access.mark, false);
      expect(
        LoanAccess({
          'roles': ['SUPER_ADMIN'],
        }).upload,
        true,
      );
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label).first);
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: PosShell(
                initialToken: 'fixture',
                accountId: 'demo',
                draftDirectory: dir,
                reportClock: () => DateTime.utc(2026, 12, 27, 1),
                loanAccess: access,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tap('Зээл');
          expect(find.text('Зээл А'), findsOneWidget);
          final contracts = find.widgetWithText(ChoiceChip, 'Серверийн гэрээ');
          expect(tester.widget<ChoiceChip>(contracts).selected, isFalse);
          expect(
            tester
                .widget<ChoiceChip>(
                  find.widgetWithText(ChoiceChip, 'Өнөөдөр төлөх'),
                )
                .selected,
            isTrue,
          );
          expect(
            find.textContaining('Сүүлийн төлөлт   2025-11-12'),
            findsOneWidget,
          );
          expect(
            tester.getTopLeft(contracts).dx,
            lessThan(tester.getTopLeft(find.text('Төлөлт')).dx),
          );
          await tap('Энэ компьютер');
          expect(find.textContaining('Excel'), findsNothing);
          expect(find.text('Зээл А'), findsNothing);
          expect(find.byKey(const ValueKey('loan-sync')), findsOneWidget);
          await tap('Серверийн гэрээ');
          expect(find.text('Зээл А'), findsOneWidget);
          await tap('Зээл А');
          expect(
            find.textContaining('Төлсөн огноо 2025-11-12'),
            findsOneWidget,
          );
          expect(find.textContaining('хоног хэтэрсэн'), findsOneWidget);
          expect(
            tester
                .widgetList<Checkbox>(find.byType(Checkbox))
                .every((c) => c.onChanged == null),
            isTrue,
          );
          await tap('Зээл А');
          expect(find.textContaining('₮200.10'), findsWidgets);
          expect(find.text('Excel серверт шалгах'), findsNothing);
          await tap('Төлөлт');
          expect(find.byTooltip('Төлөлт засах'), findsNothing);
          await tap('Өнөөдөр төлөх');
          await tap('Өнөөдрийн захиалгыг харах');
          expect(find.textContaining('Demo buyer'), findsOneWidget);
          expect(find.textContaining('Settled buyer'), findsNothing);
          expect(find.textContaining('Paid by amount'), findsNothing);
          await tap('Энэ компьютер');
          expect(find.textContaining('Excel'), findsNothing);
        },
        () => MockClient((r) async {
          expect(r.method, 'GET');
          final path = r.url.path;
          if (path.endsWith('/summary')) return success({'unconfirmed': 2});
          if (path.endsWith('/due-today'))
            return success([
              {'company_name': 'Demo buyer', 'invoice_number': '123'},
              {
                'company_name': 'Settled buyer',
                'invoice_number': '321',
                'is_paid': true,
              },
              {
                'company_name': 'Paid by amount',
                'invoice_number': '99',
                'amount': 100,
                'paid_amount': 100,
              },
            ]);
          if (path.endsWith('/loan-tracker/loans/1')) {
            return success({
              'loan': {'name': 'Зээл А'},
              'schedules': [
                {
                  ...row,
                  'paidAmount': '200.10',
                  'paidDate': '2025-11-12',
                  'dueDate': '2025-11-30',
                },
                {...row, 'id': 2, 'paidAmount': 0, 'dueDate': '2025-12-31'},
              ],
            });
          }
          if (path.endsWith('/loan-tracker/loans'))
            return success({
              'items': [
                {'id': 'a', 'name': 'Зээл А'},
              ],
              'total': 1,
            });
          if (path.endsWith('/loan-tracker/payments'))
            return success({
              'items': [
                {
                  ...row,
                  'paidAmount': '200.10',
                  'paidDate': '2025-11-12',
                  'dueDate': '2025-11-30',
                },
                {...row, 'id': 2, 'paidAmount': 0, 'dueDate': '2025-12-31'},
              ],
              'total': 2,
            });
          if (path.contains('/loan-tracker/'))
            return success({
              'items': [row],
              'total': 1,
            });
          return success([]);
        }),
      );
    },
  );
}
