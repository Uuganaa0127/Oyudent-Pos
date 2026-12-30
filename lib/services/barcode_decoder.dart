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
  tryHarder: true,
  alsoInverted: true,
  possibleFormats: [BarcodeFormat.qrCode, BarcodeFormat.dataMatrix],
);

/// Decode one tightly packed, 8-bit luminance frame on a worker isolate.
/// A missed scan is normal as the camera focuses or the label moves.
/// [qrOnly] stays on the two-dimensional readers so a nearby product
/// barcode cannot finish a scan of a lot QR or a Data Matrix label.
String? decodeBarcodeFrame(
  Uint8List bytes,
  int width,
  int height, {
  bool qrOnly = false,
}) {
  if (width < 16 ||
      height < 16 ||
      width > 4096 ||
      height > 4096 ||
      bytes.length != width * height) {
    return null;
  }

  final pixels = _normalize(bytes);
  if (pixels == null) return null;
  final frame = PlanarYUVLuminanceSource(pixels, width, height);
  final side = math.min(width, height);
  LuminanceSource center(int size) =>
      frame.crop((width - size) ~/ 2, (height - size) ~/ 2, size, size);

  // Check the aiming area first, even if a long 1D label crosses the
  // guide line. A full-frame pass also covers close-ups and wide cameras.
  final matrix = _read(center(side ~/ 2), _matrix);
  if (matrix != null) return matrix;
  if (qrOnly) return _read(frame, _matrix);
  final horizontal = _read(center(side), _linear);
  if (horizontal != null) return horizontal;

  // ZXing searches 15 rows from the center out, in both directions. For
  // vertical barcodes transpose only those columns, not the entire frame.
  final columns = Uint8List(15 * height);
  final step = math.max(1, width ~/ 32);
  for (var i = 0; i < 15; i++) {
    final x = width ~/ 2 + (i - 7) * step;
    for (var y = 0; y < height; y++) {
      columns[i * height + y] = pixels[y * width + x];
    }
  }
  final vertical = _read(
    PlanarYUVLuminanceSource(columns, height, 15),
    _linear,
  );
  if (vertical != null) return vertical;

  final wide = _read(frame, _matrix);
  if (wide != null || width <= height) return wide;
  return _read(frame, _linear);
}

// The hybrid threshold treats blocks with a range of 24 or less as flat.
// Only stretch dim frames. Return high contrast camera data without copying.
Uint8List? _normalize(Uint8List bytes) {
  final step = bytes.length > 16384 ? 37 : 1;
  var low = 255, high = 0;
  for (var i = 0; i < bytes.length; i += step) {
    final sample = bytes[i];
    if (sample < low) low = sample;
    if (sample > high) high = sample;
    if (high - low >= 64) return bytes;
  }
  final range = high - low;
  if (range < 12) return null;
  final scale = Uint8List(256);
  for (var i = 0; i < scale.length; i++) {
    scale[i] = ((i - low) * 255 ~/ range).clamp(0, 255);
  }
  final adjusted = Uint8List(bytes.length);
  for (var i = 0; i < bytes.length; i++) {
    adjusted[i] = scale[bytes[i]];
  }
  return adjusted;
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
    } else {
      // Widening the search must not silently ring up a label at the
      // edge of the image while the cashier is aiming at another item.
      final marks = result.resultPoints?.nonNulls;
      if (marks == null ||
          marks.every((p) => p.x < source.width * .2) ||
          marks.every((p) => p.x > source.width * .8) ||
          marks.every((p) => p.y < source.height * .15) ||
          marks.every((p) => p.y > source.height * .85)) {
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
  } on UnsupportedError {
    return null;
  } on TypeError {
    // ZXing force-unwraps the charset for ECI byte segments. A missing
    // codec should skip this symbol rather than terminate camera capture.
    return null;
  }
}
