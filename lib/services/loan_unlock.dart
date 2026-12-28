import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/services.dart';

import 'loan_api.dart';

/// Legacy grants only open the loan ledger. A separately approved register
/// grant includes the branch IDs, never an API token or an online role.
class OfflineLoanGrant {
  OfflineLoanGrant._(
    this.accountId,
    this.issued,
    bool mark,
    this._current, {
    this.branches = const [],
    this.includeIncoming = false,
    this.includeLoans = true,
  }) : access = LoanAccess({
         'perms': [if (mark) 'POST_API_V1_LOAN_TRACKER_PAYMENTS_MARK'],
       });

  final String accountId;
  final List<String> branches;
  final bool includeLoans;
  final bool includeIncoming;
  final DateTime issued;
  final LoanAccess access;
  final bool Function() _current;
  DateTime get expires => issued.add(const Duration(hours: 24));
  bool validAt(DateTime now) =>
      !now.isBefore(issued) && now.isBefore(expires) && _current();
}

class LoanUnlock {
  LoanUnlock()
    : _directory = null,
      _channel = const MethodChannel('oyudent/loan_unlock'),
      _now = DateTime.now,
      supported = Platform.isWindows;

  @visibleForTesting
  LoanUnlock.testing(
    Directory directory,
    MethodChannel channel,
    DateTime Function() now,
  ) : _directory = directory,
      _channel = channel,
      _now = now,
      supported = true;

  final Directory? _directory;
  final MethodChannel _channel;
  final DateTime Function() _now;
  final bool supported;
  // A logout/account switch during a native consent dialog invalidates its result.
  static int _revision = 0;
  static const _version = 'oyudent-offline-loans-v1';
  static const _register = 'oyudent-offline-register-v1';
  static const _withIncoming = 'oyudent-offline-register-with-receipts-v1';

  static bool _validId(String? accountId) =>
      accountId != null &&
      accountId.trim().isNotEmpty &&
      accountId == accountId.trim() &&
      accountId.length <= 128 &&
      !RegExp(r'[\x00-\x1f]').hasMatch(accountId);

  static bool eligible(String? accountId, LoanAccess? access) =>
      _validId(accountId) && access?.loans == true && access?.payments == true;

  static String _scope(String id, bool mark) =>
      jsonEncode([_version, id, mark]);

  File? get _file {
    if (!supported) return null;
    final appData = Platform.environment['LOCALAPPDATA'];
    final dir =
        _directory?.path ??
        (appData == null || appData.isEmpty ? null : '$appData/Oyudent POS');
    return dir == null ? null : File('$dir/offline-loans.bin');
  }

  Uint8List? _read() {
    try {
      final file = _file;
      if (file == null || !file.existsSync() || file.lengthSync() > 8192) {
        return null;
      }
      final data = file.readAsBytesSync();
      return data.isEmpty ? null : data;
    } on FileSystemException {
      return null;
    }
  }

  Future<bool> enrolled() async {
    final data = _read();
    if (data == null) return false;
    try {
      return await _channel.invokeMethod<bool>('enrolled', data) == true;
    } catch (_) {
      return false;
    }
  }

  void clear() {
    ++_revision;
    final file = _file;
    if (file != null && file.existsSync()) file.deleteSync();
  }

  /// Called with the freshly authenticated account and current permissions.
  /// The native comparison never returns the previous user's identity.
  Future<void> clearIfDifferent(
    String id, {
    required LoanAccess? access,
  }) async {
    final revision = ++_revision;
    final data = _read();
    var keep = false;
    if (data != null && eligible(id, access)) {
      try {
        keep =
            await _channel.invokeMethod<bool>('matches', [
              data,
              _scope(id, access!.mark),
            ]) ==
            true;
      } catch (_) {
        keep = false;
      }
    }
    if (!keep && revision == _revision) clear();
  }

  Future<bool> enroll(String id, LoanAccess? access) async {
    if (!eligible(id, access)) return false;
    return _protect(_scope(id, access!.mark));
  }

  Future<bool> enrollRegister(
    String id,
    LoanAccess? access,
    List<String> branches,
  ) async {
    if (!_validId(id) ||
        branches.isEmpty ||
        !branches.every(_validId) ||
        branches.toSet().length != branches.length)
      return false;
    final loans = eligible(id, access);
    final scope = access?.can('GET_API_V1_IN_INVOICE_LIST') == true
        ? _withIncoming
        : _register;
    return _protect(
      jsonEncode([scope, id, loans, loans && access!.mark, branches]),
    );
  }

  Future<bool> _protect(String scope) async {
    final file = _file;
    if (file == null || utf8.encode(scope).length > 1024) return false;
    final revision = ++_revision;
    final pending = File('${file.path}.$pid.$revision.tmp');
    try {
      final blob = await _channel.invokeMethod<Uint8List>('enroll', scope);
      if (revision != _revision ||
          blob == null ||
          blob.isEmpty ||
          blob.length > 8192)
        return false;
      file.parent.createSync(recursive: true);
      pending.writeAsBytesSync(blob, flush: true);
      pending.renameSync(file.path);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (pending.existsSync()) pending.deleteSync();
      } on FileSystemException {
        // A staging file cannot be used to open a grant.
      }
    }
  }

  Future<OfflineLoanGrant?> open() async {
    final revision = _revision;
    final data = _read();
    if (data == null) return null;
    try {
      final result = await _channel.invokeMethod<Object>('open', data);
      if (result case [int issued, String scope]) {
        final fields = jsonDecode(scope);
        if (fields
            case [
              String registerScope,
              String id,
              bool loans,
              bool mark,
              List ids,
            ]
            when registerScope == _register || registerScope == _withIncoming) {
          if (!_validId(id) ||
              ids.isEmpty ||
              (mark && !loans) ||
              !ids.every((id) => id is String && _validId(id)))
            return null;
          final grant = OfflineLoanGrant._(
            id,
            DateTime.fromMillisecondsSinceEpoch(issued, isUtc: true),
            mark,
            () => revision == _revision && listEquals(data, _read()),
            includeLoans: loans,
            includeIncoming: registerScope == _withIncoming,
            branches: List<String>.unmodifiable(ids),
          );
          if (grant.validAt(_now())) return grant;
        }
        if (fields case [_version, String id, bool mark]) {
          if (!_validId(id)) return null;
          final grant = OfflineLoanGrant._(
            id,
            DateTime.fromMillisecondsSinceEpoch(issued, isUtc: true),
            mark,
            () => revision == _revision && listEquals(data, _read()),
          );
          if (grant.validAt(_now())) return grant;
        }
      }
    } catch (_) {
      // No fallback if Hello was canceled, the profile changed, or the
      // grant was modified, expired or unsupported.
    }
    return null;
  }
}
