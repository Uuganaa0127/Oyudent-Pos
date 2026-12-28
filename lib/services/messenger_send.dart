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
    MessengerMessage? lastCustomer,
  ) {
    final inbound = lastCustomer ?? latest;
    if (pageId.isEmpty ||
        thread.id.isEmpty ||
        latest.id.isEmpty ||
        thread.customerId.isEmpty ||
        thread.customerId == pageId ||
        inbound.id.isEmpty ||
        inbound.senderId != thread.customerId ||
        inbound.recipientId != pageId ||
        (lastCustomer != null &&
            (latest.senderId != pageId ||
                latest.recipientId != thread.customerId ||
                latest.id == inbound.id ||
                latest.created.isBefore(inbound.created)))) {
      return 'invalid';
    }
    if (_attempted.contains((pageId, latest.id))) return 'duplicate';
    final age = _clock().difference(inbound.created);
    if (age.isNegative || age >= const Duration(hours: 24)) return 'expired';
    return null;
  }

  bool eligible({
    required String pageId,
    required MessengerThread thread,
    required MessengerMessage latest,
    MessengerMessage? lastCustomer,
  }) => _block(pageId, thread, latest, lastCustomer) == null;

  bool _same(MessengerMessage? current, MessengerMessage viewed) =>
      current != null &&
      current.id == viewed.id &&
      current.senderId == viewed.senderId &&
      current.recipientId == viewed.recipientId &&
      current.created.isAtSameMomentAs(viewed.created) &&
      current.text == viewed.text;

  /// [approve] must show the exact trimmed reply, Page and recipient.
  /// [stillCurrent] checks the active screen and draft after each await.
  Future<String?> reviewAndSend({
    required MessengerApi api,
    required String pageId,
    required MessengerThread thread,
    required MessengerMessage latest,
    MessengerMessage? lastCustomer,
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
      final reason = _block(pageId, thread, latest, lastCustomer);
      if (reason != null) throw MessengerException(reason);
    }

    _reviewing = true;
    try {
      check();
      if (!await approve()) return null;
      check();
      final recent = await api.messages(thread.id);
      if (!_same(recent.firstOrNull, latest)) {
        throw MessengerException('changed');
      }
      // A Page greeting does not restart the customer's 24-hour window.
      // For manual follow-ups, recheck both ends of the reviewed exchange.
      if (lastCustomer != null) {
        final index = recent.indexWhere((m) => m.senderId != pageId);
        if (index < 1 ||
            !_same(recent[index], lastCustomer) ||
            recent.take(index).any((m) => m.recipientId != thread.customerId)) {
          throw MessengerException('changed');
        }
        if (recent.take(index).any((m) => m.text.trim() == reply)) {
          throw MessengerException('duplicate');
        }
      }
      check();
      // Record the attempt before the POST. A timeout can conceal a successful
      // delivery. Never retry automatically or reuse the same reviewed conversation state.
      _attempted.add((pageId, latest.id));
      try {
        final sent = await api.sendText(
          pageId: pageId,
          recipientId: thread.customerId,
          text: reply,
        );
        if (sent.trim().isEmpty) throw MessengerException('uncertain');
        return sent;
      } on MessengerException catch (error) {
        // Meta explicitly declined this message. A corrected authorization
        // may be reviewed again. Never retry a POST with an unknown outcome.
        if (const {
          'auth',
          'permission',
          'rate',
          'rejected',
        }.contains(error.code)) {
          _attempted.remove((pageId, latest.id));
        }
        rethrow;
      } catch (_) {
        throw MessengerException('uncertain');
      }
    } finally {
      _reviewing = false;
    }
  }
}
