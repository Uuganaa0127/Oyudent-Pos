import 'messenger_api.dart';
import 'messenger_vault.dart';

/// One signed-in cashier and one branch. Only verified Page credentials can
/// reach the inbox. A different Page must be explicitly disconnected first.
class MessengerSession {
  MessengerSession({
    required this.account,
    required this.branch,
    required this.branchIds,
    required this.vault,
    MessengerApi Function(String)? create,
  }) : _create = create ?? MessengerApi.new;
  final String account, branch;
  final List<String> branchIds;
  final MessengerVault vault;
  final MessengerApi Function(String) _create;
  MessengerApi? _active, _checking;
  MessengerPage? _page;
  bool _closed = false;
  bool hasSavedLink = false;
  MessengerLoginVault? get _login =>
      vault is MessengerLoginVault ? vault as MessengerLoginVault : null;
  bool get temporary => _login?.temporary(branch) == true;

  MessengerPage? get page => _page;
  MessengerApi get api => _active ?? (throw MessengerException('auth'));

  void _check() {
    if (_closed ||
        account.trim().isEmpty ||
        branch.trim().isEmpty ||
        !branchIds.contains(branch))
      throw MessengerException('changed');
  }

  Future<MessengerInbox?> restore() async {
    _check();
    final saved = await vault.read(account, branch);
    _check();
    hasSavedLink = saved != null;
    if (saved == null) return null;
    return _verify(saved.token, expected: saved.pageId, sessionOnly: temporary);
  }

  Future<MessengerInbox?> connect(
    String token,
    Future<bool> Function(MessengerPage) confirm, {
    bool sessionOnly = false,
  }) async {
    _check();
    final clean = token.trim();
    if (clean.isEmpty ||
        clean.length > 2400 ||
        RegExp(r'[^\x21-\x7e]').hasMatch(clean))
      throw MessengerException('auth');
    if (sessionOnly && _login == null) throw const MessengerVaultException();
    final saved = sessionOnly
        ? await _login!.forTemporaryLink(account, branch)
        : await vault.read(account, branch);
    _check();
    return _verify(
      clean,
      expected: saved?.pageId ?? _page?.id,
      confirm: confirm,
      sessionOnly: sessionOnly,
    );
  }

  Future<void> _checkOtherBranches(String id, bool sessionOnly) async {
    for (final other in branchIds.toSet()..remove(branch)) {
      if (other.isEmpty) continue;
      final link = sessionOnly
          ? await _login!.forTemporaryLink(account, other)
          : await vault.read(account, other);
      if (link?.pageId == id) {
        throw MessengerException('otherBranch');
      }
      _check();
    }
  }

  Future<MessengerInbox?> _verify(
    String token, {
    String? expected,
    bool sessionOnly = false,
    Future<bool> Function(MessengerPage)? confirm,
  }) async {
    _check();
    if (_checking != null) throw MessengerException('changed');
    final candidate = _checking = _create(token);
    try {
      final verified = await candidate.identify();
      _check();
      if (expected != null && expected != verified.id)
        throw MessengerException('wrongPage');
      // Do not load the wrong Page's conversations, even for a preview.
      await _checkOtherBranches(verified.id, sessionOnly);
      _check();
      if (confirm != null && !await confirm(verified)) return null;
      _check();
      final inbox = await candidate.inbox(verified.id);
      _check();
      if (confirm != null) {
        await _checkOtherBranches(verified.id, sessionOnly);
        _check();
        final link = MessengerLink(
          pageId: verified.id,
          pageName: verified.name,
          token: token,
        );
        if (sessionOnly) {
          _login!.saveTemporarily(account, branch, link);
        } else {
          await vault.save(account, branch, link);
        }
        _check();
      }
      hasSavedLink = true;
      _active?.close();
      _active = candidate;
      _page = verified;
      return inbox;
    } finally {
      if (!identical(_active, candidate)) candidate.close();
      _checking = null;
    }
  }

  Future<void> disconnect() async {
    _check();
    if (_checking != null) throw MessengerException('changed');
    await vault.remove(account, branch);
    _active?.close();
    _active = null;
    _page = null;
    hasSavedLink = false;
  }

  void close() {
    _closed = true;
    _active?.close();
    _checking?.close();
    _active = null;
    _page = null;
  }
}
