import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as im;

/// The JPEG is for preview and local inference only. Persist the descriptor
/// after a staff confirmation, never the attachment or its metadata.
class ProductImage {
  const ProductImage({
    required this.jpeg,
    required this.fingerprint,
    this.barcode = '',
  });

  final Uint8List jpeg;
  final String fingerprint;
  final String barcode;

  static const _badPhoto = FormatException('Unsupported or invalid photo.');
  static const _maxPixels = 16000000;

  static Future<ProductImage> prepare(Uint8List bytes) => _process(
    bytes,
    (photo) => ProductImage(
      jpeg: im.encodeJpg(photo, quality: 90),
      fingerprint: _descriptor(photo),
      barcode: _ean13(photo),
    ),
  );

  /// Catalog indexing only needs a visual descriptor.
  static Future<String> reference(Uint8List bytes) =>
      _process(bytes, _descriptor);

  static Future<T> _process<T>(
    Uint8List bytes,
    T Function(im.Image) compute,
  ) async {
    if (bytes.length < 12 || bytes.length > 8 * 1024 * 1024) throw _badPhoto;
    return Isolate.run(() {
      try {
        return compute(_decode(bytes));
      } catch (_) {
        // Never surface decoder diagnostics, metadata or customer content.
        throw _badPhoto;
      }
    });
  }

  static im.Image _decode(Uint8List bytes) {
    final im.Decoder decoder;
    if (bytes[0] == 0xff && bytes[1] == 0xd8) {
      decoder = im.JpegDecoder(maxPixels: _maxPixels);
    } else if (bytes[0] == 0x89 && bytes[1] == 0x50) {
      decoder = im.PngDecoder(maxPixels: _maxPixels);
    } else if (String.fromCharCodes(bytes, 0, 4) == 'RIFF' &&
        String.fromCharCodes(bytes, 8, 12) == 'WEBP') {
      decoder = im.WebPDecoder()..maxPixels = _maxPixels;
    } else {
      throw _badPhoto;
    }
    final info = decoder.startDecode(bytes);
    // Still WebP reports zero animation frames, still PNG and JPEG one.
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        max(info.width, info.height) > 8192 ||
        info.width * info.height > _maxPixels ||
        info.numFrames > 1 ||
        (info is im.WebPInfo && info.hasAnimation) ||
        (info is im.PngInfo && info.isAnimated)) {
      throw _badPhoto;
    }

    var photo = decoder.decodeFrame(0);
    if (photo == null || photo.numFrames != 1) throw _badPhoto;
    if (photo.exif.imageIfd.hasOrientation) photo = im.bakeOrientation(photo);
    photo
      ..exif = im.ExifData()
      ..iccProfile = null
      ..textData = null;
    if (photo.hasAlpha || photo.hasPalette) {
      final white = im.Image(width: photo.width, height: photo.height)
        ..clear(im.ColorRgb8(255, 255, 255));
      photo = im.compositeImage(white, photo);
    }
    final edge = max(photo.width, photo.height);
    if (edge > 1400) {
      photo = im.copyResize(
        photo,
        width: max(1, (photo.width * 1400 / edge).round()),
        height: max(1, (photo.height * 1400 / edge).round()),
        interpolation: im.Interpolation.average,
      );
    }
    if (photo.format != im.Format.uint8 || photo.numChannels != 3) {
      photo = photo.convert(format: im.Format.uint8, numChannels: 3);
    }
    return photo;
  }

  static final _hex = RegExp(r'^[0-9a-f]{64}$');

  static bool validFingerprint(String value) =>
      value.length == 64 && _hex.hasMatch(value);

  /// Bit agreement, not a probability. A near duplicate (>= .94) is a useful
  /// hint. Similar images (>= .80) need corroboration from the label or staff.
  static double similarity(String a, String b) {
    if (!validFingerprint(a) || !validFingerprint(b)) return 0;
    const bits = [0, 1, 1, 2, 1, 2, 2, 3, 1, 2, 2, 3, 2, 3, 3, 4];
    int digit(int c) => c <= 57 ? c - 48 : c - 87;
    var distance = 0;
    for (var i = 0; i < 64; ++i) {
      distance += bits[digit(a.codeUnitAt(i)) ^ digit(b.codeUnitAt(i))];
    }
    return 1 - distance / 256;
  }
}

/// A perceptual hash using fixed random sign projections of coarse contrast
/// and chroma. Keep the grid, seed and arithmetic stable across installations.
String _descriptor(im.Image photo) {
  final grid = im.copyResize(
    photo,
    width: 12,
    height: 12,
    interpolation: im.Interpolation.average,
  );
  final mean = grid.fold<num>(0, (sum, p) => sum + p.luminance) / grid.length;
  final features = <int>[];
  for (final p in grid) {
    features.addAll([
      (p.luminance - mean + (mean - 128) * .20).round(),
      (p.r - p.g).toInt(),
      (p.b - p.g).toInt(),
    ]);
  }
  final hash = StringBuffer();
  var seed = 0x1a87e409;
  var nibble = 0;
  for (var bit = 0; bit < 256; bit++) {
    var dot = 0;
    for (final value in features) {
      seed = (1664525 * seed + 1013904223) & 0xffffffff;
      dot += seed < 0x80000000 ? value : -value;
    }
    nibble = (nibble << 1) | (dot >= 0 ? 1 : 0);
    if (bit % 4 == 3) {
      hash.write(nibble.toRadixString(16));
      nibble = 0;
    }
  }
  return hash.toString();
}

/// Best effort for clear EAN-13s. Read horizontal and vertical scans in both
/// directions. Require a repeated checksum-valid result and no conflicting code.
String _ean13(im.Image image) {
  final hits = <String, int>{};
  for (final vertical in [false, true]) {
    final length = vertical ? image.height : image.width;
    if (length < 101) continue;
    final span = vertical ? image.width : image.height;
    final line = Uint8List(length);
    for (var row = 0; row < span; row += max(1, span ~/ 40)) {
      int low = 255, high = 0;
      for (var i = 0; i < length; i++) {
        final p = vertical ? image.getPixel(row, i) : image.getPixel(i, row);
        final y = line[i] = p.luminance.round();
        low = min(low, y);
        high = max(high, y);
      }
      if (high - low < 60) continue;
      final threshold = (high + low) ~/ 2;
      final runs = <int>[0]; // Alternating white, black, white...
      for (final y in line) {
        if ((y < threshold) == runs.length.isOdd) runs.add(0);
        runs.last++;
      }
      final onLine = <String>{};
      // EAN-13 has 59 runs between two clear margins.
      for (var i = 1; i + 59 < runs.length; i += 2) {
        if (runs[i - 1] < 3 || runs[i + 59] < 3) continue;
        final bars = runs.sublist(i, i + 59);
        final unit = bars.reduce((a, b) => a + b) / 95;
        if (min(runs[i - 1], runs[i + 59]) < 3 * unit) continue;
        const guards = [0, 1, 2, 27, 28, 29, 30, 31, 56, 57, 58];
        if (guards.any((j) => (bars[j] / unit - 1).abs() > .55)) continue;
        final code = _decodeBars(bars) ?? _decodeBars(bars.reversed.toList());
        if (code != null) onLine.add(code);
      }
      for (final code in onLine) {
        hits[code] = (hits[code] ?? 0) + 1;
      }
    }
  }
  return hits.length == 1 && hits.values.single >= 2 ? hits.keys.single : '';
}

String? _decodeBars(List<int> bars) {
  const widths = [3211, 2221, 2122, 1411, 1132, 1231, 1114, 1312, 1213, 3112];
  const parity = [
    'LLLLLL',
    'LLGLGG',
    'LLGGLG',
    'LLGGGL',
    'LGLLGG',
    'LGGLLG',
    'LGGGLL',
    'LGLGLG',
    'LGLGGL',
    'LGGLGL',
  ];
  final digits = <int>[0];
  var left = '';
  for (var i = 0; i < 12; i++) {
    final pos = 3 + 4 * i + (i < 6 ? 0 : 5);
    final group = bars.sublist(pos, pos + 4);
    final unit = group.reduce((a, b) => a + b) / 7;
    int pattern(Iterable<int> runs) =>
        runs.fold(0, (n, w) => 10 * n + (w / unit).round());
    var digit = widths.indexOf(pattern(group));
    if (i < 6) {
      left += digit >= 0 ? 'L' : 'G';
      if (digit < 0) digit = widths.indexOf(pattern(group.reversed));
    }
    if (digit < 0) return null;
    digits.add(digit);
  }
  digits[0] = parity.indexOf(left);
  if (digits[0] < 0) return null;
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    sum += digits[i] * (i.isEven ? 1 : 3);
  }
  return sum % 10 == 0 ? digits.join() : null;
}
