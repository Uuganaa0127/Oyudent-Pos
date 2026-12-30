import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'photo_memory.dart';
import 'product_image.dart';
import 'social_ai.dart';
import 'social_catalog.dart';

String _code(String text) =>
    text.toLowerCase().replaceAll(RegExp('[^a-z0-9а-яёөү]'), '');
String _spec(String text) => text
    .toLowerCase()
    .trim()
    .replaceAll(',', '.')
    .replaceAllMapped(RegExp(r'(\d)\s+(?=mg|g|ml|mm|cm|kg|pcs)'), (m) => m[1]!);
Set<String> _words(String text) => text
    .toLowerCase()
    .split(RegExp('[^a-z0-9а-яёөү.]+'))
    .where((s) => s.length >= 2 && s.length <= 64)
    .toSet();

class PhotoQuery {
  PhotoQuery(ProductImage image, this.label, {this.caption = ''})
    : photo = sha256.convert(image.jpeg).toString(),
      fingerprint = image.fingerprint,
      barcode = image.barcode.isNotEmpty ? image.barcode : label.barcode;

  final String photo, fingerprint, barcode, caption;
  final ProductLabel label;

  // Never learn from chat text. Use only observations from the package.
  late final Set<String> _codes = {
    if (barcode.isNotEmpty) photoDigest('barcode:${_code(barcode)}'),
    if (_code(label.ref).length >= 3) photoDigest('ref:${_code(label.ref)}'),
  };
  late final Set<String> _tokens = {
    ..._codes,
    ..._words(
      '${label.brand} ${label.name} ${label.shade} ${label.size} ${label.description}',
    ).take(22).map(photoDigest),
  };

  PhotoExample example(SocialItem item) {
    if (item.photoKey.isEmpty) throw const FormatException();
    return PhotoExample(
      photo: photo,
      product: photoDigest(item.photoKey),
      fingerprint: fingerprint,
      tokens: _tokens,
    );
  }

  /// A nearest-example score is only a rank, never a probability of product
  /// identity. Repeated near-identical confirmations cannot outvote a scan.
  double _learned(PhotoExample entry) {
    if (entry.photo == photo) return 120;
    final similarity = ProductImage.similarity(fingerprint, entry.fingerprint);
    final common = _tokens.intersection(entry.tokens).length;
    final overlap =
        common / max(1, _tokens.length + entry.tokens.length - common);
    final code = _codes.any(entry.tokens.contains);
    final labelScore = code
        ? 50.0
        : common >= 2 && overlap >= .4
        ? 38 * overlap
        : 0.0;
    return labelScore + _visualScore(similarity);
  }

  double _visualScore(double value) => value >= .94
      ? 54
      : value >= .8
      ? (value - .79) * 160
      : 0;

  Future<List<PhotoCandidate>> rank(
    List<SocialItem> items,
    PhotoMemory memory,
    Map<String, String> catalog,
  ) => Isolate.run(() => _rank(items, memory, catalog));

  List<PhotoCandidate> _rank(
    List<SocialItem> items,
    PhotoMemory memory,
    Map<String, String> catalog,
  ) {
    final learned = <String, double>{};
    for (final entry in memory.examples) {
      final score = _learned(entry);
      if (score > (learned[entry.product] ?? 0)) learned[entry.product] = score;
    }
    final names = _words(
      '${label.brand} ${label.name} ${label.description} $caption',
    );
    final specs = [label.shade, label.size]
        .map(_spec)
        .where((s) => s.isNotEmpty)
        .map(
          (s) => RegExp(
            '(?<!\\d[.])(?<![a-zа-яёөү0-9])${RegExp.escape(s)}(?![a-zа-яёөү0-9]|[.]\\d)',
          ),
        )
        .toList();
    final ref = _code(label.ref), bar = _code(barcode);
    final results = <PhotoCandidate>[];
    for (final item in items) {
      if (item.photoKey.isEmpty) continue;
      final codes = [item.sku, ...item.aliases.split('|')].map(_code).toSet();
      final bars = [item.barcode, ...item.barcodes].map(_code).toSet();
      final barcodeHit =
          bar.length >= 4 && (bars.contains(bar) || codes.contains(bar));
      final refHit = ref.length >= 3 && codes.contains(ref);
      final terms = '${item.label} ${item.aliases} ${item.sku} ${item.barcode}';
      final hits = names.intersection(_words(terms));
      final memoryScore = learned.isEmpty
          ? 0.0
          : learned[photoDigest(item.photoKey)] ?? 0.0;
      final reference = catalog[item.imageUrl];
      final visual = reference == null
          ? 0.0
          : _visualScore(ProductImage.similarity(fingerprint, reference));
      if (!barcodeHit &&
          !refHit &&
          memoryScore == 0 &&
          visual == 0 &&
          !hits.any((s) => s.length >= 3))
        continue;
      final variant = _spec(item.label);
      final specHits = specs.where((s) => s.hasMatch(variant)).length;
      final score =
          (barcodeHit ? 300 : 0) +
          (refHit ? 150 : 0) +
          min(6, hits.length) * 6 +
          specHits * 30 +
          memoryScore +
          visual * .65;
      results.add(
        PhotoCandidate(
          item,
          score,
          barcode: barcodeHit,
          ref: refHit,
          learned: memoryScore > 0,
          catalog: visual > 0,
          words: hits.isNotEmpty,
          checkVariant: specHits != specs.length,
        ),
      );
    }
    results.sort((a, b) {
      if (a.barcode != b.barcode) return a.barcode ? -1 : 1;
      return b.score.compareTo(a.score);
    });
    return results.take(3).toList();
  }
}

class PhotoCandidate {
  const PhotoCandidate(
    this.item,
    this.score, {
    this.barcode = false,
    this.ref = false,
    this.learned = false,
    this.catalog = false,
    this.words = false,
    this.checkVariant = false,
  });
  final SocialItem item;
  final double score;
  final bool barcode, ref, learned, catalog, words, checkVariant;
}

/// Manual correction must allow a different product even with no AI match.
Iterable<PhotoCandidate> searchPhotoItems(
  List<SocialItem> items,
  String search,
) sync* {
  final words = search.toLowerCase().trim().split(RegExp(r'\s+'));
  for (final item in items) {
    final text =
        '${item.label} ${item.sku} ${item.aliases} ${item.barcode} ${item.barcodes.join(' ')}'
            .toLowerCase();
    if (item.scanLabels.contains(search.trim()) || words.every(text.contains)) {
      yield PhotoCandidate(item, 0);
    }
  }
}
