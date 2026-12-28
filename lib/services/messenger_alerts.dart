import 'dart:async';

import 'messenger_api.dart';
import 'messenger_session.dart';
import 'messenger_vault.dart';

enum MessengerWatchStatus { disconnected, active, retrying, reconnect }

/// A navigation target. Customer names and message content stay in the inbox.
class MessengerAlert {
  const MessengerAlert({
    required this.branch,
    required this.pageId,
    required this.threadId,
    required this.customerId,
    required this.messageId,
  });

  final String branch, pageId, threadId, customerId, messageId;
}

/// Owned by a single signed-in POS account. Each linked Page has an independent
/// session and clock, so a slow or revoked Page can't block the other one.
class MessengerAlerts {
  MessengerAlerts({
    required String account,
    required List<String> branchIds,
    required MessengerVault vault,
    required void Function(MessengerAlert) onAlert,
    this.onStatus,
    DateTime Function() clock = DateTime.now,
    MessengerApi Function(String) create = MessengerApi.alerts,
  }) : _account = account,
       _branches = List.unmodifiable(branchIds),
       _vault = vault,
       _onAlert = onAlert,
       _clock = clock,
       _create = create;

  final void Function(String branch, MessengerWatchStatus status)? onStatus;
  final String _account;
  final List<String> _branches;
  final MessengerVault _vault;
  final void Function(MessengerAlert) _onAlert;
  final DateTime Function() _clock;
  final MessengerApi Function(String) _create;
  final _watching = <String, _PageWatch>{};
  bool _closed = false;

  /// Also called after a link or token replacement. Never reuse a previous
  /// Page's baseline or an in-flight response from an earlier connection.
  void start(String branch) {
    if (_closed ||
        _account.trim().isEmpty ||
        branch.trim().isEmpty ||
        !_branches.contains(branch)) {
      return;
    }
    stop(branch);
    final watch = _PageWatch(
      MessengerSession(
        account: _account,
        branch: branch,
        branchIds: _branches,
        vault: _vault,
        create: _create,
      ),
    );
    _watching[branch] = watch;
    unawaited(_poll(watch));
  }

  // A cashier may read a conversation before the next background poll.
  void viewed(String branch, String pageId, List<MessengerMessage> messages) {
    final watch = _watching[branch];
    if (watch == null || watch.session.page?.id != pageId) return;
    for (final message in messages.take(5)) {
      if (message.recipientId == pageId) watch.remember(message.id);
    }
  }

  void stop(String branch) {
    _watching.remove(branch)?.close();
  }

  void close() {
    _closed = true;
    for (final watch in _watching.values) {
      watch.close();
    }
    _watching.clear();
  }

  Future<void> _poll(_PageWatch watch) async {
    final session = watch.session;
    final branch = session.branch;
    bool current() => !_closed && identical(_watching[branch], watch);
    if (!current()) return;
    var delay = const Duration(seconds: 20);
    try {
      final now = _clock().toUtc();
      final page = session.page;
      final MessengerInbox? inbox;
      if (page == null) {
        inbox = await session.restore();
      } else {
        // Respect removal or replacement from another POS window too.
        final saved = await _vault.read(_account, branch);
        if (!current()) return;
        if (saved?.pageId != page.id) {
          stop(branch);
          onStatus?.call(branch, MessengerWatchStatus.disconnected);
          return;
        }
        inbox = await session.api.inbox(page.id);
      }
      if (!current()) return;
      if (inbox == null || session.page == null) {
        stop(branch);
        onStatus?.call(branch, MessengerWatchStatus.disconnected);
        return;
      }
      if (!watch.ready || watch.failures != 0)
        onStatus?.call(branch, MessengerWatchStatus.active);
      watch.ready = true;
      watch.failures = 0;
      for (final alert in watch.update(inbox, now)) {
        if (!current()) return;
        _onAlert(alert);
      }
    } catch (error) {
      if (!current()) return;
      // Never surface native errors, URLs or tokens. The interactive inbox
      // provides the relink flow when the operator needs to take action.
      final code = error is MessengerException ? error.code : null;
      if (error is MessengerVaultException ||
          const {
            'auth',
            'wrongPage',
            'permission',
            'otherBranch',
            'changed',
          }.contains(code)) {
        stop(branch);
        onStatus?.call(branch, MessengerWatchStatus.reconnect);
        return;
      }
      if (watch.failures == 0)
        onStatus?.call(branch, MessengerWatchStatus.retrying);
      if (watch.failures < 4) watch.failures++;
      final seconds = (20 << watch.failures).clamp(
        code == 'rate' ? 120 : 40,
        300,
      );
      delay = Duration(seconds: seconds);
    }
    // Schedule only after completion. Never overlap two polls on one Page.
    if (current()) watch.timer = Timer(delay, () => _poll(watch));
  }
}

class _PageWatch {
  _PageWatch(this.session);
  final MessengerSession session;
  Timer? timer;
  int failures = 0;
  bool ready = false;
  DateTime? _lastPoll;
  final _latest = <(String, String), DateTime>{};
  final _seen = <String>{};

  bool remember(String id) {
    final known = _seen.remove(id);
    _seen.add(id);
    if (_seen.length > 2048) _seen.remove(_seen.first);
    return known;
  }

  /// Snapshot the first successful response without announcing old chats.
  /// IDs distinguish messages sent in the same second. For a thread entering
  /// the first page later, ignore its history from before the previous poll.
  List<MessengerAlert> update(MessengerInbox inbox, DateTime now) {
    final alerts = <MessengerAlert>[];
    final previous = _lastPoll;
    _lastPoll = DateTime.fromMillisecondsSinceEpoch(
      now.millisecondsSinceEpoch ~/ 1000 * 1000,
      isUtc: true,
    );
    for (final thread in inbox.threads) {
      final key = (thread.id, thread.customerId);
      final cutoff = _latest.remove(key) ?? previous;
      DateTime? newest;
      // The Graph response is newest first. Deliver bursts oldest first so
      // a UI grouping notifications by branch can keep the latest target.
      for (final message in thread.incoming.reversed) {
        if (newest == null || message.created.isAfter(newest)) {
          newest = message.created;
        }
        final known = remember(message.id);
        if (known ||
            previous == null ||
            (cutoff != null && message.created.isBefore(cutoff))) {
          continue;
        }
        alerts.add(
          MessengerAlert(
            branch: session.branch,
            pageId: session.page!.id,
            threadId: thread.id,
            customerId: thread.customerId,
            messageId: message.id,
          ),
        );
      }
      final latest = newest ?? thread.updated;
      _latest[key] = cutoff != null && cutoff.isAfter(latest) ? cutoff : latest;
    }
    // Bound in-memory identifiers even during long cashier shifts.
    while (_latest.length > 256) {
      _latest.remove(_latest.keys.first);
    }
    return alerts;
  }

  void close() {
    timer?.cancel();
    session.close();
    _latest.clear();
    _seen.clear();
  }
}
