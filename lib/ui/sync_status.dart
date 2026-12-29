part of '../main.dart';

String _syncTime(DateTime? utc, {bool full = false}) {
  if (utc == null) return '—';
  final d = ulaanbaatarClock(utc);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${full ? "${loanDate(d)}  " : ""}${two(d.hour)}:${two(d.minute)}';
}

extension _SyncStatus on _PosShellState {
  File _syncFile(String owner) =>
      _posFile('sync-history', [owner], directory: widget.draftDirectory);

  Iterable<File> _protectedFiles(String account) sync* {
    for (final b in apiBranches) {
      final id = b['id']?.toString();
      if (id != null && id.isNotEmpty) yield _queue(account, id).file;
    }
    if (!localSession || widget.offlineGrant!.includeLoans) {
      final file = loanFile;
      if (file != null) yield file;
    }
  }

  void _preserveForSync(String account, List<String> issues) {
    for (final file in _protectedFiles(account)) {
      PosBackup.save(file, beforeSync: true);
      if (PosBackup.failed(file))
        issues.add('Синкээс өмнөх нөөц хуулбарыг хадгалж чадсангүй.');
    }
  }

  void _recordSync(String account, List<String> issues) {
    final complete =
        queueCounts.values.every((v) => v == 0) &&
        !loanReadError &&
        !loanBook.loans.any((l) => l.serverId == null) &&
        loanBook.pending.isEmpty;
    final log = syncLog.record(
      widget.reportClock(),
      issues,
      complete: complete,
    );
    try {
      _writeLocal(_syncFile(account), log.json(account));
      syncLog = log;
    } on FileSystemException {
      issues.add('Синкийн түүхийг хадгалж чадсангүй.');
      syncLog = log.record(widget.reportClock(), issues, complete: false);
    }
  }

  Future<void> _syncDetail() async {
    final owner = activeDraftUser;
    if (owner == null) return;
    final files = _protectedFiles(owner).toList();
    final open = <String>[];
    for (final b in apiBranches) {
      final id = b['id'].toString();
      try {
        for (final row in _queue(owner, id).read()) {
          if (row['sent'] == true) continue;
          open.add(
            "${_refName(b)}  ·  № ${row['body']['invoiceNumber']}  ·  ${row['issue'] ?? 'Синк хүлээж байна'}",
          );
        }
      } on Exception {
        open.add('${_refName(b)} · Бүртгэл уншигдахгүй байна.');
      }
    }
    final issues = localSession ? <String>[] : syncLog.issues;
    final contracts = loanBook.loans.where((l) => l.serverId == null);
    final detail = <String>[
      ...open,
      for (final l in contracts) 'Гэрээ · ${l.name}',
      for (final p in loanBook.pending)
        'Төлөлт · ${p.name} · ${loanDate(p.original.due)}',
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Синкийн түүх ба нөөц хуулбар'),
        content: SizedBox(
          width: 525,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Сүүлд бүрэн синк хийсэн   ${_syncTime(syncLog.lastSuccess, full: true)}',
              ),
              Text(
                'Сүүлд оролдсон   ${_syncTime(syncLog.attempt, full: true)}',
              ),
              if (issues.isNotEmpty) ...[
                const Divider(height: 24),
                const Text(
                  'Сүүлийн синкийн алдаа',
                  style: TextStyle(
                    color: errorInk,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SelectableText(issues.join('\n')),
              ],
              const Divider(height: 24),
              Text(
                'Илгээхээр хүлээж буй  ·  ${detail.length}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (detail.isNotEmpty) SelectableText(detail.join('\n')),
              if (loanBook.drafts.isNotEmpty)
                Text('Ноорог ${loanBook.drafts.length} · синк хийхгүй'),
              const Divider(height: 24),
              const Text(
                'Автомат нөөц хуулбар',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const Text(
                'Борлуулалтын дараалал ба зээлийн сүүлийн хоёр хувилбар, синкийн өмнөх хуулбар энэ компьютерт хадгалагдана. Хуулбарыг автоматаар дахин илгээхгүй.',
                style: TextStyle(color: muted, fontSize: 13),
              ),
              for (final f in files)
                if (f.existsSync() || PosBackup.failed(f))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SelectableText(
                      PosBackup.failed(f)
                          ? 'Хуулбар үүссэнгүй · ${f.path}'
                          : PosBackup.location(f).parent.path,
                      style: TextStyle(
                        fontSize: 12,
                        color: PosBackup.failed(f) ? errorInk : green,
                      ),
                    ),
                  ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Хаах'),
          ),
        ],
      ),
    );
  }

  Widget _statusBar() {
    final owner = activeDraftUser;
    final pending = queueCounts.values
        .where((v) => v > 0)
        .fold(0, (a, b) => a + b);
    final contracts = loanBook.loans.where((l) => l.serverId == null).length;
    final online = !_offline && isApiConnected;
    final trouble =
        queueCounts.values.contains(-1) ||
        loanReadError ||
        syncLog.issues.isNotEmpty ||
        (owner != null && _protectedFiles(owner).any(PosBackup.failed));
    final state = synchronizing
        ? _t('Синк хийж байна', 'Syncing')
        : _offline
        ? _t('Офлайн', 'Offline')
        : online
        ? _t('Онлайн', 'Online')
        : apiBusy
        ? _t('Холбож байна', 'Connecting')
        : _t('Холболтгүй', 'Disconnected');
    final last = syncLog.lastSuccess;
    final today = loanDate(ulaanbaatarClock(widget.reportClock()));
    final time = _syncTime(
      last,
      full: last != null && loanDate(ulaanbaatarClock(last)) != today,
    );
    Widget item(IconData icon, String label, {Color color = _railMuted}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 12,
            fontFeatures: _figures,
          ),
        ),
        const SizedBox(width: 18),
      ],
    );
    return Material(
      color: _rail,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 44,
          child: LayoutBuilder(
            builder: (_, c) {
              final compact = c.maxWidth < 760;
              return Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: _t(
                        'Синкийн түүх ба нөөц хуулбар',
                        'Sync history and backups',
                      ),
                      child: InkWell(
                        key: const ValueKey('sync-status'),
                        onTap: owner == null ? null : _syncDetail,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                children: [
                                  item(
                                    Icons.circle,
                                    state,
                                    color: online ? _mint : Colors.amber,
                                  ),
                                  item(
                                    Icons.receipt_long_outlined,
                                    '${compact ? "" : _t("Борлуулалт ", "Sales ")}$pending',
                                  ),
                                  item(
                                    Icons.description_outlined,
                                    '${compact ? "" : _t("Гэрээ ", "Agreements ")}$contracts',
                                  ),
                                  if (loanBook.pending.isNotEmpty)
                                    item(
                                      Icons.payments_outlined,
                                      '${compact ? "" : _t("Төлөлт ", "Payments ")}${loanBook.pending.length}',
                                    ),
                                  item(
                                    Icons.history,
                                    '${compact ? "" : _t("Сүүлийн синк ", "Last sync ")}$time',
                                  ),
                                  if (trouble)
                                    item(
                                      Icons.warning_amber_rounded,
                                      _t('Шалгах', 'Check'),
                                      color: Colors.amber,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: compact ? 148 : 210,
                    child: _syncButton(false),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
