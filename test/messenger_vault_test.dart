import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/messenger_vault.dart';

// All operations use a synthetic store. No test opens Windows credentials.
class _MemoryStore implements MessengerCredentialStore {
  final entries = <String, Uint8List>{};
  Uint8List? lastRead, lastWrite;
  bool fail = false;

  @override
  Uint8List? read(String target) {
    if (fail) throw const FormatException('private-test-data');
    final bytes = entries[target];
    return lastRead = bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  void write(String target, Uint8List bytes) {
    lastWrite = bytes;
    if (fail) throw const FormatException('private-test-data');
    entries[target] = Uint8List.fromList(bytes);
  }

  @override
  void remove(String target) {
    if (fail) throw const FormatException('private-test-data');
    entries.remove(target);
  }
}

void main() {
  late _MemoryStore store;
  late MessengerVault vault;
  const first = MessengerLink(
    pageId: '111',
    pageName: 'Жишээ нэг',
    token: 'synthetic-one',
  );
  const second = MessengerLink(
    pageId: '222',
    pageName: 'Sample two',
    token: 'synthetic-two',
  );
  final unavailable = throwsA(
    isA<MessengerVaultException>().having(
      (error) => error.toString(),
      'safe message',
      'Messenger credential unavailable.',
    ),
  );
  setUp(() {
    store = _MemoryStore();
    vault = MessengerVault(store: store);
  });

  test('Credential targets are distinct for each cashier and branch', () async {
    expect(await vault.read('cashier:1', 'c'), isNull);
    await vault.save('cashier:1', 'c', first);
    await vault.save('cashier:1', 'o', second);
    expect(await vault.read('cashier', '1:c'), isNull);
    expect(await vault.read('cashier:2', 'c'), isNull);
    expect(await vault.read('CASHIER:1', 'c'), isNull);
    expect((await vault.read('cashier:1', 'c'))!.pageName, first.pageName);
    expect((await vault.read('cashier:1', 'o'))!.token, second.token);
    expect(store.entries, hasLength(2));
    for (final key in store.entries.keys) {
      expect(key, matches(RegExp(r'^OyudentPOS:Messenger:v1:[0-9a-f]{64}$')));
    }
    expect(first.toString(), isNot(contains(first.token)));
    expect(store.lastWrite, everyElement(0));
    expect(store.lastRead, everyElement(0));
    await vault.remove('cashier:1', 'c');
    await vault.remove('cashier:1', 'c');
    expect(await vault.read('cashier:1', 'c'), isNull);
    expect((await vault.read('cashier:1', 'o'))!.pageId, second.pageId);
  });

  test(
    'A swapped or corrupt credential fails closed and can still be removed',
    () async {
      await vault.save('staff', 'c', first);
      await vault.save('staff', 'o', second);
      final key = store.entries.keys.first;
      store.entries[key] = store.entries.values.last;
      await expectLater(vault.read('staff', 'c'), unavailable);
      store.entries[key] = utf8.encode('private-test-data');
      await expectLater(vault.read('staff', 'c'), unavailable);
      expect(store.lastRead, everyElement(0));
      await vault.remove('staff', 'c');
      expect(await vault.read('staff', 'c'), isNull);
    },
  );

  test('Invalid scopes and oversized or malformed links cannot replace a connection', () async {
    await expectLater(vault.save('', 'c', first), unavailable);
    await expectLater(vault.read('cashier', '  '), unavailable);
    await expectLater(vault.remove('', ''), unavailable);
    expect(store.entries, isEmpty);
    await vault.save('cashier', 'c', first);
    for (final token in ['', 'invalid\r\nheader', 'x' * 2561]) {
      await expectLater(
        vault.save(
          'cashier',
          'c',
          MessengerLink(pageId: '111', pageName: 'Sample', token: token),
        ),
        unavailable,
      );
    }
    expect((await vault.read('cashier', 'c'))!.token, first.token);
    await vault.save('cashier', 'c', second);
    expect((await vault.read('cashier', 'c'))!.token, second.token);
    expect(store.entries, hasLength(1));
  });

  test(
    'Unavailable credential storage is never reported as a missing connection',
    () async {
      store.fail = true;
      await expectLater(vault.read('cashier', 'c'), unavailable);
      await expectLater(vault.save('cashier', 'c', first), unavailable);
      expect(store.lastWrite, everyElement(0));
      await expectLater(vault.remove('cashier', 'c'), unavailable);
    },
  );
}
