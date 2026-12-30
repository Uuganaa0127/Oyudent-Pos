import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/barcode_decoder.dart';
import 'package:qr/qr.dart';
import 'package:zxing_lib/zxing.dart';

const _width = 1280, _height = 720;

// Render actual modules into a larger camera frame with a white margin,
// nonzero blacks and a slight illumination gradient.
Uint8List _label(
  BarcodeFormat format,
  String code, {
  bool rotated = false,
  int linearWidth = 510,
}) {
  final square =
      format == BarcodeFormat.qrCode || format == BarcodeFormat.dataMatrix;
  final bits = MultiFormatWriter().encode(
    code,
    format,
    square ? 208 : linearWidth,
    square ? 208 : 108,
  );
  final bytes = Uint8List(_width * _height)
    ..fillRange(0, _width * _height, 228);
  final left = (_width - (rotated ? bits.height : bits.width)) ~/ 2;
  final top = (_height - (rotated ? bits.width : bits.height)) ~/ 2;
  for (var y = 0; y < bits.height; y++) {
    for (var x = 0; x < bits.width; x++) {
      final px = left + (rotated ? bits.height - 1 - y : x);
      final py = top + (rotated ? x : y);
      bytes[py * _width + px] = (bits.get(x, y) ? 25 : 204) + x ~/ 20;
    }
  }
  return bytes;
}

const _productUrl = 'https://example.test/product/00123456?lot=A-42';

// A small printed QR in a wide camera frame. Simulate rotation, uneven
// illumination and mild noise rather than passing the decoder a clean bitmap.
Uint8List _qrFrame({
  String value = _productUrl,
  int size = 172,
  int centerX = _width ~/ 2,
  int centerY = _height ~/ 2,
  double angle = 0,
  bool inverted = false,
  int contrast = 184,
  Uint8List? background,
}) {
  // Independently generate UTF-8, error correction M, as used on stock labels.
  final qr = QrImage(
    QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  final pitch = size / (qr.moduleCount + 8);
  final image = background ?? Uint8List(_width * _height);
  final cos = math.cos(angle), sin = math.sin(angle);
  for (var y = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++) {
      final dx = x - centerX, dy = y - centerY;
      final col = ((cos * dx + sin * dy) / pitch + qr.moduleCount / 2).floor();
      final row = ((cos * dy - sin * dx) / pitch + qr.moduleCount / 2).floor();
      final inside =
          col >= 0 && col < qr.moduleCount && row >= 0 && row < qr.moduleCount;
      if (!inside && background != null) continue;
      final dark = (inside && qr.isDark(row, col)) != inverted;
      final shade = 130 + x ~/ 132 + ((x * 11 + y * 7) % 3);
      image[y * _width + x] = shade + (dark ? -1 : 1) * (contrast ~/ 2);
    }
  }
  return image;
}

void main() {
  test('preserves UTF-8 lot numbers and leading zeros', () {
    for (final code in ['Цуврал-012', '0000012345']) {
      final bytes = _qrFrame(value: code, size: 195);
      expect(decodeBarcodeFrame(bytes, _width, _height), code);
    }
  });

  test('reads a QR on a dark screen and a rotated printed URL', () {
    for (final inverted in [true, false]) {
      final frame = _qrFrame(inverted: inverted, angle: .31);
      expect(
        decodeBarcodeFrame(frame, _width, _height),
        _productUrl,
        reason: 'inverted=$inverted',
      );
    }
  });

  test('reads a low contrast QR on a pale label', () {
    final frame = _qrFrame(contrast: 18, size: 213);
    expect(decodeBarcodeFrame(frame, _width, _height), _productUrl);
  });

  test('a QR straddling the old square crop can still be read', () {
    final frame = _qrFrame(size: 286, centerX: 937);
    expect(decodeBarcodeFrame(frame, _width, _height), _productUrl);
  });

  test('the full-frame pass ignores neighboring QR labels at the edges', () {
    for (final x in [115, _width - 115]) {
      final frame = _qrFrame(size: 160, centerX: x);
      expect(decodeBarcodeFrame(frame, _width, _height), isNull);
      expect(decodeBarcodeFrame(frame, _width, _height, qrOnly: true), isNull);
    }
  });

  test('reads a small product QR on a 720p frame', () {
    final frame = _qrFrame(size: 82, angle: .015);
    expect(decodeBarcodeFrame(frame, _width, _height), _productUrl);
  });

  test('the center QR wins over the printed barcode directly below it', () {
    final linear = _label(BarcodeFormat.code128, 'OTHER');
    final frame = _qrFrame(size: 123, centerY: 238, background: linear);
    expect(decodeBarcodeFrame(frame, _width, _height), _productUrl);
  });

  test('a QR beside the central linear target does not replace it', () {
    final linear = _label(BarcodeFormat.code128, 'OTHER');
    final frame = _qrFrame(size: 142, centerY: 131, background: linear);
    expect(decodeBarcodeFrame(frame, _width, _height), 'OTHER');
    expect(
      decodeBarcodeFrame(frame, _width, _height, qrOnly: true),
      _productUrl,
    );
  });

  test('QR-only mode rejects linear labels but also supports Data Matrix', () {
    final linear = _label(BarcodeFormat.code128, '012345');
    final matrix = _label(BarcodeFormat.dataMatrix, 'SN-002984');
    expect(decodeBarcodeFrame(linear, _width, _height, qrOnly: true), isNull);
    expect(
      decodeBarcodeFrame(matrix, _width, _height, qrOnly: true),
      'SN-002984',
    );
  });

  for (final (format, data) in [
    (BarcodeFormat.ean13, '4006381333931'),
    (BarcodeFormat.ean13, '0036000291452'),
    (BarcodeFormat.ean8, '96385074'),
    (BarcodeFormat.upcA, '036000291452'),
    (BarcodeFormat.upcE, '04252614'),
    (BarcodeFormat.code128, '00123456'),
    (BarcodeFormat.code39, 'LOT-003X'),
    (BarcodeFormat.qrCode, 'SKU-00022'),
    (BarcodeFormat.dataMatrix, 'SN-002984'),
  ]) {
    test('decodes ${format.name} $data in either orientation', () {
      for (final rotated in [false, true]) {
        final bytes = _label(format, data, rotated: rotated);
        final expected = format == BarcodeFormat.upcA ? '0$data' : data;
        expect(
          decodeBarcodeFrame(bytes, _width, _height),
          expected,
          reason: 'rotated=$rotated',
        );
      }
    });
  }

  test('reads a small label on a busy background while it is in focus', () {
    final bytes = _label(BarcodeFormat.ean13, '4006381333931');
    for (var y = 0; y < _height; y++) {
      for (var x = 0; x < _width; x++) {
        if (x < 350 || x >= 930) {
          bytes[y * _width + x] = (x * 31 + y * 3) % 250;
        }
      }
    }
    expect(decodeBarcodeFrame(bytes, _width, _height), '4006381333931');
  });

  test('prefers the centered target over a second label at the left edge', () {
    final bytes = _label(BarcodeFormat.ean13, '4006381333931');
    final edge = MultiFormatWriter().encode(
      '96385074',
      BarcodeFormat.ean8,
      234,
      110,
    );
    for (var y = 0; y < edge.height; y++) {
      for (var x = 0; x < edge.width; x++) {
        bytes[(y + 305) * _width + x + 20] = edge.get(x, y) ? 25 : 225;
      }
    }
    expect(decodeBarcodeFrame(bytes, _width, _height), '4006381333931');
    for (var y = 0; y < _height; y++) {
      bytes.fillRange(y * _width + 350, (y + 1) * _width, 228);
    }
    expect(decodeBarcodeFrame(bytes, _width, _height), isNull);
  });

  test('a long label may extend outside the central square', () {
    final bytes = _label(
      BarcodeFormat.code128,
      'LOT-003X-778',
      linearWidth: 1010,
    );
    expect(decodeBarcodeFrame(bytes, _width, _height), 'LOT-003X-778');
  });

  test('a partially obscured barcode produces no match', () {
    final bytes = _label(BarcodeFormat.code128, 'LOT-003X');
    for (var y = 0; y < _height; y++) {
      bytes.fillRange(y * _width + 530, y * _width + 710, 252);
    }
    expect(decodeBarcodeFrame(bytes, _width, _height), isNull);
  });

  test('blank, truncated and invalid camera frames are ignored', () {
    final blank = Uint8List(_width * _height);
    expect(decodeBarcodeFrame(blank, _width, _height), isNull);
    blank.fillRange(0, blank.length, 245);
    expect(decodeBarcodeFrame(blank, _width, _height), isNull);
    expect(decodeBarcodeFrame(blank, _height, _height), isNull);
    expect(decodeBarcodeFrame(Uint8List(0), 0, 0), isNull);
    expect(decodeBarcodeFrame(Uint8List(1), -1, -1), isNull);
  });
}
