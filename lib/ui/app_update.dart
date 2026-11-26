part of '../main.dart';

typedef _PosRelease = ({String installed, String latest, Uri? installer});

Future<_PosRelease> _checkPosRelease() async {
  final manifest = await rootBundle.loadString('pubspec.yaml');
  final installed = RegExp(
    r'^version:\s*(\d+\.\d+\.\d+)',
    multiLine: true,
  ).firstMatch(manifest)!.group(1)!;
  const repo = 'Uuganaa0127/Oyudent-Pos';
  final response = await timedHttp(
    'Шинэчлэлт шалгах',
    const Duration(seconds: 10),
    (client) => client.get(
      Uri.https('api.github.com', '/repos/$repo/releases/latest'),
      headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Oyudent-POS',
      },
    ),
  );
  if (response.statusCode == 404)
    throw const FormatException('Нийтэд нээлттэй хувилбар олдсонгүй.');
  if (response.statusCode != 200)
    throw HttpException('GitHub HTTP ${response.statusCode}');
  final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
  final tag = data['tag_name'].toString();
  final match = RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch(tag);
  if (match == null)
    throw const FormatException('Хувилбарын дугаар танигдсангүй.');
  final latest = match.group(1)!;
  final a = latest.split('.').map(int.parse).toList(),
      b = installed.split('.').map(int.parse).toList();
  final difference =
      [for (var i = 0; i < 3; i++) a[i] - b[i]]
          .where((d) => d != 0)
          .firstOrNull ??
      0;
  Uri? link;
  if (difference > 0) {
    final filename = Platform.isMacOS
        ? 'Oyudent-POS-$latest.pkg'
        : 'Oyudent-POS-$latest-windows-x64.exe';
    final asset = _asMapList(data['assets'])
        .where((r) => r['name'] == filename && r['state'] == 'uploaded')
        .firstOrNull;
    if (asset != null && (Platform.isMacOS || Platform.isWindows)) {
      final expected = Uri.https(
        'github.com',
        '/$repo/releases/download/$tag/$filename',
      );
      if (asset['browser_download_url'] == expected.toString()) link = expected;
    }
    if (link == null)
      throw FormatException('$latest хувилбарын суулгагч нийтлэгдээгүй байна.');
  }
  return (installed: installed, latest: latest, installer: link);
}

Future<void> _showPosUpdate(
  BuildContext context, {
  _PosRelease? release,
}) async {
  final future = release == null ? _checkPosRelease() : Future.value(release);
  await showDialog<void>(
    context: context,
    builder: (ctx) => FutureBuilder<_PosRelease>(
      future: future,
      builder: (ctx, state) {
        final info = state.data, link = info?.installer;
        return AlertDialog(
          title: const Text('Oyudent POS · Шинэчлэлт'),
          content: Text(
            state.hasError
                ? 'Шалгаж чадсангүй. ${state.error}'
                : info == null
                ? 'Шалгаж байна…'
                : link == null
                ? 'Суулгасан хувилбар ${info.installed}. Шинэчлэлт шаардлагагүй.'
                : '${info.installed} → ${info.latest}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Хаах'),
            ),
            if (link != null)
              FilledButton.icon(
                icon: const Icon(Icons.download),
                label: const Text('Суулгагч татах'),
                onPressed: () async {
                  try {
                    final proc = await Process.run(
                      Platform.isMacOS ? '/usr/bin/open' : 'explorer.exe',
                      [link.toString()],
                    );
                    if (Platform.isMacOS && proc.exitCode != 0)
                      throw StateError('Browser unavailable');
                    if (ctx.mounted) Navigator.pop(ctx);
                  } catch (_) {
                    if (ctx.mounted)
                      await showDialog<void>(
                        context: ctx,
                        builder: (c) => AlertDialog(
                          title: const Text('Хөтчөөр татах холбоос'),
                          content: SelectableText(link.toString()),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c),
                              child: const Text('Хаах'),
                            ),
                          ],
                        ),
                      );
                  }
                },
              ),
          ],
        );
      },
    ),
  );
}
