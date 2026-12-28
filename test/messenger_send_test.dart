import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/messenger_api.dart';
import 'package:oyudent_pos/services/messenger_send.dart';

final _created = DateTime.utc(2026, 12, 26, 12);
final _thread = MessengerThread(
  id: 't_34',
  customerId: '202',
  name: 'Example',
  updated: _created,
);

MessengerMessage _message({
  String id = 'm_1',
  String from = '202',
  String to = '101',
  String text = 'A2 available?',
  DateTime? created,
}) => MessengerMessage(
  id: id,
  senderId: from,
  recipientId: to,
  text: text,
  created: created ?? _created,
);

class _Api extends Fake implements MessengerApi {
  List<MessengerMessage> recent = [_message()];
  final reads = <String>[];
  final sends = <(String, String, String)>[];
  void Function()? onRead;
  bool timeout = false, permissionDenied = false;

  @override
  Future<List<MessengerMessage>> messages(String threadId) async {
    reads.add(threadId);
    onRead?.call();
    return recent;
  }

  @override
  Future<String> sendText({
    required String pageId,
    required String recipientId,
    required String text,
  }) async {
    sends.add((pageId, recipientId, text));
    if (permissionDenied) throw const MessengerException('permission');
    if (timeout) throw TimeoutException('Response lost');
    return 'm_out';
  }
}

void main() {
  late _Api api;
  late MessengerSendGuard guard;
  late DateTime now;
  late bool current;
  setUp(() {
    now = _created.add(const Duration(minutes: 10));
    current = true;
    guard = MessengerSendGuard(clock: () => now);
    api = _Api();
  });

  Matcher denied(String code) =>
      throwsA(isA<MessengerException>().having((e) => e.code, 'code', code));
  Future<String?> send({
    Future<bool> Function()? approve,
    String text = '   Бэлэн байна.  ',
  }) => guard.reviewAndSend(
    api: api,
    pageId: '101',
    thread: _thread,
    latest: _message(),
    text: text,
    stillCurrent: () => current,
    approve: approve ?? () async => true,
  );
  bool eligible(MessengerMessage m) =>
      guard.eligible(pageId: '101', thread: _thread, latest: m);

  test(
    'Only current inbound messages within the standard window are eligible',
    () {
      expect(eligible(_message()), isTrue);
      expect(eligible(_message(from: '101', to: '202')), isFalse);
      expect(eligible(_message(from: '303')), isFalse);
      expect(eligible(_message(to: '404')), isFalse);
      expect(eligible(_message(id: '')), isFalse);
      expect(
        eligible(_message(created: now.add(const Duration(seconds: 1)))),
        isFalse,
      );
      expect(
        eligible(_message(created: now.subtract(const Duration(hours: 24)))),
        isFalse,
      );
      expect(
        eligible(
          _message(
            created: now.subtract(const Duration(hours: 23, minutes: 59)),
          ),
        ),
        isTrue,
      );
    },
  );

  test(
    'Cancelled, empty, oversized and stale reviews never read or send',
    () async {
      expect(await send(approve: () async => false), isNull);
      await expectLater(send(text: '  '), denied('invalid'));
      await expectLater(send(text: 'a' * 2001), denied('invalid'));
      await expectLater(
        send(
          approve: () async {
            current = false;
            return true;
          },
        ),
        denied('changed'),
      );
      expect(api.reads, isEmpty);
      expect(api.sends, isEmpty);
    },
  );

  test(
    'Wait for confirmation and send exactly the reviewed reply once',
    () async {
      final decision = Completer<bool>();
      final pending = send(approve: () => decision.future);
      await expectLater(send(), denied('duplicate'));
      expect(api.reads, isEmpty);
      expect(api.sends, isEmpty);
      decision.complete(true);
      expect(await pending, 'm_out');
      expect(api.reads, ['t_34']);
      expect(api.sends, [('101', '202', 'Бэлэн байна.')]);
      expect(eligible(_message()), isFalse);
      expect(eligible(_message(id: 'm_2')), isTrue);
      await expectLater(send(text: 'Try again'), denied('duplicate'));
      expect(api.sends, hasLength(1));
    },
  );

  test(
    'A new, missing, edited, redirected or outgoing message cancels approval',
    () async {
      for (final messages in <List<MessengerMessage>>[
        [],
        [_message(id: 'm_2'), _message()],
        [_message(text: 'Actually A3')],
        [_message(to: '303')],
        [_message(from: '303')],
        [_message(from: '101', to: '202')],
        [_message(created: now)],
      ]) {
        api.recent = messages;
        await expectLater(send(), denied('changed'));
      }
      expect(api.sends, isEmpty);
    },
  );

  test(
    'Changing context or passing the deadline during refresh prevents the POST',
    () async {
      api.onRead = () {
        current = false;
      };
      await expectLater(send(), denied('changed'));
      current = true;
      api.onRead = () {
        now = _created.add(const Duration(hours: 24));
      };
      await expectLater(send(), denied('expired'));
      expect(api.sends, isEmpty);
    },
  );

  test(
    'Explicit rejection permits a newly approved reply after access returns',
    () async {
      api.permissionDenied = true;
      await expectLater(send(), denied('permission'));
      expect(eligible(_message()), isTrue);
      api.permissionDenied = false;
      expect(await send(approve: () async => false), isNull);
      expect(api.sends, hasLength(1));
      expect(await send(), 'm_out');
      expect(api.sends, hasLength(2));
      expect(eligible(_message()), isFalse);
    },
  );

  test('A Page greeting allows a distinct reviewed follow-up only with the same recent customer message', () async {
    final greeting = _message(
      id: 'auto',
      from: '101',
      to: '202',
      text: 'Hello',
      created: now,
    );
    final client = _message();
    Future<String?> follow(
      MessengerMessage inbound, {
      String reply = 'A2 is available.',
    }) => guard.reviewAndSend(
      api: api,
      pageId: '101',
      thread: _thread,
      latest: greeting,
      lastCustomer: inbound,
      text: reply,
      stillCurrent: () => current,
      approve: () async => true,
    );
    expect(eligible(greeting), isFalse);
    await expectLater(
      follow(_message(created: now.subtract(const Duration(hours: 25)))),
      denied('expired'),
    );
    api.recent = [greeting];
    await expectLater(follow(client), denied('changed'));
    api.recent = [greeting, _message(id: 'different')];
    await expectLater(follow(client), denied('changed'));
    api.recent = [greeting, client];
    await expectLater(follow(client, reply: 'Hello'), denied('duplicate'));
    expect(api.sends, isEmpty);
    expect(await follow(client), 'm_out');
    await expectLater(follow(client), denied('duplicate'));
    expect(api.sends, hasLength(1));
  });

  test(
    'An uncertain send cannot be resubmitted for the same inbound message',
    () async {
      api.timeout = true;
      await expectLater(send(), denied('uncertain'));
      await expectLater(send(), denied('duplicate'));
      expect(api.sends, hasLength(1));
    },
  );
}
