import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/main.dart';

void main() {
  testWidgets(
    'keyboard scanner adds one unit per exact scan and caps at branch stock',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1550, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: PosShell()));
      final field = find.widgetWithText(TextField, 'Бараа хайх…');
      Future<void> scan(String text) async {
        await tester.enterText(field, text);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await scan('0010001001');
      expect(find.textContaining('Баркод олдсонгүй:'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await scan('10001001');
      }
      expect(find.text('4 ш'), findsOneWidget);
      await scan('10001001');
      expect(find.text('4 ш'), findsOneWidget);
    },
  );
}
