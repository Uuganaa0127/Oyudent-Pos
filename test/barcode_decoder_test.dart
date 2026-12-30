import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/barcode_decoder.dart';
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

void main() {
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
