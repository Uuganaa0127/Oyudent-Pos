import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/messenger_vault.dart';

class MemoryPages implements MessengerCredentialStore {
  final saved = <String, Uint8List>{};
  @override
  void remove(String key) => saved.remove(key);
  @override
  Uint8List? read(String key) =>
      saved.containsKey(key) ? Uint8List.fromList(saved[key]!) : null;
  @override
  void write(String key, Uint8List value) =>
      saved[key] = Uint8List.fromList(value);
}

class InboxFixture {
  final vault = MemoryPages();
  final posts = <String>[];
  String incoming = 'Do you have Filtek Flowable A2? How much?';
  int revision = 1;
  int centechRevision = 1;
  final repliesByPage = <String, String>{};
  final alertPolls = <String>[];
  final openedThreads = <String>[];
  int refreshes = 0;
  bool expired = false;
  Completer<void>? slowStock;
  final now = DateTime.now().toUtc().subtract(const Duration(minutes: 2));

  http.Response _ok(Object data) => http.Response.bytes(
    utf8.encode(jsonEncode(data)),
    200,
    headers: {'Content-Type': 'application/json; charset=utf-8'},
  );

  Future<http.Response> request(http.Request request) async {
    final uri = request.url;
    if (uri.host == 'api.github.com') return http.Response('', 404);
    if (uri.host == 'graph.facebook.com') {
      final path = uri.path;
      final auth = request.headers['Authorization'];
      expect(auth, anyOf('Bearer mock-oyudent', 'Bearer mock-centech'));
      final first = auth == 'Bearer mock-oyudent';
      final id = first ? '101' : '102';
      final name = first ? 'Oyudent' : 'Centech';
      final currentRevision = first ? revision : centechRevision;
      final when = now
          .add(Duration(seconds: currentRevision - 1))
          .subtract(Duration(hours: expired ? 25 : 0))
          .toIso8601String();
      final reply = repliesByPage[id];
      final replyTime = now.add(const Duration(minutes: 1)).toIso8601String();
      List<Map<String, dynamic>> recent({required bool withText}) => [
        if (reply != null)
          {
            'id': 'reply',
            'created_time': replyTime,
            'from': {'id': id},
            'to': {
              'data': [
                {'id': '756'},
              ],
            },
            if (withText) 'message': reply,
          },
        {
          'id': 'client-$currentRevision',
          'created_time': when,
          'from': {'id': '756'},
          'to': {
            'data': [
              {'id': id},
            ],
          },
          if (withText) 'message': incoming,
        },
      ];
      if (path == '/v27.0/me')
        return _ok({'id': id, 'name': name, 'category': 'Retail'});
      if (path == '/v27.0/$id/conversations') {
        final fields = uri.queryParameters['fields'] ?? '';
        final metadataOnly = fields.contains('messages.limit(5)');
        if (metadataOnly) {
          expect(request.method, 'GET');
          expect(fields, isNot(matches(RegExp(r'\bmessage\b'))));
          alertPolls.add(id);
        } else {
          refreshes++;
        }
        return _ok({
          'data': [
            {
              'id': 't_$id',
              'updated_time': reply == null ? when : replyTime,
              'participants': {
                'data': [
                  {'id': id, 'name': name},
                  {'id': '756', 'name': 'Номин Э.'},
                ],
              },
              'messages': {
                'data': metadataOnly
                    ? recent(withText: false)
                    : recent(withText: true).take(1).toList(),
              },
            },
          ],
        });
      }
      if (path == '/v27.0/t_$id/messages') {
        openedThreads.add('t_$id');
        return _ok({'data': recent(withText: true)});
      }
      if (path == '/v27.0/$id/messages' && request.method == 'POST') {
        final data = jsonDecode(utf8.decode(request.bodyBytes));
        expect(data['recipient']['id'], '756');
        expect(data['messaging_type'], 'RESPONSE');
        posts.add(data['message']['text']);
        repliesByPage[id] = posts.last;
        return _ok({'recipient_id': '756', 'message_id': 'reply'});
      }
      fail('Unexpected Meta operation');
    }
    expect(request.method, 'GET');
    expect(request.headers['Authorization'], 'Bearer fixture');
    final branch = uri.queryParameters['branch_id'];
    final path = uri.path.replaceFirst('/admin/api/v1', '');
    if (path == '/order/get-available-stocks' && slowStock != null)
      await slowStock!.future;
    final data = switch (path) {
      '/branch/ref' => [
        {'name': 'Oyudent', 'id': 'o'},
        {'name': 'Centech', 'id': 'c'},
      ],
      '/order/get-available-stocks' => [
        for (final wh in ['River Garden', 'Oimon'])
          {
            'warehouse_id': wh,
            'warehouse_name': wh,
            'product_name': 'Filtek Flowable',
            'variant_name': 'A2',
            'sku': 'FF-A2',
            'product_id': 'p',
            'variant_id': 'v',
            'unit_price': wh == 'Oimon' ? 79000 : 67000,
            'quantity': wh == 'Oimon' ? 5 : 8,
            'branch_id': branch,
          },
      ],
      '/company/ref' ||
      '/product/list' ||
      '/ref-data/PRODUCT_CATEGORY' ||
      '/order/list' => [],
      _ => throw StateError(path),
    };
    return _ok({'status': 'success', 'data': data});
  }

  Future<void> run(WidgetTester tester, Future<void> Function() actions) async {
    final dir = Directory.systemTemp.createTempSync('page-mock-');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1250, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: PosShell(
            initialToken: 'fixture',
            accountId: 'test-cashier',
            draftDirectory: dir,
            messengerVault: MessengerVault(store: vault),
            reportClock: () => DateTime.utc(2026, 12, 27, 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await press(tester, find.text('AI хариу'));
      await press(tester, byId('social-ai-switch'));
      await press(tester, byId('messenger-open'));
      await actions();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }, () => MockClient(request));
  }
}

Finder byId(String key) => find.byKey(ValueKey(key));
Future<void> press(WidgetTester t, Finder finder) async {
  // The inbox progress indicator remains active behind the two confirmation
  // dialogs until the operator acts, so only wait for the route transition.
  Future<void> wait() async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    if (find.byType(AlertDialog).evaluate().isEmpty) await t.pumpAndSettle();
  }

  await t.ensureVisible(finder);
  await wait();
  await t.tap(finder);
  await wait();
}

Future<void> connect(
  WidgetTester t, {
  String token = 'mock-oyudent',
  bool confirm = true,
}) async {
  await press(t, byId('messenger-link'));
  expect(t.widget<TextField>(byId('messenger-token')).obscureText, isTrue);
  await t.enterText(byId('messenger-token'), token);
  await t.pumpAndSettle();
  await press(t, byId('messenger-verify'));
  if (confirm) await press(t, byId('messenger-confirm-page'));
}

String draft(WidgetTester tester) =>
    tester.widget<TextField>(byId('social-draft')).controller!.text;

Future<void> pollAlerts(WidgetTester t) async {
  await t.pump(const Duration(seconds: 21));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Reading before the next poll suppresses a late alert', (
    t,
  ) async {
    final f = InboxFixture();
    await f.run(t, () async {
      await connect(t);
      expect(find.textContaining('Мэдэгдэл асаалттай'), findsOneWidget);
      f.revision++;
      await press(t, byId('messenger-thread-t_101'));
      await press(t, find.text('Борлуулалт'));
      await pollAlerts(t);
      expect(byId('messenger-alert-o'), findsNothing);
      expect(f.posts, isEmpty);
    });
  });
  testWidgets(
    'Opening a different Page respects the cashier’s choice to keep a live cart',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t);
        await press(t, byId('menu-branch'));
        await press(t, byId('branch-option-c'));
        await press(t, find.text('Борлуулалт'));
        await press(t, find.text('Filtek Flowable').first);
        expect(find.text('1 ш'), findsWidgets);
        f.revision++;
        await pollAlerts(t);
        await press(t, byId('messenger-alert-o'));
        await press(t, find.text('Захиалгаа үргэлжлүүлэх'));
        expect(byId('messenger-alert-o'), findsOneWidget);
        expect(find.text('1 ш'), findsWidgets);
        expect(f.openedThreads, isEmpty);
        expect(f.posts, isEmpty);
      });
    },
  );
  testWidgets(
    'Sales shows a private top-right alert and opens the new Oyudent thread only on click',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t);
        await press(t, find.text('Борлуулалт'));
        final alert = byId('messenger-alert-o');
        await pollAlerts(t);
        expect(f.alertPolls, contains('101'));
        expect(alert, findsNothing);

        f.revision++;
        await pollAlerts(t);
        expect(alert, findsOneWidget);
        final corner = t.getTopRight(alert);
        expect(corner.dx, greaterThan(1200));
        expect(corner.dy, inInclusiveRange(0, 100));
        expect(find.textContaining(f.incoming), findsNothing);
        expect(f.openedThreads, isEmpty);
        expect(byId('messenger-open'), findsNothing);
        expect(f.posts, isEmpty);

        await press(t, alert);
        expect(alert, findsNothing);
        expect(f.openedThreads, ['t_101']);
        expect(byId('messenger-review'), findsOneWidget);
        expect(draft(t), contains('79,000'));
        await press(t, find.text('Борлуулалт'));
        await pollAlerts(t);
        expect(alert, findsNothing);
        expect(f.posts, isEmpty);
      });
    },
  );
  testWidgets(
    'Dismissed notifications stay dismissed and Page replies never trigger an alert',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t);
        await press(t, find.text('Борлуулалт'));
        t.view.physicalSize = const Size(800, 600);
        await pollAlerts(t);
        f.revision++;
        await pollAlerts(t);
        final alert = byId('messenger-alert-o');
        expect(alert, findsOneWidget);
        await t.pump(const Duration(seconds: 13));
        expect(alert, findsNothing);
        await press(t, byId('messenger-alert-badge'));
        expect(alert, findsOneWidget);
        await press(t, byId('messenger-dismiss-o'));
        expect(alert, findsNothing);
        await pollAlerts(t);
        expect(alert, findsNothing);

        // A staff member answered from Facebook outside the POS.
        f.repliesByPage['101'] = 'Reply from the Page';
        await pollAlerts(t);
        expect(alert, findsNothing);
        expect(f.openedThreads, isEmpty);
        expect(f.posts, isEmpty);
        expect(t.takeException(), isNull);
      });
    },
  );
  testWidgets(
    'An inactive Centech alert opens River Garden stock and disconnect stops only that Page',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t);
        await press(t, byId('menu-branch'));
        await press(t, byId('branch-option-c'));
        await press(t, byId('messenger-open'));
        await connect(t, token: 'mock-centech');
        await press(t, byId('menu-branch'));
        await press(t, byId('branch-option-o'));
        await press(t, find.text('Борлуулалт'));
        await pollAlerts(t);
        expect(f.alertPolls, containsAll(['101', '102']));
        final oyudent = byId('messenger-alert-o');
        final centech = byId('messenger-alert-c');
        expect(oyudent, findsNothing);
        expect(centech, findsNothing);

        f.centechRevision++;
        await pollAlerts(t);
        expect(oyudent, findsNothing);
        expect(centech, findsOneWidget);
        expect(f.openedThreads, isEmpty);
        await press(t, centech);
        expect(centech, findsNothing);
        expect(f.openedThreads, ['t_102']);
        expect(byId('messenger-thread-t_101'), findsNothing);
        expect(draft(t), contains('67,000'));
        expect(draft(t), isNot(contains('79,000')));

        await press(t, find.byTooltip('Холболт салгах'));
        await press(t, byId('messenger-forget'));
        await press(t, find.text('Борлуулалт'));
        f.alertPolls.clear();
        f.centechRevision++;
        f.revision++;
        await pollAlerts(t);
        expect(f.alertPolls, contains('101'));
        expect(f.alertPolls, isNot(contains('102')));
        expect(centech, findsNothing);
        expect(oyudent, findsOneWidget);
        expect(f.posts, isEmpty);
      });
    },
  );
  testWidgets(
    'Linking, automatic drafts, polling, edits, cancel and new messages never send. Explicit approval sends once.',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t);
        expect(f.vault.saved, hasLength(1));
        await press(t, byId('messenger-thread-t_101'));
        expect(draft(t), contains('79,000'));
        expect(draft(t), isNot(contains('67,000')));
        await t.enterText(byId('social-draft'), 'First edited reply');
        await t.pumpAndSettle();
        await t.pump(const Duration(seconds: 46));
        await t.pumpAndSettle();
        expect(f.refreshes, greaterThan(1));
        expect(draft(t), 'First edited reply');
        await press(t, byId('messenger-review'));
        expect(find.textContaining('Oyudent  →  Номин Э.'), findsOneWidget);
        await press(t, byId('messenger-cancel'));
        expect(f.posts, isEmpty);
        await press(t, byId('messenger-review'));
        f.revision++;
        f.incoming = 'Do you have Filtek Flowable A3?';
        await press(t, byId('messenger-approve'));
        expect(f.posts, isEmpty);
        expect(draft(t), isNot(contains('79,000')));
        await t.enterText(byId('social-draft'), 'Please confirm the shade.');
        await t.pumpAndSettle();
        await press(t, byId('messenger-review'));
        expect(f.posts, isEmpty);
        await press(t, byId('messenger-approve'));
        expect(f.posts, ['Please confirm the shade.']);
        expect(byId('messenger-review'), findsNothing);
        await press(t, byId('messenger-refresh'));
        expect(f.posts, hasLength(1));
      });
    },
  );
  testWidgets(
    'Separate branches restore only their Page, stock, customer and disconnect locally',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t, token: 'mock-centech', confirm: false);
        expect(f.vault.saved, isEmpty);
        expect(f.refreshes, 0);
        await connect(t);
        await press(t, byId('messenger-thread-t_101'));
        await press(t, byId('menu-branch'));
        await press(t, byId('branch-option-c'));
        expect(byId('social-draft'), findsNothing);
        await press(t, byId('messenger-open'));
        await connect(t, confirm: false);
        expect(f.vault.saved, hasLength(1));
        await connect(t, token: 'mock-centech');
        await press(t, byId('messenger-thread-t_102'));
        expect(draft(t), contains('67,000'));
        expect(f.vault.saved, hasLength(2));
        await press(t, find.byTooltip('Холболт салгах'));
        await press(t, byId('messenger-forget'));
        expect(f.vault.saved, hasLength(1));
        expect(byId('messenger-thread-t_102'), findsNothing);
        await press(t, byId('menu-branch'));
        await press(t, byId('branch-option-o'));
        await press(t, byId('messenger-open'));
        expect(byId('messenger-thread-t_101'), findsOneWidget);
        expect(f.posts, isEmpty);
      });
    },
  );
  testWidgets(
    'A manual draft survives delayed stock lookup and key replacement failure',
    (t) async {
      final f = InboxFixture();
      await f.run(t, () async {
        await connect(t);
        f.slowStock = Completer<void>();
        await press(t, byId('messenger-thread-t_101'));
        await t.enterText(byId('social-draft'), 'Manual response');
        await t.pumpAndSettle();
        f.slowStock!.complete();
        await t.pumpAndSettle();
        expect(draft(t), 'Manual response');
        await press(t, byId('messenger-update-key'));
        await t.enterText(byId('messenger-token'), 'mock-centech');
        await t.pumpAndSettle();
        await press(t, byId('messenger-verify'));
        expect(byId('messenger-thread-t_101'), findsOneWidget);
        expect(draft(t), 'Manual response');
        expect(f.vault.saved, hasLength(1));
        await press(t, byId('messenger-review'));
        await press(t, byId('messenger-cancel'));
        expect(f.posts, isEmpty);
      });
    },
  );

  testWidgets(
    'After a greeting a cashier can write a distinct follow-up while the window is open',
    (t) async {
      final f = InboxFixture();
      f.repliesByPage['101'] = 'Welcome';
      await f.run(t, () async {
        await connect(t);
        await press(t, byId('messenger-thread-t_101'));
        expect(byId('messenger-review'), findsNothing);
        await press(t, byId('messenger-follow-up'));
        expect(draft(t), isEmpty);
        await t.enterText(byId('social-draft'), 'A2 is in stock');
        await t.pumpAndSettle();
        await press(t, byId('messenger-review'));
        expect(f.posts, isEmpty);
        await press(t, byId('messenger-approve'));
        expect(f.posts, ['A2 is in stock']);
      });
    },
  );

  testWidgets('Older conversations remain readable, without a send action', (
    t,
  ) async {
    final f = InboxFixture()..expired = true;
    await f.run(t, () async {
      await connect(t);
      await press(t, byId('messenger-thread-t_101'));
      expect(find.textContaining('24 цаг'), findsOneWidget);
      expect(byId('messenger-review'), findsNothing);
      expect(f.posts, isEmpty);
    });
  });
}
