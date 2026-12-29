import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/photo_memory.dart';
import 'package:oyudent_pos/services/product_image.dart';
import 'package:oyudent_pos/services/social_ai.dart';
import 'package:oyudent_pos/services/social_catalog.dart';
import 'package:oyudent_pos/services/social_photos.dart';

const _branch = 'Oyudent-Oimon';
const _otherBranch = 'Centech-RiverGarden';
const _a2 = SocialItem(
  name: 'VITA VM LC',
  sku: 'LC-A2',
  variant: 'A2 · 2 g',
  barcode: '1234567890123',
  barcodes: ['4006381333931'],
  aliases: 'VITA|Ref-449',
  photoKey: '["10","21"]',
  imageUrl: 'https://oyudent.com/lc-a2.png',
  stock: 28,
  price: 67890,
);
const _a3 = SocialItem(
  name: 'VITA VM LC',
  sku: 'LC-A3',
  variant: 'A3 · 4 g',
  barcode: '1234567890124',
  photoKey: '["10","22"]',
  stock: 2,
  price: 76543,
);
const _unknown = SocialItem(name: 'VITA', sku: 'LC-A2', stock: 3, price: 2);

// The decoder and EAN reader have their own tests. Here the input is the
// prepared image with a deterministic, controllable visual descriptor.
PhotoQuery _query({
  String id = 'sample-photo-1',
  String color = 'a',
  String barcode = '',
  ProductLabel label = const ProductLabel(),
  String caption = '',
}) => PhotoQuery(
  ProductImage(
    jpeg: Uint8List.fromList(utf8.encode(id)),
    fingerprint: color * 64,
    barcode: barcode,
  ),
  label,
  caption: caption,
);

void main() {
  group('Branch photo memory', () {
    late Directory dir;
    late PhotoStore store;
    late File transfer;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('pos-photo-learning-');
      addTearDown(() => dir.deleteSync(recursive: true));
      store = PhotoStore(File('${dir.path}/local/memory.json'), _branch);
      transfer = File('${dir.path}/export.json');
    });

    test('Confirm, correct and forget survive re-opening the store', () async {
      final q = _query();
      expect((await store.load()).count, 0);
      await store.confirm(q.example(_a3));
      await store.confirm(q.example(_a3));
      final reopened = PhotoStore(store.file, _branch);
      expect((await reopened.load()).count, 1);
      await reopened.confirm(q.example(_a2));
      await store.confirm(_query(id: 'another').example(_a2));
      final memory = await reopened.load();
      expect(memory.count, 2);
      expect(memory.products, 1);
      final ranks = await q.rank([_a3, _a2], memory, {});
      expect(ranks.single.item.photoKey, _a2.photoKey);
      expect(ranks.single.learned, isTrue);
      await reopened.forget(q.photo);
      expect(
        (await store.load()).examples.single.photo,
        _query(id: 'another').photo,
      );
    });

    test(
      'Exports exclude photos, caption tokens, identity and raw label text',
      () async {
        const label = ProductLabel(
          brand: 'VITA',
          name: 'NovaFlow',
          ref: 'NF-123',
          barcode: '1234567890123',
          description: 'silver box',
        );
        final sample = _query(
          label: label,
          caption: 'privatecustomer 99887766',
        );
        final example = sample.example(_a2);
        expect(example.tokens, _query(label: label).example(_a2).tokens);
        expect(example.tokens, contains(photoDigest('novaflow')));
        expect(example.tokens, isNot(contains(photoDigest('privatecustomer'))));
        await store.confirm(example);
        await store.exportFile(transfer);
        final encoded = transfer.readAsStringSync();
        expect(encoded, store.file.readAsStringSync());
        for (final secret in [
          _branch,
          'privatecustomer',
          '99887766',
          'sample-photo-1',
          base64Encode(utf8.encode('sample-photo-1')),
          label.name,
          label.ref,
          label.barcode,
          label.description,
          _a2.name,
          _a2.sku,
          _a2.imageUrl!,
          _a2.photoKey,
        ]) {
          expect(encoded, isNot(contains(secret)));
        }
        final row = (jsonDecode(encoded)['examples'] as List).single as Map;
        expect(
          row.keys,
          unorderedEquals(['photo', 'product', 'fingerprint', 'tokens']),
        );
        expect(row['product'], photoDigest(_a2.photoKey));
        expect(row['tokens'], everyElement(matches(RegExp(r'^[a-f0-9]{64}$'))));
      },
    );

    test(
      'Merge preserves local corrections and repeated imports are idempotent',
      () async {
        final source = PhotoStore(File('${dir.path}/other.json'), _branch);
        final repeated = _query();
        final corrected = _query(id: 'correction');
        final fresh = _query(id: 'third');
        for (final q in [repeated, corrected, fresh]) {
          await source.confirm(q.example(_a3));
        }
        await source.exportFile(transfer);
        await store.confirm(repeated.example(_a3));
        await store.confirm(corrected.example(_a2));
        final first = await store.importFile(transfer);
        expect((first.added, first.duplicates, first.conflicts), (1, 1, 1));
        final again = await store.importFile(transfer);
        expect((again.added, again.duplicates, again.conflicts), (0, 2, 1));
        final memory = await store.load();
        expect(memory.count, 3);
        expect(memory.products, 2);
        final ranked = await corrected.rank([_a3, _a2], memory, {});
        expect(ranked.first.item.photoKey, _a2.photoKey);
      },
    );

    test(
      'Branch mismatch and self-export leave stored examples unchanged',
      () async {
        final other = PhotoMemory(_otherBranch)..confirm(_query().example(_a2));
        transfer.writeAsStringSync(other.encode());
        await store.confirm(_query().example(_a3));
        final before = store.file.readAsStringSync();
        final local = await store.load();
        expect(() => local.merge(other), throwsFormatException);
        await expectLater(store.importFile(transfer), throwsFormatException);
        await expectLater(
          PhotoStore(store.file, _otherBranch).load(),
          throwsFormatException,
        );
        await expectLater(store.exportFile(store.file), throwsFormatException);
        expect(store.file.readAsStringSync(), before);
      },
    );

    test(
      'Queued writes survive a rejected import and concurrent confirmations',
      () async {
        final reopened = PhotoStore(store.file, _branch);
        transfer.writeAsStringSync('{}');
        await Future.wait([
          store.confirm(_query().example(_a3)),
          expectLater(reopened.importFile(transfer), throwsFormatException),
          reopened.confirm(_query(id: 'another').example(_a2)),
          store.confirm(_query().example(_a2)),
        ]);
        final memory = await store.load();
        expect(memory.count, 2);
        expect(memory.products, 1);
        expect(memory.examples.first.product, photoDigest(_a2.photoKey));
      },
    );

    test('Corrupt or unsupported transfers never partially replace local data', () async {
      await store.confirm(_query().example(_a2));
      final before = store.file.readAsStringSync();
      final row = _query(id: 'unseen').example(_a3).toJson();
      // Recalculate the checksum so malformed rows exercise schema validation.
      String transferData(List<Object?> rows, {int version = 1}) {
        final map = jsonDecode(before) as Map<String, dynamic>;
        map.remove('checksum');
        map['examples'] = rows;
        map['version'] = version;
        map['checksum'] = photoDigest(jsonEncode(map));
        return jsonEncode(map);
      }

      for (final data in [
        '{',
        before.replaceFirst(
          photoDigest(_a2.photoKey),
          photoDigest(_a3.photoKey),
        ),
        transferData([row], version: 20),
        transferData([row, row]),
        transferData([row, null]),
        transferData([
          {...row, 'photo': 'url'},
        ]),
        transferData([
          {...row, 'fingerprint': 'broken'},
        ]),
        transferData([
          {
            ...row,
            'tokens': ['private text'],
          },
        ]),
        transferData([
          {
            ...row,
            'tokens': [photoDigest('a'), photoDigest('a')],
          },
        ]),
        transferData([
          {...row, 'caption': 'private text'},
        ]),
      ]) {
        transfer.writeAsStringSync(data);
        await expectLater(store.importFile(transfer), throwsFormatException);
        expect(store.file.readAsStringSync(), before);
      }
    });
  });

  test('A verified photo uses current variant facts and caption quantity and discount rules', () {
    final reply = confirmedPhotoReply(
      _a3,
      'Do you have 3 packs?',
      english: false,
    );
    expect(reply.status, 'short');
    expect(reply.quantity, 3);
    expect(reply.draft, contains('76,543'));
    expect(
      confirmedPhotoReply(_a3, '10% discount?', english: false).draft,
      isNot(contains('₮')),
    );
    expect(
      confirmedPhotoReply(_a3, '', english: true).draft,
      startsWith('Hello'),
    );
  });

  group('Photo candidates', () {
    test('Scanned EAN in another lot takes priority over OCR and previous examples', () async {
      final q = _query(
        barcode: '4006381333931',
        label: const ProductLabel(
          barcode: '1234567890124',
          ref: 'LC-A3',
          shade: 'A3',
          size: '4 g',
        ),
      );
      final memory = PhotoMemory(_branch)..confirm(q.example(_a3));
      final ranked = await q.rank([_a3, _a2], memory, {});
      expect(q.barcode, '4006381333931');
      expect(ranked.first.item.photoKey, _a2.photoKey);
      expect(ranked.first.barcode, isTrue);
      expect(ranked.first.checkVariant, isTrue);
      expect(ranked.last.ref, isTrue);
      expect(ranked.last.learned, isTrue);
      expect(ranked.last.barcode, isFalse);
    });

    test(
      'Shades and size distinguish similar names, and REF matches aliases',
      () async {
        final memory = PhotoMemory(_branch);
        final label = _query(
          label: const ProductLabel(brand: 'VITA', shade: 'A2', size: '2g'),
        );
        final ranked = await label.rank([_a3, _a2], memory, {});
        expect(ranked.first.item.photoKey, _a2.photoKey);
        expect(ranked.first.checkVariant, isFalse);
        expect(ranked.last.checkVariant, isTrue);
        final ref = _query(label: const ProductLabel(ref: 'REF449'));
        final hits = await ref.rank([_a3, _a2], memory, {});
        expect(hits.single.ref, isTrue);
        expect(hits.single.item.photoKey, _a2.photoKey);
      },
    );

    test(
      'Decimal quantities do not match partial or integer amounts',
      () async {
        const item = SocialItem(
          name: 'VITA VM LC',
          sku: 'VC',
          variant: 'A3.5 · 2.5 g',
          photoKey: 'v',
          stock: 1,
          price: 1,
        );
        for (final size in ['25g', '5 g', '2,5 g']) {
          final result = await _query(
            label: ProductLabel(brand: 'VITA', size: size),
          ).rank([item], PhotoMemory(_branch), {});
          expect(result.single.checkVariant, size != '2,5 g');
        }
      },
    );

    test('A2 and 2 g do not match longer shade codes and amounts', () async {
      const lookalike = SocialItem(
        name: 'VITA VM LC',
        sku: 'LC-A20',
        variant: 'A20 · 12 g',
        photoKey: '["10","20"]',
        stock: 1,
        price: 1,
      );
      for (final label in [
        const ProductLabel(brand: 'VITA', shade: 'A2'),
        const ProductLabel(brand: 'VITA', size: '2g'),
      ]) {
        final ranked = await _query(label: label)
            .rank([lookalike, _a2], PhotoMemory(_branch), {});
        expect(ranked.first.item.photoKey, _a2.photoKey);
        expect(ranked.first.checkVariant, isFalse);
        expect(ranked.last.checkVariant, isTrue);
      }
    });

    test(
      'New photos benefit from learned text and appearance separately',
      () async {
        const label = ProductLabel(
          name: 'Unknown branding',
          description: 'blue box',
        );
        final old = _query(label: label);
        final memory = PhotoMemory(_branch);
        final newText = _query(id: 'different', color: '5', label: label);
        final newVisual = _query(id: 'similar');
        for (final sample in [newText, newVisual]) {
          expect(await sample.rank([_a3, _a2], memory, {}), isEmpty);
        }
        memory.confirm(old.example(_a3));
        for (final sample in [newText, newVisual]) {
          final result = await sample.rank([_a3, _a2], memory, {});
          expect(result.single.item.photoKey, _a3.photoKey);
          expect(result.single.learned, isTrue);
          expect(await sample.rank([_a2], memory, {}), isEmpty);
        }
      },
    );

    test(
      'Catalog images and captions are hints, never new confirmations',
      () async {
        final memory = PhotoMemory(_branch);
        final q = _query();
        final result = await q.rank(
          [_a2, _a3],
          memory,
          {_a2.imageUrl!: q.fingerprint},
        );
        expect(result.single.catalog, isTrue);
        expect(result.single.learned, isFalse);
        final text = _query(caption: 'VITA байна уу?');
        final items = List.generate(
          5,
          (i) => SocialItem(
            name: 'VITA',
            sku: 'code$i',
            photoKey: 'id-$i',
            stock: 1,
            price: 1,
          ),
        );
        final hints = await text.rank(items, memory, {});
        expect(hints, hasLength(3));
        expect(hints.every((hint) => hint.words), isTrue);
        expect(memory.count, 0);
        expect(await text.rank([_unknown], memory, {}), isEmpty);
        expect(() => text.example(_unknown), throwsFormatException);
      },
    );

    test('Manual correction can find missed products by variant or alternate barcode', () {
      final items = [_a3, _a2];
      expect(searchPhotoItems(items, 'a2  VITA').single.item, _a2);
      expect(searchPhotoItems(items, '4006381333931').single.item, _a2);
      expect(searchPhotoItems(items, 'unknown'), isEmpty);
    });
  });
}
