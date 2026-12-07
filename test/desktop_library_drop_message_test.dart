import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye_neo/l10n/app_localizations.dart';
import 'package:mornye_neo/theme/app_theme.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/utils/desktop_platform.dart';
import 'package:mornye_neo/widgets/app_snack_bar.dart';
import 'package:mornye_neo/widgets/desktop/library_drop_target.dart';
import 'package:mornye_neo/widgets/mornye_neo_chrome.dart';

void main() {
  setUp(() => debugDesktopPlatformOverride = true);
  tearDown(() => debugDesktopPlatformOverride = null);

  for (final mornye in [false, true]) {
    testWidgets('a drop with no music says so in the style '
        '(Mornye Neo: $mornye)', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: mornye
                ? MornyeNeoTheme.build(Brightness.light)
                : AppTheme.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => AppScaffoldMessenger(
              child: DesktopLibraryDropTarget(child: child!),
            ),
            home: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      );
      final target = tester.widget<DropTarget>(find.byType(DropTarget));
      await tester.runAsync(() async {
        target.onDragDone!(
          DropDoneDetails(
            files: [DropItemFile('/missing-folder/notes.txt')],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      final message = find.text(
        'Drop music files or folders to add them to your library',
      );
      expect(message, findsOneWidget);
      expect(
        find.ancestor(of: message, matching: find.byType(MornyeNeoGlassPanel)),
        mornye ? findsOneWidget : findsNothing,
      );
    });
  }
}
