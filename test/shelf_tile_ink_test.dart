import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/utils/desktop_platform.dart';
import 'package:mornye_neo/widgets/shelf_tile_ink.dart';

Future<InkWell> _ink(WidgetTester tester, {required bool desktop}) async {
  debugDesktopPlatformOverride = desktop;
  addTearDown(() => debugDesktopPlatformOverride = null);
  await tester.pumpWidget(
    MaterialApp(
      theme: MornyeNeoTheme.build(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: ShelfTileInk(
            onTap: () {},
            onLongPress: () {},
            borderRadius: BorderRadius.circular(10),
            child: const SizedBox.square(dimension: 100),
          ),
        ),
      ),
    ),
  );
  return tester.widget<InkWell>(find.byType(InkWell));
}

void main() {
  testWidgets('a Mornye Neo computer shows nothing under a hover or a hold', (
    tester,
  ) async {
    final ink = await _ink(tester, desktop: true);
    expect(ink.hoverColor, Colors.transparent);
    expect(ink.highlightColor, Colors.transparent);
    expect(ink.splashFactory, NoSplash.splashFactory);
    // A hold opens on release, as a tap; menus stay on a right click.
    expect(ink.onLongPress, isNull);
    expect(ink.onTap, isNotNull);
  });

  testWidgets('a phone keeps its ink and its long press', (tester) async {
    final ink = await _ink(tester, desktop: false);
    expect(ink.hoverColor, isNull);
    expect(ink.splashFactory, isNull);
    expect(ink.onLongPress, isNotNull);
  });
}
