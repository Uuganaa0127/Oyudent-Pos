import 'dart:convert';

import 'messenger_api.dart';

/// A confirmation is valid only for the displayed draft and inbound message.
/// Keep this guard in the signed-in session, not in the confirmation dialog.
class MessengerSendGuard {
  MessengerSendGuard({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final _attempted = <(String, String)>{};
  bool _reviewing = false;

  String? _block(
    String pageId,
    MessengerThread thread,
    MessengerMessage latest,
  ) {
    if (pageId.isEmpty ||
        thread.id.isEmpty ||
        latest.id.isEmpty ||
        thread.customerId.isEmpty ||
        thread.customerId == pageId ||
        latest.senderId != thread.customerId ||
        latest.recipientId != pageId) {
      return 'invalid';
    }
    if (_attempted.contains((pageId, latest.id))) return 'duplicate';
    final age = _clock().difference(latest.created);
    if (age.isNegative || age >= const Duration(hours: 24)) return 'expired';
    return null;
  }

  bool eligible({
    required String pageId,
    required MessengerThread thread,
    required MessengerMessage latest,
  }) => _block(pageId, thread, latest) == null;

  /// [approve] must show the exact trimmed reply, Page and recipient.
  /// [stillCurrent] checks the active screen and draft after each await.
  Future<String?> reviewAndSend({
    required MessengerApi api,
    required String pageId,
    required MessengerThread thread,
    required MessengerMessage latest,
    required String text,
    required Future<bool> Function() approve,
    required bool Function() stillCurrent,
  }) async {
    final reply = text.trim();
    if (reply.isEmpty ||
        reply.runes.length > 2000 ||
        utf8.decode(utf8.encode(reply)) != reply) {
      throw MessengerException('invalid');
    }
    if (_reviewing) throw MessengerException('duplicate');

    void check() {
      if (!stillCurrent()) throw MessengerException('changed');
      final reason = _block(pageId, thread, latest);
      if (reason != null) throw MessengerException(reason);
    }

    _reviewing = true;
    try {
      check();
      if (!await approve()) return null;
      check();
      final newest = (await api.messages(thread.id)).firstOrNull;
      if (newest == null ||
          newest.id != latest.id ||
          newest.senderId != latest.senderId ||
          newest.recipientId != latest.recipientId ||
          !newest.created.isAtSameMomentAs(latest.created) ||
          newest.text != latest.text) {
        throw MessengerException('changed');
      }
      check();
      // Record the attempt before the POST. A timeout can conceal a successful
      // delivery. Never retry automatically or reuse the same inbound message.
      _attempted.add((pageId, latest.id));
      try {
        final sent = await api.sendText(
          pageId: pageId,
          recipientId: thread.customerId,
          text: reply,
        );
        if (sent.trim().isEmpty) throw MessengerException('uncertain');
        return sent;
      } on MessengerException {
        rethrow;
      } catch (_) {
        throw MessengerException('uncertain');
      }
    } finally {
      _reviewing = false;
    }
  }
}
