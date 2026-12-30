import 'dart:math' as math;
import 'dart:typed_data';

import 'package:zxing_lib/common.dart';
import 'package:zxing_lib/zxing.dart';

// UPC-A shares the same bars as zero-prefixed EAN-13. Only ask for EAN-13
// so the reader never strips a zero from a real 13-digit catalog number.
const _linear = DecodeHint(
  possibleFormats: [
    BarcodeFormat.ean13,
    BarcodeFormat.ean8,
    BarcodeFormat.upcE,
    BarcodeFormat.code128,
    BarcodeFormat.code39,
  ],
);
const _matrix = DecodeHint(
  possibleFormats: [BarcodeFormat.qrCode, BarcodeFormat.dataMatrix],
);

/// Decode one tightly packed, 8-bit luminance frame on a worker isolate.
/// A missed scan is normal as the camera focuses or the label moves.
String? decodeBarcodeFrame(Uint8List bytes, int width, int height) {
  if (width < 16 ||
      height < 16 ||
      width > 4096 ||
      height > 4096 ||
      bytes.length != width * height ||
      !_hasContrast(bytes)) {
    return null;
  }

  final frame = PlanarYUVLuminanceSource(bytes, width, height);
  // Read the centered target first. A neighboring item may also be in view.
  final side = math.min(width, height);
  final target = frame.crop(
    (width - side) ~/ 2,
    (height - side) ~/ 2,
    side,
    side,
  );
  final horizontal = _read(target, _linear);
  if (horizontal != null) return horizontal;

  // ZXing searches 15 rows from the center out, in both directions. For
  // vertical barcodes transpose only those columns, not the entire frame.
  final columns = Uint8List(15 * height);
  final step = math.max(1, width ~/ 32);
  for (var i = 0; i < 15; i++) {
    final x = width ~/ 2 + (i - 7) * step;
    for (var y = 0; y < height; y++) {
      columns[i * height + y] = bytes[y * width + x];
    }
  }
  final vertical = _read(
    PlanarYUVLuminanceSource(columns, height, 15),
    _linear,
  );
  if (vertical != null) return vertical;

  final matrix = _read(target, _matrix);
  if (matrix != null || width <= height) return matrix;

  // Allow long labels that span more than the center square.
  return _read(frame, _linear);
}

bool _hasContrast(Uint8List bytes) {
  final step = bytes.length > 16384 ? 37 : 1;
  var low = 255, high = 0;
  for (var i = 0; i < bytes.length; i += step) {
    final sample = bytes[i];
    if (sample < low) low = sample;
    if (sample > high) high = sample;
    if (high - low >= 12) return true;
  }
  return false;
}

String? _read(LuminanceSource source, DecodeHint hints) {
  try {
    final image = BinaryBitmap(HybridBinarizer(source));
    final result = MultiFormatReader().decode(image, hints);
    if (hints == _linear) {
      // Never sell an adjacent label when the central target is out of focus.
      final ends = result.resultPoints?.nonNulls.take(2);
      if (ends == null ||
          ends.every((p) => p.x < source.width * .25) ||
          ends.every((p) => p.x > source.width * .75)) {
        return null;
      }
    }
    final text = result.text.trim();
    return text.isEmpty ? null : text;
  } on ReaderException {
    return null;
  } on ArgumentError {
    // A partially visible or damaged symbol can yield invalid grid coordinates.
    return null;
  } on FormatException {
    return null;
  }
}
