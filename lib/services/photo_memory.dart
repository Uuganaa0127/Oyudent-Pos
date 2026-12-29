import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'product_image.dart';

String photoDigest(String value) =>
    sha256.convert(utf8.encode(value)).toString();
final _digest = RegExp(r'^[a-f0-9]{64}$');

/// An example represents one reviewed photo. Neither the image nor model
/// output, sender, caption, prices or stock are part of the portable format.
class PhotoExample {
  PhotoExample({
    required this.photo,
    required this.product,
    required this.fingerprint,
    required this.tokens,
  });

  final String photo, product, fingerprint;
  final Set<String> tokens;

  Map<String, dynamic> toJson() => {
    'photo': photo,
    'product': product,
    'fingerprint': fingerprint,
    'tokens': tokens.toList()..sort(),
  };

  factory PhotoExample.parse(Object? row) {
    if (row is! Map ||
        row.length != 4 ||
        row['photo'] is! String ||
        !_digest.hasMatch(row['photo']) ||
        row['product'] is! String ||
        !_digest.hasMatch(row['product']) ||
        row['fingerprint'] is! String ||
        !ProductImage.validFingerprint(row['fingerprint'])) {
      throw const FormatException();
    }
    final words = row['tokens'];
    if (words is! List ||
        words.length > 24 ||
        words.any((s) => s is! String || !_digest.hasMatch(s)) ||
        words.toSet().length != words.length) {
      throw const FormatException();
    }
    return PhotoExample(
      photo: row['photo'],
      product: row['product'],
      fingerprint: row['fingerprint'],
      tokens: words.cast<String>().toSet(),
    );
  }
}

class PhotoTransfer {
  const PhotoTransfer(this.added, this.duplicates, this.conflicts);
  final int added, duplicates, conflicts;
}

class PhotoMemory {
  PhotoMemory(this.branch);
  final String branch;
  final _byPhoto = <String, PhotoExample>{};
  Iterable<PhotoExample> get examples => _byPhoto.values;
  int get count => _byPhoto.length;
  int get products => examples.map((e) => e.product).toSet().length;
  static const _version = 1;
  static const _format = 'oyudent.pos.photo-learning';
  static const _maxBytes = 24 * 1024 * 1024;
  static const _maxCount = 10000;

  /// A deliberate correction on this PC supersedes its previous label.
  void confirm(PhotoExample example) {
    if (count >= _maxCount && !_byPhoto.containsKey(example.photo)) {
      throw const FormatException('full');
    }
    _byPhoto[example.photo] = example;
  }

  void forget(String photo) => _byPhoto.remove(photo);

  PhotoTransfer merge(PhotoMemory incoming) {
    if (branch != incoming.branch) throw const FormatException('branch');
    final add = <PhotoExample>[];
    int same = 0, conflict = 0;
    for (final entry in incoming.examples) {
      final old = _byPhoto[entry.photo];
      if (old == null) {
        add.add(entry);
      } else if (old.product == entry.product) {
        same++;
      } else {
        conflict++;
      }
    }
    if (count + add.length > _maxCount) throw const FormatException('full');
    for (final entry in add) {
      confirm(entry);
    }
    return PhotoTransfer(add.length, same, conflict);
  }

  String encode() {
    final data = {
      'format': _format,
      'version': _version,
      'branch': photoDigest(branch),
      'examples': examples.map((e) => e.toJson()).toList(),
    };
    return jsonEncode({...data, 'checksum': photoDigest(jsonEncode(data))});
  }

  static PhotoMemory read(File file, String branch) {
    if (file.lengthSync() > _maxBytes) throw const FormatException();
    final map = jsonDecode(file.readAsStringSync());
    if (map is! Map ||
        map.length != 5 ||
        map['format'] != _format ||
        map['version'] is! int ||
        map['version'] != _version ||
        map['examples'] is! List ||
        map['examples'].length > _maxCount ||
        map.remove('checksum') != photoDigest(jsonEncode(map))) {
      throw const FormatException();
    }
    if (map['branch'] != photoDigest(branch))
      throw const FormatException('branch');
    final memory = PhotoMemory(branch);
    for (final row in map['examples']) {
      final entry = PhotoExample.parse(row);
      if (memory._byPhoto.containsKey(entry.photo))
        throw const FormatException();
      memory.confirm(entry);
    }
    return memory;
  }
}

/// Per-branch memory shared by staff in the same OS account. Hold the lock
/// across read/modify/rename so simultaneous POS processes keep both updates.
class PhotoStore {
  const PhotoStore(this.file, this.branch);
  final File file;
  final String branch;

  PhotoMemory _read() =>
      file.existsSync() ? PhotoMemory.read(file, branch) : PhotoMemory(branch);
  Future<PhotoMemory> load() => Isolate.run(_read);

  T _update<T>(T Function(PhotoMemory) edit) {
    file.parent.createSync(recursive: true);
    final lock = File('${file.path}.lock').openSync(mode: FileMode.append);
    final temp = File('${file.path}.$pid.tmp');
    try {
      lock.lockSync(FileLock.blockingExclusive);
      final memory = _read();
      final result = edit(memory);
      temp.writeAsStringSync(memory.encode(), flush: true);
      temp.renameSync(file.path);
      return result;
    } finally {
      lock.closeSync();
    }
  }

  // File locks on macOS are per process. Queue writes in the UI isolate too.
  static Future<void>? _tail;
  Future<T> _write<T>(FutureOr<T> Function() operation) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      return await Isolate.run(operation);
    } finally {
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }

  Future<void> confirm(PhotoExample entry) =>
      _write(() => _update((m) => m.confirm(entry)));
  Future<void> forget(String id) => _write(() => _update((m) => m.forget(id)));
  Future<PhotoTransfer> importFile(File source) => _write(() {
    final other = PhotoMemory.read(source, branch);
    return _update((m) => m.merge(other));
  });

  Future<void> exportFile(File target) => Isolate.run(() {
    if (target.absolute.path == file.absolute.path ||
        (target.existsSync() &&
            file.existsSync() &&
            FileSystemEntity.identicalSync(file.path, target.path))) {
      throw const FormatException();
    }
    final data = _read().encode();
    target.writeAsStringSync(data, flush: true);
  });
}
