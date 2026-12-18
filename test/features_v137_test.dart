import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangahub/ui/widgets.dart';

void main() {
  testWidgets('Pressable ينكمش عند الضغط ويرتد عند الإفلات', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Pressable(
              onTap: () => taps++,
              child: const GlassPill(
                active: true,
                padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                child: Text('متابعة'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(GlassPill), findsOneWidget);
    double scale() =>
        (find
                    .descendant(
                      of: find.byType(Pressable),
                      matching: find.byType(Transform),
                    )
                    .evaluate()
                    .first
                    .widget
                as Transform)
            .transform
            .storage[0];
    expect(scale(), 1.0);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('متابعة')),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scale(), lessThan(0.99)); // انكماش
    await gesture.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // ارتداد: يتجاوز الطبيعي أو في طريقه إليه بسرعة نابضية
    expect(scale(), greaterThan(0.95));
    await tester.pumpAndSettle();
    expect(scale(), closeTo(1.0, 0.01));
    expect(taps, 1);
  });

  testWidgets('تقليل الحركة: بلا انكماش ولا ارتداد', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Center(
              child: Pressable(
                onTap: () {},
                child: const GlassPill(child: Text('الكل')),
              ),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('الكل')),
    );
    await tester.pump(const Duration(milliseconds: 120));
    final scale =
        (find
                    .descendant(
                      of: find.byType(Pressable),
                      matching: find.byType(Transform),
                    )
                    .evaluate()
                    .first
                    .widget
                as Transform)
            .transform
            .storage[0];
    expect(scale, 1.0);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
