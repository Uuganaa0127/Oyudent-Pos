import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import 'timed_http.dart';

const _repo = 'Uuganaa0127/Oyudent-Pos';
const _timeout = Duration(seconds: 30);
const _badRelease = FormatException('Хувилбарын мэдээлэл буруу байна.');
const _badDownload = FormatException(
  'Суулгагчийн хэмжээ эсвэл SHA-256 таарахгүй байна. Шинэчлэлтийг зогсоолоо.',
);

class PosRelease {
  final String installed, latest;
  final Uri? installer;
  final int size;
  final String? sha256;
  const PosRelease._(
    this.installed,
    this.latest, [
    this.installer,
    this.size = 0,
    this.sha256,
  ]);
}

// Maintain compatibility with the x.y.z tag and filename rules of older tills.
PosRelease parsePosRelease(
  String installed,
  Map<String, dynamic> data, {
  required bool windows,
}) {
  final current = RegExp(r'^(\d+\.\d+\.\d+)(?:\+\d+)?$')
      .firstMatch(installed)
      ?.group(1);
  final tag = data['tag_name'];
  final latest = tag is String
      ? RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch(tag)?.group(1)
      : null;
  if (current == null ||
      latest == null ||
      data['draft'] == true ||
      data['prerelease'] == true) {
    throw _badRelease;
  }
  final a = latest.split('.').map(int.parse).toList();
  final b = current.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    if (a[i] > b[i]) break;
    if (a[i] < b[i] || i == 2) return PosRelease._(current, latest);
  }
  final name = windows
      ? 'Oyudent-POS-$latest-windows-x64.exe'
      : 'Oyudent-POS-$latest.pkg';
  final url = Uri.https('github.com', '/$_repo/releases/download/$tag/$name');
  final assets = data['assets'];
  if (assets is! List) throw _badRelease;
  final asset = assets
      .whereType<Map>()
      .where((r) => r['name'] == name && r['state'] == 'uploaded')
      .firstOrNull;
  if (asset == null) {
    throw FormatException(
      '$latest хувилбарын ${windows ? 'Windows' : 'macOS'} суулгагч нийтлэгдээгүй байна.',
    );
  }
  if (asset['browser_download_url'] != url.toString()) throw _badRelease;
  if (!windows) return PosRelease._(current, latest, url);
  final size = asset['size'];
  final digest = RegExp(r'^sha256:([0-9a-f]{64})$')
      .firstMatch('${asset['digest']}')
      ?.group(1);
  if (size is! int || size < 1 || size > 256 * 1024 * 1024 || digest == null) {
    throw _badRelease;
  }
  return PosRelease._(current, latest, url, size, digest);
}

Future<PosRelease> checkPosRelease(
  String installed, {
  required bool windows,
  http.Client? client,
}) async {
  final response = await timedHttp(
    'Шинэчлэлт шалгах',
    const Duration(seconds: 12),
    (c) => c.get(
      Uri.https('api.github.com', '/repos/$_repo/releases/latest'),
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Oyudent-POS',
      },
    ),
    session: client,
  );
  if (response.statusCode == 404) {
    throw const FormatException('Нийтэд нээлттэй хувилбар олдсонгүй.');
  }
  if (response.statusCode != 200)
    throw HttpException('GitHub HTTP ${response.statusCode}');
  final data = jsonDecode(utf8.decode(response.bodyBytes));
  if (data is! Map<String, dynamic>) throw _badRelease;
  return parsePosRelease(installed, data, windows: windows);
}

Future<http.StreamedResponse> _openInstaller(
  http.Client client,
  Uri url,
) async {
  // GitHub redirects public binaries to a short-lived HTTPS asset URL.
  for (var hops = 0; hops < 4; hops++) {
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers['User-Agent'] = 'Oyudent-POS';
    final response = await client.send(request).timeout(_timeout);
    if (response.statusCode == 200) return response;
    await response.stream.listen(null).cancel();
    final location = response.headers['location'];
    if (![301, 302, 303, 307, 308].contains(response.statusCode) ||
        location == null) {
      throw HttpException('GitHub HTTP ${response.statusCode}');
    }
    url = url.resolve(location);
    if (url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        !const {
          'github.com',
          'release-assets.githubusercontent.com',
          'objects.githubusercontent.com',
        }.contains(url.host)) {
      throw _badRelease;
    }
  }
  throw _badRelease;
}

/// Return a runnable file only after verifying the bytes actually on disk.
/// The caller closes its dedicated client on completion or cancellation.
Future<File> downloadPosInstaller(
  PosRelease release, {
  required http.Client client,
  required Directory tempRoot,
  void Function(double)? progress,
}) async {
  final url = release.installer;
  if (url == null || release.sha256 == null) throw _badRelease;
  final directory = await tempRoot.createTemp('oyudent-pos-update-');
  try {
    final response = await _openInstaller(client, url);
    if (response.contentLength != null &&
        response.contentLength != release.size) {
      await response.stream.listen(null).cancel();
      throw _badDownload;
    }
    final partial = File('${directory.path}/installer.part');
    final output = await partial.open(mode: FileMode.write);
    var total = 0;
    final clock = Stopwatch()..start();
    try {
      await for (final bytes in response.stream.timeout(_timeout)) {
        total += bytes.length;
        if (total > release.size ||
            clock.elapsed > const Duration(minutes: 10)) {
          throw _badDownload;
        }
        await output.writeFrom(bytes);
        progress?.call(total / release.size);
      }
    } finally {
      await output.close();
    }
    if (total != release.size ||
        (await crypto.sha256.bind(partial.openRead()).single).toString() !=
            release.sha256) {
      throw _badDownload;
    }
    return await partial.rename('${directory.path}/${url.pathSegments.last}');
  } catch (_) {
    await directory.delete(recursive: true);
    rethrow;
  }
}

Future<void> launchPosInstaller(File installer) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows only');
  await Process.start(installer.path, [
    '/SILENT',
    '/NORESTART',
    '/NOCLOSEAPPLICATIONS',
    '/NORESTARTAPPLICATIONS',
    '/POSUPDATE=1',
    '/POSPID=$pid',
  ], mode: ProcessStartMode.detached);
}
