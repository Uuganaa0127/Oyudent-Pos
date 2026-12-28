import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:win32/win32.dart' as win;

class MessengerLink {
  const MessengerLink({
    required this.pageId,
    required this.pageName,
    required this.token,
  });

  final String pageId, pageName, token;

  @override
  String toString() => 'MessengerLink(redacted)';
}

/// Never surface native exceptions or JSON parser messages containing secrets.
class MessengerVaultException implements Exception {
  const MessengerVaultException({this.operation, this.status});
  final String? operation;
  final int? status;

  @override
  String toString() => 'Messenger credential unavailable.';
}

// CRED_MAX_CREDENTIAL_BLOB_SIZE in WinCred.h.
const _limit = 5 * 512;

/// The vault clears the supplied buffers after each operation. Implementations
/// return an owned read buffer and copy bytes before write() completes.
abstract interface class MessengerCredentialStore {
  FutureOr<Uint8List?> read(String target);
  FutureOr<void> write(String target, Uint8List bytes);
  FutureOr<void> remove(String target);
}

class MessengerVault {
  const MessengerVault({MessengerCredentialStore? store}) : _override = store;

  final MessengerCredentialStore? _override;
  MessengerCredentialStore get _store =>
      _override ??
      (Platform.isMacOS
          ? const MessengerKeychainCredentials()
          : const _WindowsCredentials());

  String _target(String account, String branch) {
    if (account.trim().isEmpty || branch.trim().isEmpty) {
      throw const MessengerVaultException();
    }
    final scope = sha256.convert(utf8.encode(jsonEncode([account, branch])));
    return 'OyudentPOS:Messenger:v1:$scope';
  }

  void _validate(MessengerLink link) {
    if (!RegExp(r'^[0-9]+$').hasMatch(link.pageId) ||
        link.pageName.trim().isEmpty ||
        link.token.isEmpty ||
        RegExp(r'[^\x21-\x7e]').hasMatch(link.token)) {
      throw const MessengerVaultException();
    }
  }

  Future<T> _guard<T>(String stage, FutureOr<T> Function() operation) async {
    try {
      return await operation();
    } on PlatformException catch (e) {
      final value = e.details;
      throw MessengerVaultException(
        operation: stage,
        status:
            e.code == 'vault' && value is int && value < 0 && value >= -99999
            ? value
            : null,
      );
    } catch (_) {
      throw MessengerVaultException(operation: stage);
    }
  }

  Future<MessengerLink?> read(String account, String branch) =>
      _guard('read', () async {
        final target = _target(account, branch);
        final bytes = await _store.read(target);
        if (bytes == null) return null;
        try {
          if (bytes.isEmpty || bytes.length > _limit) {
            throw const MessengerVaultException();
          }
          final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
          if (data['target'] != target) throw const MessengerVaultException();
          final link = MessengerLink(
            pageId: data['pageId'] as String,
            pageName: data['pageName'] as String,
            token: data['token'] as String,
          );
          _validate(link);
          return link;
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
      });

  Future<void> save(String account, String branch, MessengerLink link) =>
      _guard('save', () async {
        final target = _target(account, branch);
        _validate(link);
        final bytes = utf8.encode(
          jsonEncode({
            'target': target,
            'pageId': link.pageId,
            'pageName': link.pageName,
            'token': link.token,
          }),
        );
        try {
          if (bytes.length > _limit) throw const MessengerVaultException();
          await _store.write(target, bytes);
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
      });

  Future<void> remove(String account, String branch) =>
      _guard('remove', () => _store.remove(_target(account, branch)));
}

/// One sign-in only. No temporary credential is written outside memory.
/// Both the alert monitor and the inbox use this same instance.
class MessengerLoginVault extends MessengerVault {
  MessengerLoginVault(this._persistent, this._account);
  final MessengerVault _persistent;
  final String _account;
  final _session = <String, MessengerLink>{};
  bool _closed = false;

  void _check(String account, String branch) {
    if (_closed || account != _account || account.isEmpty || branch.isEmpty) {
      throw const MessengerVaultException();
    }
  }

  bool temporary(String branch) => _session.containsKey(branch);

  @override
  Future<MessengerLink?> read(String account, String branch) async {
    _check(account, branch);
    final link = _session[branch] ?? await _persistent.read(account, branch);
    _check(account, branch);
    return link;
  }

  // This requires an explicit choice on the link dialog. A normal read still
  // reports a storage failure, never an apparently empty or successful vault.
  Future<MessengerLink?> forTemporaryLink(String account, String branch) async {
    try {
      return await read(account, branch);
    } on MessengerVaultException {
      _check(account, branch);
      return _session[branch];
    }
  }

  void saveTemporarily(String account, String branch, MessengerLink link) {
    _check(account, branch);
    _validate(link);
    _session[branch] = link;
  }

  @override
  Future<void> save(String account, String branch, MessengerLink link) async {
    _check(account, branch);
    await _persistent.save(account, branch, link);
    _check(account, branch);
    _session.remove(branch);
  }

  @override
  Future<void> remove(String account, String branch) async {
    _check(account, branch);
    if (_session.remove(branch) == null)
      await _persistent.remove(account, branch);
  }

  void close() {
    _closed = true;
    _session.clear();
  }
}

/// This channel is registered by the macOS runner. A missing bridge or denied
/// Keychain request must fail closed, never fall back to plaintext storage.
class MessengerKeychainCredentials implements MessengerCredentialStore {
  const MessengerKeychainCredentials();
  static const _channel = MethodChannel('oyudent/messenger-keychain');

  @override
  Future<Uint8List?> read(String target) async {
    final value = await _channel.invokeMethod<Uint8List>('read', {
      'target': target,
    });
    // Engine response buffers can be read-only. Clear only our owned copy.
    return value == null ? null : Uint8List.fromList(value);
  }

  @override
  Future<void> write(String target, Uint8List bytes) async {
    final saved = await _channel.invokeMethod<bool>('write', {
      'target': target,
      'bytes': bytes,
    });
    if (saved != true) throw const MessengerVaultException();
  }

  @override
  Future<void> remove(String target) async {
    final removed = await _channel.invokeMethod<bool>('remove', {
      'target': target,
    });
    if (removed != true) throw const MessengerVaultException();
  }
}

class _WindowsCredentials implements MessengerCredentialStore {
  const _WindowsCredentials();

  void _requireWindows() {
    if (!Platform.isWindows) throw const MessengerVaultException();
    // Resolve the lazy FFI binding before calling a Win32 operation whose
    // failure needs to be distinguished from an absent credential.
    win.GetLastError();
  }

  @override
  Uint8List? read(String target) {
    _requireWindows();
    return using<Uint8List?>((arena) {
      final result = arena<Pointer<win.CREDENTIAL>>();
      if (win.CredRead(
            target.toNativeUtf16(allocator: arena),
            win.CRED_TYPE_GENERIC,
            0,
            result,
          ) ==
          0) {
        if (win.GetLastError() == win.ERROR_NOT_FOUND) return null;
        throw const MessengerVaultException();
      }
      final entry = result.value;
      if (entry == nullptr) throw const MessengerVaultException();
      try {
        final size = entry.ref.CredentialBlobSize;
        final blob = entry.ref.CredentialBlob;
        if (size < 1 || size > _limit || blob == nullptr) {
          throw const MessengerVaultException();
        }
        final native = blob.asTypedList(size);
        try {
          return Uint8List.fromList(native);
        } finally {
          native.fillRange(0, size, 0);
        }
      } finally {
        // CredRead allocates the entire record as a single OS-owned block.
        win.CredFree(entry);
      }
    });
  }

  @override
  void write(String target, Uint8List bytes) {
    _requireWindows();
    using((arena) {
      final entry = arena<win.CREDENTIAL>();
      final blob = arena<Uint8>(bytes.length);
      entry.ref
        ..Type = win.CRED_TYPE_GENERIC
        ..TargetName = target.toNativeUtf16(allocator: arena)
        ..UserName = 'Oyudent POS'.toNativeUtf16(allocator: arena)
        // Current Windows user on this machine only. No roaming.
        ..Persist = win.CRED_PERSIST_LOCAL_MACHINE
        ..CredentialBlob = blob
        ..CredentialBlobSize = bytes.length;
      final native = blob.asTypedList(bytes.length);
      try {
        native.setAll(0, bytes);
        if (win.CredWrite(entry, 0) == 0) {
          throw const MessengerVaultException();
        }
      } finally {
        native.fillRange(0, native.length, 0);
      }
    });
  }

  @override
  void remove(String target) {
    _requireWindows();
    using((arena) {
      if (win.CredDelete(
                target.toNativeUtf16(allocator: arena),
                win.CRED_TYPE_GENERIC,
                0,
              ) ==
              0 &&
          win.GetLastError() != win.ERROR_NOT_FOUND) {
        throw const MessengerVaultException();
      }
    });
  }
}
