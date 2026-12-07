import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mornye_neo/l10n/l10n.dart';
import 'package:mornye_neo/models/settings.dart';
import 'package:mornye_neo/providers/extension_provider.dart';
import 'package:mornye_neo/providers/settings_provider.dart';
import 'package:mornye_neo/screens/settings/lyrics_provider_priority_page.dart';
import 'package:mornye_neo/theme/app_theme.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/widgets/app_switch.dart';
import 'package:mornye_neo/widgets/mornye_neo_chrome.dart';
import 'package:mornye_neo/widgets/settings_form.dart';

class _Extensions extends ExtensionNotifier {
  @override
  ExtensionState build() => const ExtensionState();
}

void main() {
  for (final mornye in [false, true]) {
    testWidgets('built-in lyrics sources are not called extension providers '
        '(Mornye Neo: $mornye)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(430, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            extensionProvider.overrideWith(_Extensions.new),
          ],
          child: MaterialApp(
            theme: mornye
                ? MornyeNeoTheme.build(Brightness.dark)
                : AppTheme.light(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const LyricsProviderPriorityPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(LyricsProviderPriorityPage)),
      );

      expect(find.text(l10n.lyricsProviderExtensionDesc), findsNothing);
      expect(
        find.text(l10n.lyricsProviderLineSyncedDirectDesc),
        findsOneWidget,
      );
      expect(find.text(l10n.lyricsProviderPlainDirectDesc), findsOneWidget);
      expect(find.text(l10n.lyricsProviderBuiltInProxyDesc), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the last source stays on with the style\'s message '
        '(Mornye Neo: $mornye)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(430, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(
              const AppSettings(lyricsProviders: ['lrclib']),
            ),
            extensionProvider.overrideWith(_Extensions.new),
          ],
          child: MaterialApp(
            theme: mornye
                ? MornyeNeoTheme.build(Brightness.dark)
                : AppTheme.light(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const LyricsProviderPriorityPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(LyricsProviderPriorityPage)),
      );

      await tester.tap(find.byType(AppSwitch).first);
      await tester.pump();
      expect(find.text(l10n.lyricsProvidersAtLeastOne), findsOneWidget);
      // Mornye Neo shows its glass message, not a Material snack bar.
      expect(
        find.ancestor(
          of: find.text(l10n.lyricsProvidersAtLeastOne),
          matching: find.byType(MornyeNeoGlassPanel),
        ),
        mornye ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the desktop form lists sources as numbered checkboxes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1100, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialSettingsProvider.overrideWithValue(
            const AppSettings(lyricsProviders: ['lrclib', 'genius']),
          ),
          extensionProvider.overrideWith(_Extensions.new),
        ],
        child: MaterialApp(
          theme: MornyeNeoTheme.build(Brightness.dark),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const MornyeNeoSettingsForm(
            child: LyricsProviderPriorityPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppSwitch), findsNothing);
    expect(find.byType(SettingsFormCheckRow), findsWidgets);
    // The enabled sources are numbered in their order.
    expect(
      tester.getCenter(find.text('1')).dy,
      lessThan(tester.getCenter(find.text('2')).dy),
    );
    expect(find.byType(SettingsFormPushButton), findsNothing);

    await tester.tap(find.text('Kugou'));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.widgetWithText(SettingsFormPushButton, 'Save'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LyricsProviderPriorityPage)),
    );
    expect(container.read(settingsProvider).lyricsProviders, [
      'lrclib',
      'genius',
      'kugou',
    ]);
  });
}
