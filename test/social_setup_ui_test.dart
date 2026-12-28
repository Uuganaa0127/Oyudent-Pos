import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'messenger_inbox_test.dart' show InboxFixture;

void main() {
  testWidgets(
    'Setup describes download before starting and cancel preserves current inquiry and AI setting',
    (tester) async {
      Finder key(String suffix) => find.byKey(ValueKey('social-$suffix'));
      Future<void> press(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      final fixture = InboxFixture();
      await fixture.run(tester, () async {
        expect(key('setup'), findsOneWidget);
        await press(key('live'));
        await tester.enterText(key('input'), 'Unsent draft inquiry');
        await tester.pumpAndSettle();
        await press(key('setup'));
        expect(key('setup-dialog'), findsOneWidget);
        expect(key('setup-start'), findsOneWidget);
        expect(find.textContaining('Qwen3 1.7B'), findsOneWidget);
        expect(find.textContaining('1.4 ГБ'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await press(key('setup-cancel'));
        expect(key('setup-dialog'), findsNothing);
        expect(tester.widget<Switch>(key('ai-switch')).value, isFalse);
        expect(
          tester.widget<TextField>(key('input')).controller!.text,
          'Unsent draft inquiry',
        );
        expect(fixture.posts, isEmpty);
        expect(fixture.vault.saved, isEmpty);
      });
    },
  );
}
