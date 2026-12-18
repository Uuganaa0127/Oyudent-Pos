import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/oyudent_api.dart';
import 'package:oyudent_pos/main.dart';

http.Response success(Object? data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': data})),
  200,
);

void main() {
  final api = LoanApi(OyudentApi('fixture'));
  final sample = PlatformFile(
    name: 'test.xlsx',
    size: 3,
    bytes: Uint8List.fromList([80, 75, 1]),
  );
  final row = <String, dynamic>{
    'id': 1,
    'version': 3,
    'name': 'Зээл А',
    'loanId': 'a',
    'dueDate': '2026-02-15',
    'amount': '200.10',
    'paidAmount': null,
  };

  test('Preview sends the workbook only once and commit uses only the preview token', () async {
    final calls = <String>[];
    await http.runWithClient(
      () async {
        final preview = await api.preview(sample);
        expect(preview.fresh, 1);
        expect(preview.loans.first['name'], 'Зээл А');
        expect(calls, ['preview']);
        expect((await api.commit(preview))['created'], 1);
        for (final change in [
          {
            'loans': [
              {'exists': true},
            ],
          },
          {
            'errors': ['invalid'],
          },
          {'token': ''},
        ]) {
          final rejected = TrackerPreview({...preview.data, ...change});
          expect(() => api.commit(rejected), throwsFormatException);
        }
        expect(calls, ['preview', 'commit']);
      },
      () => MockClient((req) async {
        expect(req.headers['Authorization'], 'Bearer fixture');
        calls.add(req.url.pathSegments.last);
        if (calls.last == 'preview') {
          expect(req.url.path, endsWith('/loan-tracker/import/preview'));
          expect(req.body, contains('name="file"; filename="test.xlsx"'));
          return success({
            'loans': [
              {'exists': false, 'name': 'Зээл А'},
              {'exists': true},
            ],
            'errors': [],
            'warnings': [],
            'token': 'preview-token',
          });
        }
        expect(req.url.path, endsWith('/loan-tracker/import/commit'));
        expect(jsonDecode(req.body), {'token': 'preview-token'});
        return success({'created': 1, 'skipped': 1});
      }),
    );
  });

  test('Excel payments need a version and exact amounts, stale writes are never retried', () async {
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

  test('Export preserves unconfirmed, confirmed zero and same-day rows across pages', () async {
    var repeat = false;
    await http.runWithClient(
      () async {
        final book = await api.exportBook();
        expect(book.rowCount, 3);
        expect(
          book.loans.first.rows.map((r) => r.received),
          unorderedEquals([null, 0]),
        );
        expect(book.loans.last.paid, 1234);
        expect(book.loans.map((l) => l.source).toSet(), hasLength(2));
        repeat = true;
        await expectLater(api.exportBook(), throwsFormatException);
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
                  {...row, 'loanId': 'b', 'id': 3, 'paidAmount': '12.34'},
                ],
        });
      }),
    );
  });

  test(
    'Order schedule edits and full payments have different payloads',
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
          );
          await expectLater(submit({'id': 1}, false), throwsFormatException);
          await expectLater(
            submit({...row, 'amount': 201}, false),
            throwsFormatException,
          );
          await expectLater(
            submit({...row, 'is_paid': true}, true),
            throwsFormatException,
          );
          await submit(row, true);
          await submit(row, false);
          expect(writes, {
            '/order-loan/pay': {
              'scheduleId': 1,
              'paidDate': '2025-03-01',
              'paidAmount': 200.1,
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

  test('Product template is public and upload contains both files and dry-run flags', () async {
    final client = OyudentApi('fixture');
    await http.runWithClient(
      () async {
        final bytes = await client.productTemplate();
        expect(bytes, [80, 75, 3, 4]);
        await client.upload(
          '/product/excel',
          files: {
            'file': sample,
            'images_zip': PlatformFile(
              name: 'images.zip',
              size: 4,
              bytes: bytes,
            ),
          },
          fields: {'dry_run': 'true', 'upsert': 'false'},
        );
      },
      () => MockClient((r) async {
        if (r.method == 'GET') {
          expect(
            r.url.toString(),
            'https://admin.oyudent.com/images/product_bulk_template.xlsx',
          );
          expect(r.headers.containsKey('authorization'), false);
          return http.Response.bytes([80, 75, 3, 4], 200);
        }
        expect(r.url.path, endsWith('/product/excel'));
        expect(r.headers['Authorization'], 'Bearer fixture');
        expect(
          r.body,
          contains(
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        );
        expect(r.body, contains('name="images_zip"; filename="images.zip"'));
        expect(r.body, contains('name="dry_run"\r\n\r\ntrue'));
        expect(r.body, contains('name="upsert"\r\n\r\nfalse'));
        return success({});
      }),
    );
  });
  testWidgets(
    'Account permissions and server tabs stay separate from local files',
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
                loanAccess: access,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tap('Зээл');
          expect(find.text('Зээл А'), findsOneWidget);
          expect(find.text('Excel серверт шалгах'), findsNothing);
          await tap('Төлөлт');
          expect(find.byTooltip('Төлөлт засах'), findsNothing);
          await tap('Өнөөдөр төлөх');
          expect(find.textContaining('Demo buyer'), findsOneWidget);
          await tap('Энэ компьютер');
          expect(find.text('Excel оруулах'), findsOneWidget);
        },
        () => MockClient((r) async {
          expect(r.method, 'GET');
          final path = r.url.path;
          if (path.endsWith('/summary')) return success({'unconfirmed': 2});
          if (path.endsWith('/due-today'))
            return success([
              {'company_name': 'Demo buyer', 'invoice_number': '123'},
            ]);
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
