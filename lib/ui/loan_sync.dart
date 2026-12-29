part of '../main.dart';

extension _LoanManualSync on _PosLoansState {
  Future<void> downloadLoans() async {
    final server = widget.server, original = book, account = widget.accountId;
    if (server == null || widget.readError || !widget.available) return;
    try {
      final snapshot = await LoanSnapshot.fetch(server);
      if (!mounted || account != widget.accountId || !identical(original, book))
        return;
      final merged = snapshot.merge(original);
      if (!widget.save(merged)) return;
      refreshSync(() {
        offline = false;
        syncStatus = snapshot.warnings.isEmpty
            ? null
            : snapshot.warnings.join('\n');
      });
    } catch (e) {
      if (mounted)
        refreshSync(() {
          offline = true;
          syncStatus =
              'Серверээс шинэчилж чадсангүй. Хадгалсан мэдээллийг харуулж байна. ${_loanTransferError(e)}';
        });
    }
  }

  Future<void> synchronize() async {
    final server = widget.server, rights = access;
    if (busy || server == null || rights == null || widget.readError) return;
    final local = book;
    final eligible = unsent;
    final conflicts = loanSyncConflicts(local, eligible);
    final selectable = eligible
        .where((loan) => !conflicts.containsKey(loan))
        .toSet();
    final selected = selectable.toSet();
    final queue = local.pending;
    var includePayments = rights.mark && queue.isNotEmpty;
    if (eligible.isNotEmpty || queue.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            scrollable: true,
            title: const Text('Синк хийх'),
            content: SizedBox(
              width: 510,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Сонгосон гэрээ, төлөлтийг илгээж, серверийн мэдээллийг шинэчилнэ. Ноорог, валютын гэрээг илгээхгүй.',
                  ),
                  if (eligible.isNotEmpty) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value:
                          selected.isNotEmpty &&
                          selected.length == selectable.length,
                      title: Text(
                        'Дотоод гэрээ (${selected.length}/${eligible.length})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onChanged: selectable.isEmpty
                          ? null
                          : (v) => update(() {
                              if (v == true) {
                                selected.addAll(selectable);
                              } else {
                                selected.clear();
                              }
                            }),
                    ),
                    for (final loan in eligible)
                      CheckboxListTile(
                        dense: true,
                        value: selected.contains(loan),
                        title: Text(loan.name),
                        subtitle: Text(
                          conflicts[loan] ??
                              '${loan.rows.length} төлөлт  ·  ${_loanMoney(loan.total)}',
                          style: conflicts.containsKey(loan)
                              ? const TextStyle(color: warningInk)
                              : null,
                        ),
                        onChanged: !selectable.contains(loan)
                            ? null
                            : (v) => update(() {
                                if (v == true) {
                                  selected.add(loan);
                                } else {
                                  selected.remove(loan);
                                }
                              }),
                      ),
                  ],
                  if (queue.isNotEmpty) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: includePayments,
                      title: Text('Төлөлтийн өөрчлөлт (${queue.length})'),
                      onChanged: rights.mark
                          ? (v) => update(() => includePayments = v == true)
                          : null,
                    ),
                    for (final p in queue)
                      Text(
                        '${p.name}  ·  ${loanDate(p.original.due)}  ·  ${_receiptSummary(p.payment)}',
                      ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Болих'),
              ),
              FilledButton(
                key: const ValueKey('loan-upload-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  selected.isEmpty && !includePayments
                      ? 'Зөвхөн шинэчлэх'
                      : 'Илгээж шинэчлэх',
                ),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted || !identical(local, book)) return;
    }
    final account = widget.accountId, token = widget.api.token;
    bool active() =>
        mounted &&
        widget.accountId == account &&
        widget.api.token == token &&
        !widget.readError;
    bool save(LoanBook next) => active() && widget.save(next);
    await run(() async {
      final result = await _syncLoanChanges(
        local,
        server,
        rights,
        selected.toList(),
        includePayments,
        active: active,
        save: save,
      );
      if (!active()) return;
      final issues = result.issues,
          contracts = result.contracts,
          payments = result.payments;
      refreshSync(() => offline = !result.refreshed);
      refreshSync(
        () => syncStatus = issues.isEmpty ? null : issues.toSet().join('\n'),
      );
      _notice(
        context,
        'Баталгаажсан гэрээ $contracts  ·  Төлөлт $payments${issues.isEmpty ? "  ·  Шинэчиллээ" : "  ·  Шалгах ${issues.length}"}',
        failed: issues.isNotEmpty,
      );
    });
  }

  String _receiptSummary(Installment row) => [
    row.received == null ? 'Баталгаажаагүй' : _loanMoney(row.received!),
    if (row.paidDate != null) loanDate(row.paidDate!),
  ].join(' · ');

  Future<void> resolvePending(PendingLoanPayment pending) async {
    final server = widget.server, before = book;
    if (server == null) {
      _notice(context, 'Төлөлтийг тулгахын тулд онлайнаар нэвтэрнэ үү.');
      return;
    }
    await run(() async {
      final next = await acceptServerPayment(
        before,
        server,
        pending,
        confirm: (live) async {
          if (!mounted || !identical(before, book)) return false;
          return await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(pending.name),
                  content: Text(
                    'Төлөх тов ${loanDate(live.due)}\nЭнэ компьютер · ${_receiptSummary(pending.payment)}\nСервер · ${_receiptSummary(live)}\n\nСерверийн төлөлтийг авбал энэ мөрийн дотоод өөрчлөлт цуцлагдана.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Дотоодыг хэвээр үлдээх'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Серверийн төлөлтийг авах'),
                    ),
                  ],
                ),
              ) ==
              true;
        },
      );
      if (next != null && mounted && identical(before, book)) widget.save(next);
    });
  }

  Widget syncBanner() {
    final stamp = book.lastSyncedAt?.toLocal();
    final server = book.loans.where((l) => l.serverId != null).length;
    final local = book.loans.length - server;
    final disconnected = offline || widget.server == null;
    final text = [
      if (disconnected) 'Офлайн',
      'Сервер $server',
      'Дотоод $local',
      if (book.pending.isNotEmpty)
        'Хүлээгдэж буй төлөлт ${book.pending.length}',
      if (stamp != null)
        'Шинэчилсэн ${loanDate(stamp)} ${stamp.hour.toString().padLeft(2, '0')}:${stamp.minute.toString().padLeft(2, '0')}',
    ].join('   ·   ');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: disconnected ? const Color(0xfffff3dc) : const Color(0xffeef1ff),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                disconnected ? Icons.cloud_off_outlined : Icons.storage_rounded,
                size: 18,
                color: disconnected ? warningInk : violet,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          if (syncStatus != null)
            SelectableText(
              syncStatus!,
              style: const TextStyle(color: warningInk, fontSize: 13),
            ),
        ],
      ),
    );
  }

  Widget heldSchedules(Set<Object?> names) => ExpansionTile(
    title: Text(
      'Тусдаа · Валют болон нягтлах гэрээ (${names.length})',
      style: const TextStyle(color: warningInk, fontSize: 14),
    ),
    children: [
      for (final name in names)
        ExpansionTile(
          title: Text('$name'),
          children: [
            if (book.originalForHeld(name) case final ref?)
              widget.originalActions(ref),
            for (final r in book.excluded.where(
              (r) => r.first == name && r.length >= 6,
            ))
              ListTile(
                dense: true,
                title: Text('${r[2] ?? "—"}  ·  ${r[4] ?? "—"} ${r[3] ?? ""}'),
                subtitle: Text(
                  [
                    if (r.length >= 9)
                      'Төлсөн ${r[6] ?? "—"}  ·  ${r[7] ?? "—"}',
                    if (r.length >= 9 && r[8] != null) r[8].toString(),
                    if (r.length < 9) '${r[5] ?? ""}',
                  ].join('   ·   '),
                ),
              ),
          ],
        ),
    ],
  );
}
