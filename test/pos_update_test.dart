import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_pos/services/pos_update.dart';

const _bytes = [0x4d, 0x5a, 0, 0xff, 1, 2];
final _digest = crypto.sha256.convert(_bytes).toString();
const _base = 'https://github.com/Uuganaa0127/Oyudent-Pos/releases/download';
const _exe = 'Oyudent-POS-1.1.23-windows-x64.exe';

Map<String, dynamic> _release({
  String tag = 'v1.1.23',
  String file = _exe,
  Map<String, Object?> asset = const {},
}) => {
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': file,
      'browser_download_url': '$_base/$tag/$file',
      'state': 'uploaded',
      'size': _bytes.length,
      'digest': 'sha256:$_digest',
      ...asset,
    },
  ],
};

PosRelease _windows(Map<String, dynamic> data) =>
    parsePosRelease('1.1.22+39', data, windows: true);

void main() {
  test('old tills check public releases and report a missing feed', () async {
    Future<PosRelease> check(int status) => checkPosRelease(
      '1.1.17+34',
      windows: true,
      client: MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.github.com/repos/Uuganaa0127/Oyudent-Pos/releases/latest',
        );
        expect(request.headers, isNot(contains('authorization')));
        return http.Response(jsonEncode(_release()), status);
      }),
    );
    expect((await check(200)).installer, isNotNull);
    await expectLater(check(404), throwsFormatException);
    await expectLater(check(403), throwsA(isA<HttpException>()));
  });

  test('compares numeric versions and ignores build numbers', () {
    final result = parsePosRelease('1.1.9+99', _release(), windows: true);
    expect(result.installed, '1.1.9');
    expect(result.latest, '1.1.23');
    expect(result.installer.toString(), '$_base/v1.1.23/$_exe');
    expect(result.sha256, _digest);
    expect(result.size, _bytes.length);
    for (final installed in ['1.1.23', '1.1.23+1', '1.2.0', '2.0.0']) {
      final current = parsePosRelease(installed, _release(), windows: true);
      expect(current.installer, isNull, reason: installed);
    }
  });

  test('accepts a plain tag and the existing Mac package naming scheme', () {
    final result = _windows(_release(tag: '1.1.23'));
    expect(result.installer.toString(), '$_base/1.1.23/$_exe');
    const pkg = 'Oyudent-POS-1.1.23.pkg';
    final mac = parsePosRelease(
      '1.1.22',
      _release(file: pkg, asset: {'digest': null}),
      windows: false,
    );
    expect(mac.installer.toString(), '$_base/v1.1.23/$pkg');
  });

  test('rejects incomplete, unpublished and non-stable releases', () {
    for (final change in <Map<String, dynamic>>[
      {'draft': true},
      {'prerelease': true},
      {'tag_name': 'v1.1.23-beta.1'},
      {'tag_name': null},
      {'assets': []},
    ]) {
      expect(() => _windows({..._release(), ...change}), throwsFormatException);
    }
  });

  test('requires the exact uploaded Windows installer URL and metadata', () {
    for (final asset in <Map<String, Object?>>[
      {'name': 'renamed.exe'},
      {'state': 'open'},
      {'browser_download_url': '$_base/v1.1.22/$_exe'},
      {'browser_download_url': 'https://example.com/v1.1.23/$_exe'},
      {'browser_download_url': '$_base/v1.1.23/$_exe?other=true'},
      {'size': 0},
      {'size': 256 * 1024 * 1024 + 1},
      {'digest': null},
      {'digest': 'sha256:abcd'},
      {'digest': 'md5:$_digest'},
    ]) {
      expect(
        () => _windows(_release(asset: asset)),
        throwsFormatException,
        reason: asset.toString(),
      );
    }
  });

  group('Windows installer download', () {
    late Directory temp;
    final release = _windows(_release());

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('pos-update-test-');
    });
    tearDown(() => temp.delete(recursive: true));

    test('allows GitHub asset redirects and rejects unrelated hosts', () async {
      Future<File> redirected(String host) {
        final url = 'https://$host/ticket';
        return downloadPosInstaller(
          release,
          tempRoot: temp,
          client: MockClient((request) async {
            expect(request.followRedirects, isFalse);
            if (request.url == release.installer) {
              return http.Response('', 302, headers: {'location': url});
            }
            expect(request.url.toString(), url);
            return http.Response.bytes(_bytes, 200);
          }),
        );
      }

      await expectLater(redirected('example.com'), throwsFormatException);
      expect(await temp.list().toList(), isEmpty);
      final installer = await redirected(
        'release-assets.githubusercontent.com',
      );
      expect(await installer.readAsBytes(), _bytes);
    });

    test(
      'verifies streamed bytes in a fresh folder for each download',
      () async {
        final client = MockClient.streaming((request, _) async {
          expect(request.method, 'GET');
          expect(request.url, release.installer);
          return http.StreamedResponse(
            Stream.fromIterable([_bytes.sublist(0, 2), _bytes.sublist(2)]),
            200,
          );
        });
        final progress = <double>[];
        final first = await downloadPosInstaller(
          release,
          client: client,
          tempRoot: temp,
          progress: progress.add,
        );
        expect(await first.readAsBytes(), _bytes);
        expect(first.parent.parent.path, temp.path);
        expect(progress.last, 1.0);
        final next = await downloadPosInstaller(
          release,
          client: client,
          tempRoot: temp,
        );
        expect(next.parent.path, isNot(first.parent.path));
        expect(await first.readAsBytes(), _bytes);
      },
    );

    test(
      'removes partial files on HTTP, size, digest or stream failure',
      () async {
        Stream<List<int>> interrupted() async* {
          yield _bytes.sublist(0, 2);
          throw const SocketException('offline');
        }

        for (final response in [
          http.StreamedResponse(Stream.value(_bytes), 404),
          http.StreamedResponse(Stream.value(_bytes.sublist(0, 3)), 200),
          http.StreamedResponse(Stream.value([..._bytes, 1]), 200),
          http.StreamedResponse(Stream.value([..._bytes]..last = 3), 200),
          http.StreamedResponse(interrupted(), 200),
        ]) {
          await expectLater(
            downloadPosInstaller(
              release,
              client: MockClient.streaming((_, _) async => response),
              tempRoot: temp,
            ),
            throwsA(isA<Exception>()),
          );
          expect(await temp.list().toList(), isEmpty);
        }
      },
    );
  });
}
