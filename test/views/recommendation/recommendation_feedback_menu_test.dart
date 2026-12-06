import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haka_comic/views/recommendation/personalized_recommendation.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('feedback text is visible in ${brightness.name} theme', (
      tester,
    ) async {
      final colors = ColorScheme.fromSeed(
        seedColor: Colors.purple,
        brightness: brightness,
      );
      bool? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: colors),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: Builder(
                builder: (context) {
                  Future<void> openMenu(Offset position) async {
                    selected = await showRecommendationFeedbackMenu(
                      context,
                      position,
                    );
                  }

                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onLongPressStart: (details) =>
                        openMenu(details.globalPosition),
                    onSecondaryTapUp: (details) =>
                        openMenu(details.globalPosition),
                    child: const Text('测试漫画'),
                  );
                },
              ),
            ),
          ),
        ),
      );

      final comic = find.text('测试漫画');
      if (brightness == Brightness.light) {
        await tester.longPress(comic);
      } else {
        final mouse = await tester.startGesture(
          tester.getCenter(comic),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await mouse.up();
      }
      await tester.pumpAndSettle();

      final action = find.text('不感兴趣').hitTestable();
      expect(action, findsOneWidget);
      expect(tester.widget<Text>(action).style?.color, colors.onSurface);
      expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(selected, isTrue);
    });
  }
}
