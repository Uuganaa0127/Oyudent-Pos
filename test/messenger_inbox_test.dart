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
  int refreshes = 0;
  bool answered = false;
  bool expired = false;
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
      final when = now
          .subtract(Duration(hours: expired ? 25 : 0))
          .toIso8601String();
      if (path == '/v26.0/me')
        return _ok({'id': id, 'name': name, 'category': 'Retail'});
      if (path == '/v26.0/$id/conversations') {
        refreshes++;
        return _ok({
          'data': [
            {
              'id': 't_$id',
              'updated_time': when,
              'participants': {
                'data': [
                  {'id': id, 'name': name},
                  {'id': '756', 'name': 'Номин Э.'},
                ],
              },
              'messages': {
                'data': [
                  {'message': incoming},
                ],
              },
            },
          ],
        });
      }
      if (path == '/v26.0/t_$id/messages') {
        return _ok({
          'data': [
            if (answered)
              {
                'id': 'reply',
                'created_time': now
                    .add(const Duration(minutes: 1))
                    .toIso8601String(),
                'from': {'id': id},
                'to': {
                  'data': [
                    {'id': '756'},
                  ],
                },
                'message': posts.last,
              },
            {
              'id': 'client-$revision',
              'created_time': when,
              'from': {'id': '756'},
              'to': {
                'data': [
                  {'id': id},
                ],
              },
              'message': incoming,
            },
          ],
        });
      }
      if (path == '/v26.0/$id/messages' && request.method == 'POST') {
        final data = jsonDecode(utf8.decode(request.bodyBytes));
        expect(data['recipient']['id'], '756');
        expect(data['messaging_type'], 'RESPONSE');
        posts.add(data['message']['text']);
        answered = true;
        return _ok({'recipient_id': '756', 'message_id': 'reply'});
      }
      fail('Unexpected Meta operation');
    }
    expect(request.method, 'GET');
    expect(request.headers['Authorization'], 'Bearer fixture');
    final branch = uri.queryParameters['branch_id'];
    final path = uri.path.replaceFirst('/admin/api/v1', '');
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

void main() {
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
