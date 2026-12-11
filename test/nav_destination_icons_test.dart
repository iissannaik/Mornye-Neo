import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye_neo/theme/app_theme.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/widgets/nav_destination_icons.dart';

void main() {
  Future<void> pumpIcon(
    WidgetTester tester, {
    bool mornye = false,
    bool reduced = false,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: mornye ? MornyeNeoTheme.build(Brightness.light) : AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: const Center(child: BouncingIcon(child: Icon(Icons.home))),
      ),
    ),
  );

  double scale(WidgetTester tester) => tester
      .widget<ScaleTransition>(
        find.descendant(
          of: find.byType(BouncingIcon),
          matching: find.byType(ScaleTransition),
        ),
      )
      .scale
      .value;

  testWidgets('Material springs the selected icon in past its size', (
    tester,
  ) async {
    await pumpIcon(tester);
    expect(scale(tester), closeTo(0.1, 0.001));
    var largest = 0.0;
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (scale(tester) > largest) largest = scale(tester);
    }
    // The expressive spatial spring overshoots by itself, then lands.
    expect(largest, greaterThan(1.01));
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
  });

  for (final mornye in [true, false]) {
    testWidgets(
      '${mornye ? 'Mornye Neo' : 'Reduced motion'} shows the selected icon at '
      'rest',
      (tester) async {
        await pumpIcon(tester, mornye: mornye, reduced: !mornye);
        expect(scale(tester), 1);
        expect(tester.binding.transientCallbackCount, 0);
      },
    );
  }

  testWidgets('a disabled ticker still shows selected icons at rest', (
    tester,
  ) async {
    // The player morph paints the bar under a disabled TickerMode. The
    // indicator starts selected there, so a selected icon frozen at its
    // entrance start would leave an empty active pill.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const TickerMode(
          enabled: false,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SlidingIcon(child: Icon(Icons.library_music)),
                BouncingIcon(child: Icon(Icons.home)),
              ],
            ),
          ),
        ),
      ),
    );
    final fade = tester.widget<FadeTransition>(
      find.descendant(
        of: find.byType(SlidingIcon),
        matching: find.byType(FadeTransition),
      ),
    );
    expect(fade.opacity.value, 1);
    final slide = tester.widget<SlideTransition>(
      find.descendant(
        of: find.byType(SlidingIcon),
        matching: find.byType(SlideTransition),
      ),
    );
    expect(slide.position.value, Offset.zero);
    expect(scale(tester), 1);
    expect(tester.binding.transientCallbackCount, 0);
  });
}
