import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

import 'loan_import.dart';
import 'loans.dart';

String _digest(Object key) =>
    sha256.convert(utf8.encode(jsonEncode(key))).toString();

// Only a full numbered title plus the entire original schedule can identify
// a server-only loan. Receipts are intentionally absent as they change over time.
String? _trackerKey(Loan loan) {
  final source = (loan.serverSource ?? loan.source)
      .toLowerCase()
      .replaceFirst(RegExp(r'\.docx\s*$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final parts = source.split('№');
  final number = (loan.serverNumber ?? loan.agreement?.contractNumber ?? '')
      .toLowerCase()
      .replaceFirst(RegExp(r'^\s*№'), '')
      .trim();
  if (parts.length > 2 || parts.first.trim().isEmpty) return null;
  final embedded = parts.length == 2 ? parts.last.trim() : '';
  if (number.isEmpty && embedded.isEmpty ||
      number.isNotEmpty && embedded.isNotEmpty && number != embedded)
    return null;
  return 'tracker-' +
      _digest([
        parts.first.trim(),
        number.isEmpty ? embedded : number,
        for (final row in loan.rows) [loanDate(row.due), row.amount],
      ]);
}

String? _heldKey(LoanBook book, Object? name) {
  final rows = book.excluded
      .where((r) => r.isNotEmpty && r.first == name)
      .toList();
  if (rows.isEmpty) return null;
  return 'held-' +
      _digest([
        for (final r in book.review.where(
          (r) => r.isNotEmpty && r.first == name,
        ))
          r,
        ...rows,
      ]);
}

extension LoanWordLookup on LoanBook {
  LoanWordRef? originalFor(Loan loan) {
    if (loan.agreement case final draft?) return originals[draft.id];
    if (loan.serverId == null || originals.isEmpty) return null;
    final key = _trackerKey(loan);
    if (key == null || !originals.containsKey(key)) return null;
    // Never show a legal document on two ambiguous server records.
    if (loans.any((l) => l != loan && _trackerKey(l) == key)) return null;
    return originals[key];
  }

  LoanWordRef? originalForHeld(Object? name) => originals[_heldKey(this, name)];
}

/// Keep bytes separate from the frequently rewritten payment journal. Only
/// SHA-256 hex is used in paths. Account IDs, filenames and ledger fields
/// cannot redirect reads or writes. A crash can at most leave an unused blob.
class LoanOriginalStore {
  LoanOriginalStore(File settings)
    : directory = Directory(
        '${settings.parent.parent.path}/loan-originals/${_digest(settings.uri.pathSegments.last)}',
      );

  final Directory directory;

  static const _missing = FormatException(
    'Эх Word файл олдсонгүй эсвэл өөрчлөгдсөн байна. “Гэрээ шалгах” хэсэгт эх файлаа дахин сонгоно уу.',
  );
  static const _writeError = FormatException(
    'Эх Word файлыг энэ компьютерт хадгалж чадсангүй. Хадгалах зай болон хавтасны эрхийг шалгана уу.',
  );

  File _file(String digest) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) throw _missing;
    return File('${directory.path}/$digest.bin');
  }

  static String filename(String source) {
    final name = source
        .split(RegExp(r'[/\\]'))
        .last
        .trim()
        .replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_');
    return name.toLowerCase().endsWith('.docx') &&
            name.length > 5 &&
            name.length <= 160 &&
            !RegExp(
              r'^(con|prn|aux|nul|com\d|lpt\d)\.',
              caseSensitive: false,
            ).hasMatch(name)
        ? name
        : 'Agreement.docx';
  }

  Uint8List read(LoanWordRef ref) {
    try {
      final file = _file(ref.digest);
      if (file.lengthSync() > loanFileLimit) throw _missing;
      final bytes = file.readAsBytesSync();
      if (bytes.isEmpty || sha256.convert(bytes).toString() != ref.digest)
        throw _missing;
      return bytes;
    } on FileSystemException {
      throw _missing;
    }
  }

  /// [book] already includes the accepted draft, loan or held rows. A duplicate
  /// can repair a missing local file, but must never replace a different one.
  LoanBook attach(
    LoanBook book,
    LoanImportItem item, {
    LoanBook? held,
    bool forTracker = false,
  }) {
    final bytes = item.wordBytes;
    final record = item.review;
    if (bytes == null || record == null) return book;
    String? key;
    if (held != null) {
      final name = held.excluded.first.first;
      key = _heldKey(held, name);
      if (key != _heldKey(book, name)) return book;
    } else if (record.alreadyImported(book)) {
      key = record.id;
    } else if (item.loan case final loan?) {
      key = _trackerKey(loan);
      if (key == null) return book;
      final matches = book.loans.where((l) => _trackerKey(l) == key);
      if (forTracker
          ? matches.isNotEmpty
          : matches.length != 1 ||
                matches.single.serverId == null ||
                matches.single.agreement != null)
        return book;
    }
    if (key == null) return book;
    final digest = sha256.convert(bytes).toString();
    if (bytes.isEmpty ||
        bytes.length > loanFileLimit ||
        record.id != 'docx-$digest')
      throw _writeError;
    final previous = book.originals[key];
    if (previous != null && previous.digest != digest) {
      throw const FormatException(
        'Өөр эх Word файл хадгалагдсан байна. Хуучин файлыг солиогүй.',
      );
    }
    final ref = previous ?? (digest: digest, filename: filename(item.label));
    try {
      read(ref);
    } on FormatException {
      try {
        directory.createSync(recursive: true);
        final destination = _file(digest);
        final staged = File('${destination.path}.$pid.tmp');
        staged.writeAsBytesSync(bytes, flush: true);
        staged.renameSync(destination.path);
        read(ref);
      } on FileSystemException {
        throw _writeError;
      }
    }
    if (previous != null) return book;
    return book.copyWith(originals: {...book.originals, key: ref});
  }

  /// Never hand the saved original to a third-party editor. The private
  /// preview copy is disposable, even if Word modifies document properties.
  File printCopy(LoanWordRef ref) {
    final bytes = read(ref);
    final file = File('${directory.path}/print-${ref.digest}.docx');
    file.writeAsBytesSync(bytes, flush: true);
    return file;
  }

  Future<WordPrintStatus> showPrintDialog(LoanWordRef ref) async {
    final copy = printCopy(ref);
    if (Platform.isWindows) {
      // Launch a new Word instance only after a print click. The path is
      // passed as data, never interpolated into a shell or command string.
      final root = Platform.environment['SystemRoot'];
      if (root != null) {
        try {
          final result = await Process.run(
            '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
            const [
              '-NoProfile',
              '-NonInteractive',
              '-WindowStyle',
              'Hidden',
              '-STA',
              '-Command',
              _wordPrint,
            ],
            environment: {'OYUDENT_WORD_COPY': copy.absolute.path},
            stdoutEncoding: null,
            stderrEncoding: null,
          );
          if (result.exitCode == 0 || result.exitCode == 2) {
            try {
              await copy.delete();
            } on FileSystemException {
              // Word can hold the preview during background spooling.
            }
            return result.exitCode == 0
                ? WordPrintStatus.sent
                : WordPrintStatus.cancelled;
          }
        } on ProcessException {
          // Windows can disallow script execution. Use the registered editor.
        }
      }
      final opened = using(
        (arena) =>
            win.ShellExecute(
              0,
              'open'.toNativeUtf16(allocator: arena),
              copy.absolute.path.toNativeUtf16(allocator: arena),
              nullptr,
              nullptr,
              win.SW_SHOWNORMAL,
            ) >
            32,
      );
      if (opened) return WordPrintStatus.opened;
    } else {
      final result = await Process.run(
        Platform.isMacOS ? '/usr/bin/open' : 'xdg-open',
        [copy.absolute.path],
      );
      if (result.exitCode == 0) return WordPrintStatus.opened;
    }
    throw const FormatException(
      'Word нээгдсэнгүй. Эх файлыг хадгалаад Word дээр нээнэ үү.',
    );
  }
}

enum WordPrintStatus { sent, cancelled, opened }

// wdDialogFilePrint.Show waits for the user to choose a printer and accept
// or cancel. Never invoke PrintOut or the shell's silent "print" verb.
const _wordPrint = r'''
$ErrorActionPreference = 'Stop'
$code = 1
try {
  $word = New-Object -ComObject Word.Application
  $word.AutomationSecurity = 3
  $word.Visible = $true
  $doc = $word.Documents.Open($env:OYUDENT_WORD_COPY, $false, $true, $false)
  $doc.Activate()
  $choice = $word.Dialogs.Item(88).Show()
  if ($choice -eq -1) { $code = 0 } else { $code = 2 }
} catch {
  $code = 1
} finally {
  try { if ($doc) { $doc.Close(0) } } catch {}
  try { if ($word -and $word.Documents.Count -eq 0) { $word.Quit(0) } } catch {}
}
exit $code
''';
