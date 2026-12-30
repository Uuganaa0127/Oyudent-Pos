import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';
import 'package:oyudent_pos/services/social_photos.dart';
import 'package:qr/qr.dart';
import 'package:zxing_lib/zxing.dart';

import 'cashier_fixture.dart';

const _camera = {'id': 'main', 'name': 'USB camera'};
const _scanner = MethodChannel('oyudent/scanner');
Finder _key(String name) => find.byKey(ValueKey(name));

void _configure(
  WidgetTester tester,
  Future<Object?> Function(MethodCall) handler,
) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 820);
  addTearDown(tester.view.reset);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_scanner, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(_scanner, null));
}

Future<void> _open(WidgetTester tester, String key) async {
  final button = _key(key);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _enter(WidgetTester tester, String value) async {
  await tester.enterText(_key('scan-input'), value);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Map<String, Object> _frame(String code) {
  const w = 640, h = 360;
  final bits = MultiFormatWriter().encode(code, BarcodeFormat.code128, 306, 80);
  final bytes = Uint8List(w * h)..fillRange(0, w * h, 232);
  for (var row = 0; row < bits.height; row++) {
    for (var col = 0; col < bits.width; col++) {
      if (bits.get(col, row)) bytes[(140 + row) * w + 167 + col] = 23;
    }
  }
  return {'width': w, 'height': h, 'bytes': bytes};
}

Map<String, Object> _qrFrame(String code) {
  const w = 640, h = 360;
  final symbol = QrImage(
    QrCode.fromData(data: code, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  const scale = 5;
  final side = symbol.moduleCount * scale;
  final pixels = Uint8List(w * h)..fillRange(0, w * h, 233);
  for (int y = 0; y < side; y++) {
    for (int x = 0; x < side; x++) {
      if (symbol.isDark(y ~/ scale, x ~/ scale)) {
        pixels[(y + (h - side) ~/ 2) * w + x + (w - side) ~/ 2] = 18;
      }
    }
  }
  return {'width': w, 'height': h, 'bytes': pixels};
}

Map<String, dynamic> _stock(String name, Map<String, dynamic> fields) => {
  'product_id': name,
  'variant_id': 'v-$name',
  'product_name': name,
  'warehouse_id': 'w',
  'branch_id': 'b',
  'unit_price': 300,
  'quantity': 5,
  ...fields,
};

void main() {
  test('Warehouse QR lookup stays local to manual photo search', () {
    final rows = socialStock([
      Product.fromApi(_stock('Dental item', {'lot_number': 'LOT-000045'})),
    ], DateTime.utc(2026, 12, 27));
    expect(
      searchPhotoItems(rows, 'LOT-000045').single.item.name,
      'Dental item',
    );
    expect(searchPhotoItems(rows, 'LOT-00004'), isEmpty);
    expect(rows.single.aliases, isNot(contains('LOT-000045')));
    expect(rows.single.barcodes, isNot(contains('LOT-000045')));
  });

  testWidgets(
    'QR mode starts the camera beside a reader and ignores a competing barcode',
    (tester) async {
      final methods = <String>[];
      final frames = [
        _frame('10001001'),
        _frame('10001001'),
        _qrFrame('Цуврал-012'),
        {'width': 640, 'height': 360, 'bytes': Uint8List(640 * 360)},
        _qrFrame('Цуврал-012'),
      ];
      _configure(tester, (call) async {
        methods.add(call.method);
        if (call.method == 'devices')
          return {
            'cameras': [_camera],
            'readers': ['USB Barcode Reader'],
          };
        if (call.method == 'frame' && frames.isNotEmpty)
          return frames.removeAt(0);
        return null;
      });
      await withCashier(
        tester,
        () async {
          await _open(tester, 'scan-sale');
          expect(methods, ['devices']);
          await _open(tester, 'scan-qr-mode');
          var guide = false;
          for (var i = 0; i < 250 && !methods.contains('stop'); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 100));
            guide |= _key('scan-qr-guide').evaluate().isNotEmpty;
          }
          expect(guide, isTrue);
          expect(methods.where((s) => s == 'stop'), hasLength(1));
          expect(frames, isEmpty);
          await tester.pumpAndSettle();
          expect(find.textContaining('Уншуулсан: QR product'), findsOneWidget);
          expect(find.text('1 ш'), findsWidgets);
          expect(tester.takeException(), isNull);
        },
        extraStock: [
          _stock('QR product', {
            'barcode': '00298',
            'lot_number': 'Цуврал-012',
          }),
        ],
      );
    },
  );

  testWidgets(
    'Warehouse REF, SKU and lot labels match exactly and keep leading zeros',
    (tester) async {
      _configure(
        tester,
        (call) async => {
          'readers': ['USB Scanner'],
        },
      );
      await withCashier(
        tester,
        () async {
          for (final (i, code) in [
            'LOT-000001',
            'OYB-000001',
            'REF-0003',
            'SKU-09',
            '00071',
          ].indexed) {
            await _open(tester, 'scan-sale');
            await _enter(tester, code);
            expect(
              find.textContaining('Уншуулсан: Right'),
              findsOneWidget,
              reason: code,
            );
            expect(find.text('${i + 1} ш'), findsWidgets);
          }
          for (final code in [
            '71',
            'REF-000',
            'REF-SIBLING',
            'REF-WRONG-WAREHOUSE',
          ]) {
            await _open(tester, 'scan-sale');
            await _enter(tester, code);
            expect(find.text('5 ш'), findsWidgets);
            expect(find.text(code), findsOneWidget);
          }
        },
        extraStock: [
          _stock('Right', {
            'batch_number': 'LOT-000001',
            'variantCode': 'OYB-000001',
            'sku': 'SKU-09',
            'qrCode': '00071',
            'variants': [
              {'id': 'v-Right', 'ref_number': 'REF-0003'},
              {'id': 'v-Wrong', 'ref_number': 'REF-SIBLING'},
              {
                'id': 'v-Right',
                'warehouse_id': 'elsewhere',
                'ref_number': 'REF-WRONG-WAREHOUSE',
              },
            ],
          }),
        ],
      );
    },
  );

  testWidgets(
    'A barcode shared with a different lot requires an explicit selection',
    (tester) async {
      _configure(
        tester,
        (call) async => {
          'readers': ['2D Scanner'],
        },
      );
      await withCashier(
        tester,
        () async {
          await _open(tester, 'scan-sale');
          await _enter(tester, '10001001');
          expect(find.text('Баркодын бараа сонгох'), findsOneWidget);
          expect(find.text('1 ш'), findsNothing);
          await tester.tap(find.text('Болих'));
          await tester.pumpAndSettle();
          expect(find.text('1 ш'), findsNothing);
        },
        extraStock: [
          _stock('Another lot', {'lot_number': '10001001', 'sku': '10001001'}),
        ],
      );
    },
  );

  testWidgets(
    'Non-product QR text and shelf labels are readable but never added as stock',
    (tester) async {
      const shelf = 'OYSH1-1234567890ABCDEF';
      _configure(
        tester,
        (call) async => {
          'readers': ['2D Scanner'],
        },
      );
      await withCashier(
        tester,
        () async {
          for (final data in [
            shelf,
            'https://example.test/p/10001001',
            '{"brand":"A","code":"10001001"}',
            'X' * 350,
          ]) {
            await _open(tester, 'scan-sale');
            await _enter(tester, data);
            expect(_key('scan-text'), findsOneWidget);
            expect(
              find.byWidgetPredicate(
                (widget) => widget is SelectableText && widget.data == data,
              ),
              findsOneWidget,
            );
            await tester.tap(
              find.descendant(
                of: _key('scan-text'),
                matching: find.text('Хаах'),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('1 ш'), findsNothing);
          }
        },
        extraStock: [
          _stock('Shelf', {'barcode': shelf}),
        ],
      );
    },
  );

  testWidgets(
    'Sales search accepts scanner keyboard suffixes without a dialog',
    (tester) async {
      _configure(
        tester,
        (call) async => throw StateError('Unexpected camera call'),
      );
      await withCashier(tester, () async {
        final search = find.widgetWithText(
          TextField,
          'Барааны нэр, код эсвэл баркод',
        );
        for (final (i, key) in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.tab,
        ].indexed) {
          await tester.enterText(search, '10001001');
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(find.text('${i + 1} ш'), findsWidgets);
          expect(tester.widget<TextField>(search).controller!.text, isEmpty);
        }
        expect(tester.takeException(), isNull);
      });
    },
  );

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    testWidgets(
      'Switch from reader to camera and back, then submit once with ${key.keyLabel}',
      (tester) async {
        final methods = <String>[];
        _configure(tester, (call) async {
          methods.add(call.method);
          if (call.method == 'devices') {
            return {
              'cameras': [_camera],
              'readers': ['USB Barcode Reader'],
            };
          }
          return null;
        });
        await withCashier(tester, () async {
          await _open(tester, 'scan-sale');
          expect(methods, ['devices']);
          await _open(tester, 'scan-use-camera');
          expect(find.text('USB camera'), findsOneWidget);
          await tester.enterText(_key('scan-input'), '10001001');
          await _open(tester, 'scan-stop-camera');
          final field = tester.widget<TextField>(_key('scan-input'));
          expect(field.focusNode!.hasFocus, isTrue);
          expect(field.controller!.text, '10001001');
          expect(methods.where((m) => m == 'stop'), hasLength(1));
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(_key('scan-input'), findsNothing);
          expect(find.text('1 ш'), findsWidgets);
          expect(tester.takeException(), isNull);
        });
      },
    );
  }

  testWidgets('Scanner button prioritizes a USB reader and accepts Tab', (
    tester,
  ) async {
    final methods = <String>[];
    _configure(tester, (call) async {
      methods.add(call.method);
      return {
        'cameras': [_camera],
        'readers': ['USB Barcode Reader'],
      };
    });
    await withCashier(tester, () async {
      await _open(tester, 'scan-sale');
      expect(find.text('USB Barcode Reader'), findsOneWidget);
      expect(
        tester.widget<TextField>(_key('scan-input')).focusNode!.hasFocus,
        isTrue,
      );
      await tester.enterText(_key('scan-input'), '10001001');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(methods, ['devices']);
      expect(find.text('1 ш'), findsWidgets);
      expect(_key('scan-input'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'Camera uses two new matching frames and releases after one unit',
    (tester) async {
      final methods = <String>[];
      final frames = [
        _frame('00123456'),
        _frame('10001001'),
        _frame('10001001'),
      ];
      int? session;
      _configure(tester, (call) async {
        methods.add(call.method);
        if (call.method == 'devices')
          return {
            'cameras': [_camera],
          };
        final args = call.arguments as Map;
        if (call.method == 'start') {
          expect(args['cameraId'], 'main');
          session = args['session'];
        }
        expect(args['session'], session);
        return call.method == 'frame' && frames.isNotEmpty
            ? frames.removeAt(0)
            : null;
      });
      await withCashier(tester, () async {
        await _open(tester, 'scan-sale');
        expect(find.text('USB camera'), findsOneWidget);
        for (var i = 0; i < 200 && !methods.contains('stop'); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle();
        expect(methods, [
          'devices',
          'start',
          'frame',
          'frame',
          'frame',
          'stop',
        ]);
        expect(find.text('1 ш'), findsWidgets);
        expect(_key('scan-input'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets('Camera refusal keeps keyboard/manual scan usable on F8', (
    tester,
  ) async {
    final methods = <String>[];
    _configure(tester, (call) async {
      methods.add(call.method);
      if (call.method == 'devices')
        return {
          'cameras': [_camera],
        };
      if (call.method == 'start') throw PlatformException(code: 'permission');
      return null;
    });
    await withCashier(tester, () async {
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(find.textContaining('Камерын эрх хаалттай'), findsOneWidget);
      expect(methods, ['devices', 'start', 'stop']);
      await _enter(tester, '00010001');
      expect(find.textContaining('Баркод олдсонгүй: 00010001'), findsOneWidget);
      expect(find.text('00010001'), findsOneWidget);
      expect(find.text('1 ш'), findsNothing);
    });
  });

  testWidgets(
    'Switch and close during startup discard stale results and release each session',
    (tester) async {
      final pending = Completer<void>();
      final opened = <int>[], closed = <int>[];
      _configure(tester, (call) async {
        if (call.method == 'devices')
          return {
            'cameras': [
              _camera,
              {'id': 'extra', 'name': 'Front camera'},
            ],
          };
        final args = call.arguments as Map;
        if (call.method == 'start') {
          opened.add(args['session']);
          await pending.future;
        }
        if (call.method == 'stop') closed.add(args['session']);
        return null;
      });
      await withCashier(tester, () async {
        await _open(tester, 'scan-sale');
        await _open(tester, 'scan-switch');
        expect(find.text('Front camera'), findsOneWidget);
        await _open(tester, 'scan-cancel');
        pending.complete();
        await tester.pumpAndSettle();
        expect(opened.toSet(), hasLength(2));
        expect(closed, opened);
        expect(find.text('1 ш'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'No camera required for product lookup and separate loan serial',
    (tester) async {
      _configure(tester, (call) async => {'cameras': [], 'readers': []});
      await withCashier(tester, () async {
        for (final label in ['Зээл', 'Шинэ зээл', 'Бараа нэмэх']) {
          await tester.ensureVisible(find.text(label).first);
          await tester.tap(find.text(label).first);
          await tester.pumpAndSettle();
        }
        await _open(tester, 'scan-loan-product');
        expect(find.textContaining('Камер олдсонгүй'), findsOneWidget);
        await _enter(tester, '10001001');
        expect(
          tester
              .widget<TextField>(_key('loan-product-search'))
              .controller!
              .text,
          '10001001',
        );
        await tester.tap(find.text('Composite').last);
        await tester.pumpAndSettle();
        final serial = _key('loan-product-serial');
        expect(tester.widget<TextField>(serial).controller!.text, isEmpty);
        await _open(tester, 'scan-loan-serial');
        await _enter(tester, 'SN-000042');
        expect(tester.widget<TextField>(serial).controller!.text, 'SN-000042');
      });
    },
  );

  testWidgets('Keyboard bursts on the sales page also work away from search', (
    tester,
  ) async {
    _configure(tester, (call) async => null);
    await withCashier(tester, () async {
      final field = find.widgetWithText(
        TextField,
        'Барааны нэр, код эсвэл баркод',
      );
      tester.widget<TextField>(field).focusNode!.unfocus();
      await tester.pumpAndSettle();
      for (final digit in '10001001'.split('')) {
        await tester.sendKeyEvent(
          digit == '0' ? LogicalKeyboardKey.digit0 : LogicalKeyboardKey.digit1,
          character: digit,
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('1 ш'), findsWidgets);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    });
  });

  testWidgets(
    'A valid UPC alias resolves only to the matching variant and branch',
    (tester) async {
      _configure(tester, (call) async => {'cameras': [], 'readers': []});
      await withCashier(
        tester,
        () async {
          await _open(tester, 'scan-sale');
          await _enter(tester, '0036000291452');
          expect(find.textContaining('Уншуулсан: Right'), findsOneWidget);
          expect(find.text('Баркодын бараа сонгох'), findsNothing);
          await _open(tester, 'scan-sale');
          await _enter(tester, '0036000291453');
          expect(find.textContaining('Баркод олдсонгүй:'), findsOneWidget);
          expect(find.text('1 ш'), findsWidgets);
        },
        extraStock: [
          for (final name in ['Right', 'Sibling'])
            {
              'product_id': 'item',
              'variant_id': name,
              'product_name': name,
              'quantity': 4,
              'unit_price': 50,
              'branch_id': 'b',
              'warehouse_id': 'w',
              'barcode': '',
              'variants': [
                {
                  'id': 'Right',
                  'barcode': '036000291452',
                  'branch_id': 'other',
                },
                {'id': 'Right', 'bar_code': '036000291452', 'branch_id': 'b'},
                {'id': 'Sibling', 'barcode': '036000291453'},
              ],
            },
        ],
      );
    },
  );
}
