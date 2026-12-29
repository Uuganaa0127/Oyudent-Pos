import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:oyudent_pos/services/product_image.dart';

im.Image _box() {
  final image = im.Image(width: 180, height: 120)
    ..clear(im.ColorRgb8(240, 240, 240));
  im.fillRect(
    image,
    x1: 20,
    x2: 160,
    y1: 30,
    y2: 90,
    color: im.ColorRgb8(30, 80, 200),
  );
  im.fillRect(
    image,
    x1: 40,
    x2: 70,
    y1: 40,
    y2: 80,
    color: im.ColorRgb8(20, 25, 40),
  );
  return image;
}

// EAN-13 4006381333931, with a 10-module margin on each side.
im.Image _label({bool broken = false}) {
  const left =
      '0001101'
      '0100111'
      '0101111'
      '0111101'
      '0001001'
      '0110011';
  const right =
      '1000010'
      '1000010'
      '1000010'
      '1110100'
      '1000010';
  final last = broken ? '1101100' : '1100110';
  final bits = '101${left}01010$right${last}101';
  final image = im.Image(width: 345, height: 60)
    ..clear(im.ColorRgb8(255, 255, 255));
  for (final p in image) {
    final index = p.x ~/ 3 - 10;
    if (index >= 0 && index < bits.length && bits[index] == '1') {
      p.setRgb(0, 0, 0);
    }
  }
  return image;
}

void main() {
  test(
    'Photo preprocessing strips metadata and applies EXIF orientation',
    () async {
      final image = im.Image(width: 1680, height: 120);
      image.exif.imageIfd
        ..orientation = 6
        ..imageDescription = 'sample-private-text';
      final input = im.encodeJpg(image);
      expect(latin1.decode(input), contains('sample-private-text'));
      final prepared = await ProductImage.prepare(input);
      final decoded = im.decodeJpg(prepared.jpeg)!;
      expect((decoded.width, decoded.height), (100, 1400));
      expect(decoded.exif.imageIfd.orientation, isNull);
      expect(
        latin1.decode(prepared.jpeg),
        isNot(contains('sample-private-text')),
      );
      expect(prepared.barcode, isEmpty);
    },
  );

  test(
    'Descriptor is stable across formats and distinguishes other packaging',
    () async {
      final input = _box();
      final png = await ProductImage.prepare(im.encodePng(input));
      final webp = await ProductImage.prepare(im.encodeWebP(input));
      final jpg = await ProductImage.prepare(
        im.encodeJpg(im.copyResize(input, width: 360), quality: 72),
      );
      final other = await ProductImage.prepare(
        im.encodePng(input..clear(im.ColorRgb8(200, 20, 50))),
      );
      expect(ProductImage.validFingerprint(png.fingerprint), isTrue);
      expect(webp.fingerprint, png.fingerprint);
      expect(
        ProductImage.similarity(png.fingerprint, jpg.fingerprint),
        greaterThanOrEqualTo(.94),
      );
      expect(
        ProductImage.similarity(png.fingerprint, other.fingerprint),
        lessThan(.80),
      );
      expect(ProductImage.validFingerprint('x' * 64), isFalse);
      expect(ProductImage.validFingerprint('a' * 63), isFalse);
      expect(ProductImage.similarity('bad', 'bad'), 0);
      expect(ProductImage.similarity(png.fingerprint, png.fingerprint), 1);
    },
  );

  test('Catalog descriptors match the portable staff example format', () async {
    final bytes = im.encodePng(_box());
    final reference = await ProductImage.reference(bytes);
    expect(
      reference,
      'd96aa03ba8236be8efad84ce3755a0b5e3ac01175ec69d87b2f6981e3e8c2a8f',
    );
    expect(reference, (await ProductImage.prepare(bytes)).fingerprint);
    await expectLater(
      ProductImage.reference(im.encodeGif(_box())),
      throwsFormatException,
    );
  });

  test('Only repeated, checksum-valid EAN-13 scans are accepted', () async {
    for (final angle in [0, 90, 180, 270]) {
      final image = im.copyRotate(_label(), angle: angle);
      final result = await ProductImage.prepare(im.encodeJpg(image));
      expect(result.barcode, '4006381333931');
    }
    final bad = await ProductImage.prepare(im.encodePng(_label(broken: true)));
    expect(bad.barcode, isEmpty);
  });

  test(
    'Reject unsupported, corrupted, animated or oversized attachments',
    () async {
      final animation = _box()..addFrame(_box());
      for (final input in [
        Uint8List(9),
        Uint8List(8 * 1024 * 1024 + 1),
        Uint8List.fromList([255, 216, ...List.filled(40, 0)]),
        im.encodeGif(_box()),
        im.encodePng(animation),
        im.encodePng(im.Image(width: 8200, height: 1)),
      ]) {
        await expectLater(ProductImage.prepare(input), throwsFormatException);
      }
    },
  );
}
