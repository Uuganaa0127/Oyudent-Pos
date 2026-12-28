import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/messenger_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('oyudent/messenger-keychain');
  const vault = MessengerVault(store: MessengerKeychainCredentials());
  const link = MessengerLink(
    pageId: '101',
    pageName: 'Жишээ',
    token: 'mock-token',
  );
  final unavailable = throwsA(
    isA<MessengerVaultException>().having(
      (e) => e.toString(),
      'redacted',
      'Messenger credential unavailable.',
    ),
  );

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Keychain bridge isolates each cashier and branch and updates only the requested link', () async {
    // All calls go to this synthetic channel, including on macOS.
    final values = <String, Uint8List>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final target = args['target'] as String;
      expect(
        target,
        matches(RegExp(r'^OyudentPOS:Messenger:v1:[0-9a-f]{64}$')),
      );
      switch (call.method) {
        case 'read':
          return values[target];
        case 'write':
          values[target] = args['bytes'] as Uint8List;
          return true;
        case 'remove':
          values.remove(target);
          return true;
        default:
          fail('Unknown bridge method');
      }
    });
    expect(await vault.read('staff', 'o'), isNull);
    await vault.save('staff', 'o', link);
    await vault.save('staff', 'c', link);
    expect((await vault.read('staff', 'o'))?.pageName, link.pageName);
    expect(await vault.read('other', 'o'), isNull);
    const renewed = MessengerLink(
      pageId: '101',
      pageName: 'Sample',
      token: 'mock-new',
    );
    await vault.save('staff', 'o', renewed);
    expect(values, hasLength(2));
    expect((await vault.read('staff', 'o'))?.token, renewed.token);
    expect((await vault.read('staff', 'c'))?.token, link.token);
    await vault.remove('staff', 'o');
    await vault.remove('staff', 'o');
    expect(await vault.read('staff', 'o'), isNull);
    expect((await vault.read('staff', 'c'))?.pageId, link.pageId);
  });

  test('Keychain denial and invalid acknowledgements never look like successful operations', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'denied', message: 'mock-private-data');
    });
    await expectLater(vault.read('staff', 'o'), unavailable);
    await expectLater(vault.save('staff', 'o', link), unavailable);
    await expectLater(vault.remove('staff', 'o'), unavailable);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'read' ? Uint8List(2561) : false,
    );
    await expectLater(vault.read('staff', 'o'), unavailable);
    await expectLater(vault.save('staff', 'o', link), unavailable);
    await expectLater(vault.remove('staff', 'o'), unavailable);
  });
}
