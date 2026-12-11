import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye_neo/screens/home_tab.dart';

import 'support/search_results_fixture.dart';

/// What the Search tab paints, as text: every painting box with its global
/// rect and paint attributes, in paint order. Layout-only wrappers are left
/// out, so moving code between widgets keeps the fingerprint while any
/// change to the pixels changes it.
String _paintFingerprint(WidgetTester tester) {
  final lines = <String>[];
  String rect(RenderBox box) {
    final r = box.localToGlobal(Offset.zero) & box.size;
    return '${r.left.toStringAsFixed(1)},${r.top.toStringAsFixed(1)} '
        '${r.width.toStringAsFixed(1)}x${r.height.toStringAsFixed(1)}';
  }

  void visit(RenderObject object) {
    if (object is RenderBox && object.hasSize) {
      final description = switch (object) {
        RenderParagraph() =>
          'text ${object.text.toStringDeep(minLevel: DiagnosticLevel.info)}',
        RenderDecoratedBox() => 'box ${object.decoration}',
        RenderPhysicalShape() =>
          'shape ${object.color} ${object.elevation} ${object.clipper}',
        RenderPhysicalModel() =>
          'model ${object.color} ${object.elevation} ${object.borderRadius}',
        RenderClipRRect() => 'clip ${object.borderRadius}',
        RenderClipPath() => 'path ${object.clipper}',
        RenderClipOval() => 'oval',
        RenderImage() => 'image',
        RenderOpacity() => 'opacity ${object.opacity}',
        RenderCustomPaint() =>
          'paint ${object.painter?.runtimeType} '
              '${object.foregroundPainter?.runtimeType}',
        _ => null,
      };
      if (description != null) lines.add('${rect(object)} $description');
    }
    object.visitChildren(visit);
  }

  visit(tester.renderObject(find.byType(HomeTab)));
  return lines.join('\n');
}

/// SHA-1 of each fingerprint, recorded on the base layout (commit 44cbb57b)
/// before search results gained cover grids and shelves on wide screens, with
/// the Material values re-recorded when sort and view became a grouped
/// toolbar, the Material desktop value when Home took M3's 24dp window
/// margin, the Mornye Neo values when blue became the default accent, and all
/// values after Search became its own tab and Mornye Neo search rows and filter
/// chips dropped content-layer Liquid Glass. Re-recorded when a short window
/// kept its title in the toolbar (landscape phones), Mornye Neo tab titles moved
/// under the status bar and the desktop search bar cleared the title bar.
/// The Mornye Neo phone and tablet values were re-recorded for the reference
/// phone's 20pt margin, 44pt search field and higher tab title, and the
/// landscape phone again when the Mornye Neo header became frosted like the
/// bottom bar. The Material phone and tablet values were re-recorded when
/// their header took the bottom bar's 72% frost.
/// A narrow layout must paint exactly these.
/// A deliberate change to
/// the phone rows records new values; the failure prints the fingerprint.
const _baseFingerprints = {
  'phone Material': 'a81d54e522a1b1435832daebf13780b8c2de9ae8',
  'phone Mornye Neo': 'f008b65658f6c8a0217ef44b3ecde1aac5af19e3',
  'landscape phone Material': '9911fd7619b96f9d4120074682c434d20e1ee80f',
  'landscape phone Mornye Neo': '0e238ed34d0a1b5818d7141d444c163cd5d72f01',
  'portrait tablet Material': '65eb0b4a410edb663c5789a073124facefbc97bb',
  'portrait tablet Mornye Neo': '1573b5896276ff17d9ee137dbb2e506b6f68c654',
  'narrow desktop window Material': 'f0a8223ed5ec3afc7945c27c9336383c64941d5f',
  'narrow desktop window Mornye Neo':
      '764bd961216ec85c91eff303011cebe8a65b6bea',
};

void main() {
  for (final (name, size, desktop) in [
    ('phone', const Size(430, 1400), false),
    ('landscape phone', const Size(932, 430), false),
    ('portrait tablet', const Size(800, 1280), false),
    ('narrow desktop window', const Size(820, 1400), true),
  ]) {
    for (final mornye in [false, true]) {
      final key = '$name ${mornye ? 'Mornye Neo' : 'Material'}';
      testWidgets('Search results on a $key paint the base layout', (
        tester,
      ) async {
        await pumpSearchFixture(
          tester,
          size: size,
          mornye: mornye,
          desktop: desktop,
        );
        expect(find.text('Found artist 0'), findsOneWidget);
        // A Mornye Neo computer sets collections as flat rows in columns.
        expect(
          find.byType(SliverGrid),
          desktop && mornye ? findsWidgets : findsNothing,
        );

        final fingerprint = _paintFingerprint(tester);
        final hash = sha1.convert(utf8.encode(fingerprint)).toString();
        final expected = _baseFingerprints[key];
        if (hash != expected) debugPrint('$key: $hash\n$fingerprint');
        expect(hash, expected);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
