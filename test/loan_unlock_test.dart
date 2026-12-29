import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_api.dart';
import 'package:oyudent_pos/services/loan_unlock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/loan_unlock');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final admin = LoanAccess({'roleCode': 'SUPER_ADMIN'});
  final reader = LoanAccess({
    'perms': [
      'GET_API_V1_LOAN_TRACKER_LOANS',
      'GET_API_V1_LOAN_TRACKER_PAYMENTS',
    ],
  });
  final issued = DateTime.utc(2026, 1, 1);
  final protected = Uint8List.fromList([11, 25, 241, 39]);
  late DateTime clock;
  late Directory directory;
  late LoanUnlock service;
  late String scope;
  late bool hello;
  late List<String> calls;
  LoanUnlock restart() => LoanUnlock.testing(directory, channel, () => clock);

  setUp(() {
    clock = issued;
    directory = Directory.systemTemp.createTempSync('pos-unlock-test-');
    service = restart();
    calls = [];
    hello = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      final args = call.arguments;
      if (call.method == 'enroll') {
        if (!hello) throw PlatformException(code: 'denied');
        scope = args as String;
        return protected;
      }
      if (call.method == 'matches') return args[1] == scope;
      final current = listEquals(args as Uint8List, protected);
      if (call.method == 'enrolled') return current;
      if (hello && current) return [issued.millisecondsSinceEpoch, scope];
      throw PlatformException(code: 'denied');
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  test(
    'opt-in and Hello are both required, with no saved login secret',
    () async {
      expect(await service.enrolled(), isFalse);
      expect(await service.open(), isNull);
      expect(await service.enroll('demo', LoanAccess({})), isFalse);
      expect(await service.enroll(' ', admin), isFalse);
      expect(calls, isEmpty);
      hello = false;
      expect(await service.enroll('demo', admin), isFalse);
      expect(directory.listSync(), isEmpty);
      hello = true;
      expect(await service.enroll('demo', admin), isTrue);
      expect(
        (directory.listSync().single as File).readAsBytesSync(),
        protected,
      );
      final reopened = restart();
      expect(await reopened.enrolled(), isTrue);
      hello = false;
      expect(await reopened.open(), isNull);
      hello = true;
      final grant = (await reopened.open())!;
      expect(grant.accountId, 'demo');
      expect(grant.access.mark, isTrue);
      expect(grant.access.admin, isFalse);
      expect(grant.access.upload, isFalse);
      expect(grant.access.contracts, isFalse);
      expect(grant.access.linkCompany, isFalse);
      expect(grant.expires, issued.add(const Duration(hours: 24)));
      reopened.clear();
      expect(grant.validAt(clock), isFalse);
      expect(await service.open(), isNull);
    },
  );

  test(
    'Register and legacy grants have separate scopes, no implicit upgrade',
    () async {
      expect(await service.enroll('demo', admin), isTrue);
      expect((await restart().open())!.branches, isEmpty);
      expect(
        await service.enrollRegister('demo', LoanAccess({}), ['a', 'b']),
        isTrue,
      );
      final grant = (await restart().open())!;
      expect(grant.includeLoans, isFalse);
      expect(grant.access.mark, isFalse);
      expect(grant.branches, ['a', 'b']);
      expect(await service.enrollRegister('demo', admin, ['a']), isTrue);
      final full = (await restart().open())!;
      expect(full.branches, ['a']);
      expect(full.access.admin, isFalse);
      expect(full.includeLoans, isTrue);
      expect(scope, '["oyudent-offline-register-v1","demo",true,true,["a"]]');
      expect(full.access.mark, isTrue);
      expect(full.access.upload, isFalse);
      expect(grant.validAt(clock), isFalse);
      await service.clearIfDifferent('other', access: admin);
      expect(await restart().open(), isNull);
    },
  );

  test('older receipt scopes reopen as ordinary register grants', () async {
    expect(await service.enrollRegister('demo', admin, ['a']), isTrue);
    scope = '["oyudent-offline-register-with-receipts-v1","demo",false,false,["a","b"]]';
    final grant = (await restart().open())!;
    expect(grant.accountId, 'demo');
    expect(grant.branches, ['a', 'b']);
    expect(grant.includeLoans, isFalse);
    expect(grant.access.permissions, isEmpty);
    expect(grant.access.admin, isFalse);
    clock = issued.add(const Duration(hours: 24));
    expect(await restart().open(), isNull);
  });

  test('a fresh login preserves only the exact account and rights', () async {
    expect(await service.enroll('demo', reader), isTrue);
    await service.clearIfDifferent('demo', access: reader);
    expect((await restart().open())!.access.mark, isFalse);
    await service.clearIfDifferent('another', access: reader);
    expect(await restart().open(), isNull);
    expect(await service.enroll('demo', admin), isTrue);
    await service.clearIfDifferent('demo', access: reader);
    expect(await restart().open(), isNull);
    expect(await service.enroll('demo', reader), isTrue);
    await service.clearIfDifferent('demo', access: LoanAccess({}));
    expect(directory.listSync(), isEmpty);
  });

  test(
    'expiration, rollback, damaged data and missing bridge fail closed',
    () async {
      expect(await service.enroll('demo', admin), isTrue);
      clock = issued.subtract(const Duration(seconds: 1));
      expect(await restart().open(), isNull);
      clock = issued.add(const Duration(hours: 24));
      expect(await restart().open(), isNull);
      clock = issued;
      final file = directory.listSync().single as File;
      file.writeAsBytesSync([1, 2, 3, 4]);
      expect(await service.open(), isNull);
      file.writeAsBytesSync(protected);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await service.open(), isNull);
      expect(await service.enroll('demo', admin), isFalse);
    },
  );

  test('a late Hello response cannot reopen a revoked session', () async {
    expect(await service.enroll('demo', admin), isTrue);
    final completion = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      await completion.future;
      return [issued.millisecondsSinceEpoch, scope];
    });
    final request = service.open();
    service.clear();
    completion.complete();
    expect(await request, isNull);
  });
}
