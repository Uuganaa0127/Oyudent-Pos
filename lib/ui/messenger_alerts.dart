part of '../main.dart';

extension _ShellMessenger on _PosShellState {
  void _resetSocialPage() {
    _socialKey = GlobalKey<_SocialRepliesState>();
    _initialChat = null;
  }

  void _stopMessenger() {
    _alerts?.close();
    _alerts = null;
    _loginVault?.close();
    _loginVault = null;
    _pendingChats.clear();
    _watchStatus.clear();
    _resetSocialPage();
  }

  void _startMessenger() {
    final account = activeDraftUser;
    if (account == null || account.trim().isEmpty) return;
    _alerts?.close();
    _loginVault?.close();
    final loginVault = _loginVault = MessengerLoginVault(
      widget.messengerVault,
      account,
    );
    late final MessengerAlerts monitor;
    monitor = MessengerAlerts(
      account: account,
      branchIds: [for (final row in apiBranches) row['id'].toString()],
      vault: loginVault,
      onStatus: (branch, status) {
        if (!mounted || _alerts != monitor || activeDraftUser != account)
          return;
        _updateChats(() {
          _watchStatus[branch] = status;
          if (status == MessengerWatchStatus.disconnected ||
              status == MessengerWatchStatus.reconnect) {
            _pendingChats.removeWhere((key, _) => key.$1 == branch);
          }
        });
      },
      onAlert: (alert) {
        if (!mounted || _alerts != monitor || activeDraftUser != account)
          return;
        _updateChats(() {
          final key = (alert.branch, alert.threadId);
          _pendingChats.remove(key);
          _pendingChats[key] = alert;
          // Only retain navigation targets for recent conversations.
          if (_pendingChats.length > 50)
            _pendingChats.remove(_pendingChats.keys.first);
        });
      },
    );
    _alerts = monitor;
    for (final row in apiBranches) {
      if (SalesWarehouse.forBranch(row) != null)
        monitor.start(row['id'].toString());
    }
  }

  void _messengerLinkChanged(String branch, bool linked) {
    if (!mounted || branch != selectedBranchId) return;
    _updateChats(() {
      _pendingChats.removeWhere((key, _) => key.$1 == branch);
      _initialChat = null;
      _watchStatus.remove(branch);
    });
    if (linked) {
      _alerts?.start(branch);
    } else {
      _alerts?.stop(branch);
    }
  }

  void _viewedChat(
    String branch,
    String pageId,
    MessengerThread thread,
    List<MessengerMessage> messages,
  ) {
    _alerts?.viewed(branch, pageId, messages);
    final alert = _pendingChats[(branch, thread.id)];
    if (alert != null &&
        alert.pageId == pageId &&
        alert.customerId == thread.customerId &&
        messages.any(
          (m) => m.id == alert.messageId && m.senderId == thread.customerId,
        )) {
      _dismissChat(alert);
    }
  }

  void _dismissChat(MessengerAlert alert) {
    final key = (alert.branch, alert.threadId);
    if (mounted && _pendingChats[key] == alert) {
      _updateChats(() => _pendingChats.remove(key));
    }
  }

  Future<void> _openChat(MessengerAlert alert) async {
    final owner = _alerts;
    bool current() =>
        mounted &&
        owner != null &&
        owner == _alerts &&
        _pendingChats[(alert.branch, alert.threadId)] == alert;
    if (!current() ||
        _openingChat ||
        apiBusy ||
        checkoutBusy ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    final branch = apiBranches
        .where((r) => r['id'].toString() == alert.branch)
        .firstOrNull;
    if (branch == null || SalesWarehouse.forBranch(branch) == null) return;
    final editor = _socialKey.currentState;
    final inbox = editor?.inboxKey.currentState;
    if (printedOrder != null || inbox?.locked == true) {
      _notice(
        context,
        _t(
          'Одоогийн үйлдлээ дуусгаад чатаа нээнэ үү.',
          'Finish the current action before opening Messenger.',
        ),
      );
      return;
    }
    _openingChat = true;
    try {
      if (inbox != null &&
          alert.branch == selectedBranchId &&
          inbox.page?.id == alert.pageId &&
          inbox.selected?.id == alert.threadId &&
          inbox.selected?.customerId == alert.customerId) {
        await inbox._select(inbox.selected!);
        return;
      }
      if (editor != null &&
          !editor.demo &&
          (editor.draft.text.trim().isNotEmpty ||
              editor.input.text.trim().isNotEmpty)) {
        final discard = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(_t('Өөр чат нээх үү?', 'Open another conversation?')),
            content: Text(
              _t(
                'Одоогийн илгээгээгүй ноорог арилна.',
                'Opening the new conversation will clear the current unsent draft.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(_t('Нооргоо хадгалж үлдэх', 'Keep draft')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(_t('Чат нээх', 'Open chat')),
              ),
            ],
          ),
        );
        if (discard != true || !current()) return;
      }
      if (selectedBranchId != alert.branch) await _selectApiBranch(branch);
      if (!current() ||
          selectedBranchId != alert.branch ||
          apiBusy ||
          checkoutBusy ||
          printedOrder != null)
        return;
      _updateChats(() {
        _resetSocialPage();
        _initialChat = alert;
        page = _PosPage.social;
        loanCompanyFilter = null;
      });
    } finally {
      _openingChat = false;
    }
  }

  Widget _withMessengerAlerts(Widget child) {
    final latest = <String, MessengerAlert>{};
    final counts = <String, int>{};
    for (final alert in _pendingChats.values) {
      latest[alert.branch] = alert;
      counts[alert.branch] = (counts[alert.branch] ?? 0) + 1;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (latest.isNotEmpty)
          Positioned(
            right: 12,
            top: 12,
            child: _MessengerBanners(
              key: ObjectKey(_pendingChats.values.last),
              count: _pendingChats.length,
              t: _t,
              cards: [
                for (final alert in latest.values)
                  _chatCard(alert, counts[alert.branch]!),
              ],
            ),
          ),
      ],
    );
  }

  Widget _chatCard(MessengerAlert alert, int count) {
    final row = apiBranches.firstWhere(
      (r) => r['id'].toString() == alert.branch,
    );
    final branchName = SalesWarehouse.forBranch(row) == SalesWarehouse.oimon
        ? 'Oyudent · Oimon'
        : 'Centech · River Garden';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        liveRegion: true,
        child: Material(
          color: panelColor,
          elevation: 8,
          shadowColor: const Color(0x55112342),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: lineColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('messenger-alert-${alert.branch}'),
            onTap: () => _openChat(alert),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 19,
                    backgroundColor: activeSurface,
                    child: Icon(Icons.facebook, color: green, size: 26),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          branchName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          count == 1
                              ? _t('Шинэ зурвас ирлээ', 'New Messenger message')
                              : _t(
                                  '$count чатад шинэ зурвас',
                                  '$count chats with new messages',
                                ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            color: ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _t('Чат нээх →', 'Open chat →'),
                          style: const TextStyle(
                            fontSize: 13,
                            color: green,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('messenger-dismiss-${alert.branch}'),
                    tooltip: _t('Мэдэгдлийг хаах', 'Dismiss notification'),
                    onPressed: () => _dismissChat(alert),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The toast contracts to a badge so it doesn't keep covering register controls.
class _MessengerBanners extends StatefulWidget {
  const _MessengerBanners({
    super.key,
    required this.count,
    required this.t,
    required this.cards,
  });
  final int count;
  final String Function(String, String) t;
  final List<Widget> cards;
  @override
  State<_MessengerBanners> createState() => _MessengerBannersState();
}

class _MessengerBannersState extends State<_MessengerBanners> {
  Timer? timer;
  bool expanded = true;
  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    timer?.cancel();
    timer = Timer(const Duration(seconds: 12), () {
      if (mounted) setState(() => expanded = false);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!expanded) {
      return Tooltip(
        message: widget.t('Шинэ зурвасууд', 'New Messenger chats'),
        child: FilledButton.icon(
          key: const ValueKey('messenger-alert-badge'),
          onPressed: () {
            setState(() => expanded = true);
            _startTimer();
          },
          icon: const Icon(Icons.mark_chat_unread_outlined, size: 19),
          label: Text('${widget.count}'),
        ),
      );
    }
    final size = MediaQuery.sizeOf(context);
    return MouseRegion(
      onEnter: (_) => timer?.cancel(),
      onExit: (_) => _startTimer(),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.max(1, math.min(size.width - 24, 340)),
          maxHeight: math.max(1, size.height - 84),
        ),
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.only(left: 8, top: 6, right: 4, bottom: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: widget.cards),
        ),
      ),
    );
  }
}
