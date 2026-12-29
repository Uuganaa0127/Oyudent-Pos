import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/messenger_api.dart';
import 'package:oyudent_pos/services/messenger_session.dart';
import 'package:oyudent_pos/services/messenger_vault.dart';

class _Store implements MessengerCredentialStore {
  final entries = <String, Uint8List>{};
  @override
  Uint8List? read(String target) {
    final data = entries[target];
    return data == null ? null : Uint8List.fromList(data);
  }

  @override
  void remove(String target) => entries.remove(target);
  @override
  void write(String target, Uint8List bytes) =>
      entries[target] = Uint8List.fromList(bytes);
}

class _DeniedStore extends _Store {
  @override
  Uint8List? read(String target) => throw StateError('unavailable');
  @override
  void write(String target, Uint8List bytes) => throw StateError('unavailable');
}

const _oyudent = MessengerPage(id: '111', name: 'Oyudent example');
const _centech = MessengerPage(id: '222', name: 'Centech example');
const _empty = MessengerInbox(threads: []);

class _Api implements MessengerApi {
  _Api(this.page, {this.denied = false, this.pending});
  final MessengerPage? page;
  final bool denied;
  final Completer<MessengerInbox>? pending;
  final inboxStarted = Completer<void>();
  bool closed = false;

  @override
  Future<MessengerPage> identify() async =>
      page ?? (throw const MessengerException('auth'));

  @override
  Future<MessengerInbox> inbox(String pageId, {String? after}) async {
    expect(pageId, page!.id);
    inboxStarted.complete();
    if (denied) throw const MessengerException('permission');
    if (pending != null) return pending!.future;
    return _empty;
  }

  @override
  void close() => closed = true;
  @override
  Future<List<MessengerMessage>> messages(String threadId) =>
      fail('Linking a Page must not open a customer thread');
  @override
  Future<Uint8List> photo(Uri uri) =>
      fail('Linking a Page must not fetch customer photos');
  @override
  Future<String> sendText({
    required String pageId,
    required String recipientId,
    required String text,
  }) => fail('Linking a Page must not send a message');
}

Matcher _failure(String code) =>
    throwsA(isA<MessengerException>().having((e) => e.code, 'code', code));
Future<bool> _yes(MessengerPage _) async => true;
Future<bool> _unexpected(MessengerPage _) =>
    fail('Unexpected Page confirmation');

void main() {
  late MessengerVault vault;
  setUp(() => vault = MessengerVault(store: _Store()));

  MessengerSession session(
    String branch,
    _Api api, {
    String account = 'staff',
    String? expectedToken,
  }) {
    final value = MessengerSession(
      account: account,
      branch: branch,
      branchIds: const ['o', 'c'],
      vault: vault,
      create: (token) {
        if (expectedToken != null) expect(token, expectedToken);
        return api;
      },
    );
    addTearDown(value.close);
    return value;
  }

  test(
    'Temporary links survive reopening the inbox but end on logout',
    () async {
      final store = _DeniedStore();
      final disk = MessengerVault(store: store);
      final login = MessengerLoginVault(disk, 'staff');
      vault = login;
      final first = session('o', _Api(_oyudent));
      await expectLater(
        first.restore(),
        throwsA(isA<MessengerVaultException>()),
      );
      await first.connect('first', _yes, sessionOnly: true);
      expect(first.temporary, isTrue);
      first.close();
      final reopened = session('o', _Api(_oyudent), expectedToken: 'first');
      expect(await reopened.restore(), same(_empty));
      await expectLater(
        session(
          'c',
          _Api(_oyudent),
        ).connect('duplicate', _unexpected, sessionOnly: true),
        _failure('otherBranch'),
      );
      await session(
        'c',
        _Api(_centech),
      ).connect('second', _yes, sessionOnly: true);
      expect(store.entries, isEmpty);
      await expectLater(
        login.read('another', 'o'),
        throwsA(isA<MessengerVaultException>()),
      );
      login.close();
      expect(login.temporary('o'), isFalse);
      expect(login.temporary('c'), isFalse);
      await expectLater(
        login.read('staff', 'o'),
        throwsA(isA<MessengerVaultException>()),
      );
      expect(
        await MessengerLoginVault(disk, 'staff').forTemporaryLink('staff', 'o'),
        isNull,
      );
    },
  );

  test('Failed replacement keeps working API and saved link until a verified switch', () async {
    final original = _Api(_oyudent);
    final replacement = _Api(_oyudent);
    final links = {
      'original': original,
      'expired': _Api(null),
      'wrong': _Api(_centech),
      'restricted': _Api(_oyudent, denied: true),
      'valid': replacement,
    };
    final current = MessengerSession(
      account: 'staff',
      branch: 'o',
      branchIds: const ['o', 'c'],
      vault: vault,
      create: (token) => links[token]!,
    );
    addTearDown(current.close);
    await current.connect('original', _yes);
    for (final item in {
      'expired': 'auth',
      'wrong': 'wrongPage',
      'restricted': 'permission',
    }.entries) {
      await expectLater(current.connect(item.key, _yes), _failure(item.value));
      expect(current.api, same(original));
      expect(original.closed, isFalse);
      expect(links[item.key]!.closed, isTrue);
      expect((await vault.read('staff', 'o'))!.token, 'original');
    }
    await current.connect('valid', _yes);
    expect(original.closed, isTrue);
    expect(current.api, same(replacement));
    expect((await vault.read('staff', 'o'))!.token, 'valid');
  });

  test('Verified links restore only for their operator and branch', () async {
    final first = session('o', _Api(_oyudent), expectedToken: 'first');
    final second = session('c', _Api(_centech), expectedToken: 'second');
    expect(
      await first.connect(' first ', (page) async {
        expect(page.name, _oyudent.name);
        expect(page.id, _oyudent.id);
        expect(await vault.read('staff', 'o'), isNull);
        return true;
      }),
      same(_empty),
    );
    await second.connect('second', _yes);
    first.close();
    second.close();

    final otherApi = _Api(_oyudent);
    final other = session('o', otherApi, account: 'another');
    expect(await other.restore(), isNull);
    expect(otherApi.inboxStarted.isCompleted, isFalse);
    expect(other.hasSavedLink, isFalse);
    final api = _Api(_oyudent);
    final restored = session('o', api, expectedToken: 'first');
    expect(await restored.restore(), same(_empty));
    expect(restored.api, same(api));
    expect(restored.page!.id, _oyudent.id);
    expect(restored.hasSavedLink, isTrue);
    await restored.disconnect();
    expect(api.closed, isTrue);
    expect(restored.page, isNull);
    expect(restored.hasSavedLink, isFalse);
    expect(await vault.read('staff', 'o'), isNull);
    final remaining = session('c', _Api(_centech), expectedToken: 'second');
    expect(await remaining.restore(), same(_empty));
    expect(remaining.page!.id, _centech.id);
  });

  test('One Page cannot be linked to two branches of one operator', () async {
    await session('o', _Api(_oyudent)).connect('first', _yes);
    final duplicate = _Api(_oyudent);
    await expectLater(
      session('c', duplicate).connect('new-token', _unexpected),
      _failure('otherBranch'),
    );
    expect(duplicate.closed, isTrue);
    expect(duplicate.inboxStarted.isCompleted, isFalse);
    expect(await vault.read('staff', 'c'), isNull);
    expect((await vault.read('staff', 'o'))!.token, 'first');
  });

  test('Changed token identity cannot silently swap the saved Page', () async {
    await session('o', _Api(_oyudent)).connect('original', _yes);
    for (final restore in [true, false]) {
      final wrong = _Api(_centech);
      final instance = session('o', wrong);
      await expectLater(
        restore
            ? instance.restore()
            : instance.connect('replacement', _unexpected),
        _failure('wrongPage'),
      );
      expect(wrong.inboxStarted.isCompleted, isFalse);
      expect(wrong.closed, isTrue);
      expect(instance.page, isNull);
      expect((await vault.read('staff', 'o'))!.token, 'original');
    }
  });

  test(
    'Invalid tokens or expired authorization fail before any inbox read',
    () async {
      final api = _Api(null);
      final instance = session('o', api);
      for (final invalid in ['', 'x\ny', 'x' * 2401]) {
        await expectLater(
          instance.connect(invalid, _unexpected),
          _failure('auth'),
        );
      }
      expect(api.closed, isFalse);
      await expectLater(
        instance.connect('expired', _unexpected),
        _failure('auth'),
      );
      expect(api.closed, isTrue);
      expect(api.inboxStarted.isCompleted, isFalse);
      expect(() => instance.api, _failure('auth'));
      expect(await vault.read('staff', 'o'), isNull);
      await session('o', _Api(_oyudent)).connect('authorized', _yes);
      final restore = session('o', _Api(null));
      await expectLater(restore.restore(), _failure('auth'));
      expect(restore.hasSavedLink, isTrue);
      expect(restore.page, isNull);
      expect(() => restore.api, _failure('auth'));
    },
  );

  test(
    'Missing inbox permission cannot save a Page or expose a client',
    () async {
      final api = _Api(_oyudent, denied: true);
      final instance = session('o', api);
      await expectLater(
        instance.connect('restricted', _yes),
        _failure('permission'),
      );
      expect(api.inboxStarted.isCompleted, isTrue);
      expect(api.closed, isTrue);
      expect(instance.hasSavedLink, isFalse);
      expect(await vault.read('staff', 'o'), isNull);
      expect(() => instance.api, _failure('auth'));
    },
  );

  test(
    'Declining Page confirmation reads no threads and saves nothing',
    () async {
      final api = _Api(_oyudent);
      final instance = session('o', api);
      expect(await instance.connect('cancelled', (_) async => false), isNull);
      expect(api.inboxStarted.isCompleted, isFalse);
      expect(api.closed, isTrue);
      expect(instance.page, isNull);
      expect(await vault.read('staff', 'o'), isNull);
    },
  );

  test(
    'Closing while awaiting inbox discards a late successful response',
    () async {
      final pending = Completer<MessengerInbox>();
      final api = _Api(_oyudent, pending: pending);
      final instance = session('o', api);
      final checked = expectLater(
        instance.connect('late', _yes),
        _failure('changed'),
      );
      await api.inboxStarted.future;
      instance.close();
      expect(api.closed, isTrue);
      pending.complete(_empty);
      await checked;
      expect(instance.page, isNull);
      expect(instance.hasSavedLink, isFalse);
      expect(await vault.read('staff', 'o'), isNull);
    },
  );
}
