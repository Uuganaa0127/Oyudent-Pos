import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';

void main() {
  testWidgets('sales fits the compact desktop window and switches language', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MaterialApp(home: PosShell()));
    await tester.pumpAndSettle();
    expect(find.text('Одоогийн захиалга'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(tester.takeException(), isNull);

    final firstProduct = find
        .descendant(of: find.byType(GridView), matching: find.byType(InkWell))
        .first;
    await tester.tap(firstProduct);
    await tester.pumpAndSettle();

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Current order'), findsOneWidget);
    expect(find.text('1 item'), findsOneWidget);

    tester.view.physicalSize = const Size(640, 440);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Order (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Current order'), findsOneWidget);
    expect(find.text('Demo order').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Clear order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('1 item'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
