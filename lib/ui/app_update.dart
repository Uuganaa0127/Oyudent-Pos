part of '../main.dart';

Future<PosRelease> _checkPosRelease() async {
  final manifest = await rootBundle.loadString('pubspec.yaml');
  final version = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(manifest)?.group(1);
  if (version == null)
    throw const FormatException('Хувилбарын дугаар олдсонгүй.');
  return checkPosRelease(version, windows: Platform.isWindows);
}

extension _UpdateActions on _PosShellState {
  String? _updateBlocker() {
    if (!mounted || _offline) return 'Онлайн горимд шилжинэ үү.';
    if (page != _PosPage.sales) {
      return 'Ажлаа хадгалаад Борлуулалт хэсгээс шинэчилнэ үү.';
    }
    if (cart.isNotEmpty || printedOrder != null || checkoutBusy) {
      return 'Эхлээд одоогийн борлуулалтаа дуусгана уу.';
    }
    if (apiBusy ||
        synchronizing ||
        _scanning ||
        _openingChat ||
        loanView.currentState?.busy == true ||
        _daily?.busy == true) {
      return 'Одоогийн үйлдэл дууссаны дараа дахин оролдоно уу.';
    }
    return null;
  }

  // Recheck the live release even if the startup badge is several days old.
  Future<void> _showPosUpdate() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(blocker: _updateBlocker),
  );
}

class _UpdateDialog extends StatefulWidget {
  final String? Function() blocker;

  const _UpdateDialog({required this.blocker});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late final _release = _checkPosRelease();
  http.Client? _client;
  double? _progress;
  String? _error;
  bool _launching = false;
  bool _cancelled = false;

  @override
  void dispose() {
    _cancelled = true;
    _client?.close();
    super.dispose();
  }

  Future<void> _update(PosRelease release) async {
    if (_launching || _progress != null || _cancelled) return;
    if (!Platform.isWindows) {
      final link = release.installer.toString();
      try {
        final result = await Process.run('/usr/bin/open', [link]);
        if (result.exitCode != 0) throw StateError('Browser unavailable');
        if (mounted) Navigator.pop(context);
      } catch (_) {
        if (mounted) setState(() => _error = 'Хөтчөөр татах холбоос\n$link');
      }
      return;
    }
    final reason = widget.blocker();
    if (reason != null) {
      setState(() => _error = reason);
      return;
    }
    final client = _client = http.Client();
    setState(() {
      _progress = 0;
      _error = null;
    });
    File? file;
    var started = false;
    try {
      file = await downloadPosInstaller(
        release,
        client: client,
        tempRoot: Directory.systemTemp,
        progress: (value) {
          if (mounted && !_cancelled) setState(() => _progress = value);
        },
      );
      if (!mounted || _cancelled) return;
      // A scheduled report or sync may have started while downloading.
      final blocked = widget.blocker();
      if (blocked != null) throw FormatException(blocked);
      setState(() => _launching = true);
      await launchPosInstaller(file);
      started = true;
      // Inno waits for this process and restarts the installed copy on success.
      await WidgetsBinding.instance.exitApplication(ui.AppExitType.required);
    } catch (e) {
      if (mounted && !_cancelled) {
        _error = e is FormatException ? e.message : 'Шинэчлэлтийг эхлүүлж чадсангүй. Холболт болон дискний зайг шалгаад дахин оролдоно уу.';
      }
    } finally {
      client.close();
      _client = null;
      if (started) {
        // An engine that cannot close automatically must not start a second installer.
        if (mounted)
          setState(
            () => _error = 'Суулгагч ажиллаж байна. POS цонхыг хаана уу.',
          );
      } else {
        if (file != null) {
          try {
            await file.parent.delete(recursive: true);
          } on FileSystemException {
            /* in use */
          }
        }
        if (mounted && !_cancelled) {
          setState(() {
            _progress = null;
            _launching = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _progress == null,
    child: FutureBuilder<PosRelease>(
      future: _release,
      builder: (ctx, state) {
        final info = state.data;
        final windows = Platform.isWindows;
        final progress = _progress;
        final error = state.error;
        final offered = info?.installer != null;
        return AlertDialog(
          title: const Text('Oyudent POS · Шинэчлэлт'),
          content: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (error != null)
                  Text(
                    error is FormatException ? error.message : 'Хувилбар шалгаж чадсангүй. Холболтоо шалгаад дахин оролдоно уу.',
                  )
                else if (info == null)
                  const LinearProgressIndicator()
                else if (!offered)
                  Text(
                    'Суулгасан хувилбар ${info.installed}. Шинэчлэлт шаардлагагүй.',
                  )
                else ...[
                  Text(
                    '${info.installed} → ${info.latest}',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  if (windows && progress == null)
                    Text(
                      '${(info.size / 1048576).toStringAsFixed(1)} МБ татаж шалгасны дараа POS хаагдаж, шинэчлэгдээд дахин нээгдэнэ.',
                    )
                  else if (progress != null) ...[
                    LinearProgressIndicator(
                      value: progress >= 1 ? null : progress,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _launching
                          ? 'Суулгагчийг эхлүүлж байна…'
                          : progress >= 1
                          ? 'Файлыг шалгаж байна…'
                          : 'Татаж байна · ${(progress * 100).floor()}%',
                    ),
                  ],
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    _error!,
                    style: const TextStyle(color: warningInk),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (!_launching)
              TextButton(
                onPressed: () {
                  if (_launching) return;
                  _cancelled = true;
                  _client?.close();
                  Navigator.pop(ctx);
                },
                child: Text(progress == null ? 'Хаах' : 'Болих'),
              ),
            if (info != null && offered && progress == null)
              FilledButton.icon(
                icon: const Icon(Icons.download),
                label: Text(windows ? 'Шинэчлэх' : 'Суулгагч татах'),
                onPressed: () => _update(info),
              ),
          ],
        );
      },
    ),
  );
}
