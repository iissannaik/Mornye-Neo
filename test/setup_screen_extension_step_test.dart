import 'package:material_3_expressive/material_3_expressive.dart'
    show M3EExtendedFab;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mornye_neo/l10n/l10n.dart';
import 'package:mornye_neo/models/settings.dart';
import 'package:mornye_neo/providers/extension_provider.dart';
import 'package:mornye_neo/providers/repo_provider.dart';
import 'package:mornye_neo/providers/settings_provider.dart';
import 'package:mornye_neo/screens/setup_screen.dart';

class _Settings extends SettingsNotifier {
  @override
  AppSettings build() => const AppSettings();

  @override
  Future<void> ensureLoaded() async {}
}

/// Reports one download provider in the built-in repository and records the
/// installs setup asks for.
class _Repo extends RepoNotifier {
  _Repo({required this.succeeds});

  final bool succeeds;
  final installs = <String>[];

  @override
  RepoState build() => const RepoState(
    isInitialized: true,
    registryUrls: ['https://example.com/registry.json'],
    extensions: [
      RepoExtension(
        id: 'deezer',
        name: 'deezer',
        displayName: 'Deezer',
        version: '1.0.0',
        description: 'Deezer downloads',
        category: RepoCategory.download,
        updatedAt: '',
      ),
      RepoExtension(
        id: 'lyrics-plus',
        name: 'lyrics-plus',
        displayName: 'Lyrics Plus',
        version: '1.0.0',
        description: 'Lyrics',
        category: RepoCategory.lyrics,
        updatedAt: '',
      ),
    ],
  );

  @override
  Future<void> initializeToDefaultPaths() async {}

  @override
  Future<bool> installExtensionToDefaultPaths(
    String extensionId, {
    String? registryUrl,
  }) async {
    installs.add(extensionId);
    if (!succeeds) return false;
    (ref.read(extensionProvider.notifier) as _Extensions).markInstalled(
      extensionId,
    );
    return true;
  }
}

class _Extensions extends ExtensionNotifier {
  @override
  ExtensionState build() => const ExtensionState(isInitialized: true);

  void markInstalled(String id) {
    state = state.copyWith(
      extensions: [
        Extension(
          id: id,
          name: id,
          displayName: 'Deezer',
          version: '1.0.0',
          description: '',
          enabled: true,
          status: 'loaded',
          hasDownloadProvider: true,
        ),
      ],
    );
  }

  @override
  Future<bool> removeExtension(String extensionId) async {
    state = state.copyWith(
      extensions: [
        for (final extension in state.extensions)
          if (extension.id != extensionId) extension,
      ],
    );
    return true;
  }

  @override
  Future<void> setExtensionEnabled(String extensionId, bool enabled) async {
    state = state.copyWith(
      extensions: [
        for (final extension in state.extensions)
          extension.id == extensionId
              ? extension.copyWith(enabled: enabled)
              : extension,
      ],
    );
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'setup_progress_v1':
          '{"step":4,"directory":"/storage/music","treeUri":""}',
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => call.method == 'checkPermissionStatus'
          ? PermissionStatus.granted.index
          : null,
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      null,
    );
  });

  Future<_Repo> pumpSetup(
    WidgetTester tester, {
    required bool installSucceeds,
  }) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _Repo(succeeds: installSucceeds);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_Settings.new),
          repoProvider.overrideWith(() => repo),
          extensionProvider.overrideWith(_Extensions.new),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SetupScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  M3EExtendedFab finishButton(WidgetTester tester) =>
      tester.widget(find.byType(M3EExtendedFab));

  testWidgets('setup installs the chosen download provider, and can undo it', (
    tester,
  ) async {
    final repo = await pumpSetup(tester, installSucceeds: true);

    expect(find.text('Download extensions'), findsOneWidget);
    // Nothing is installed until the person picks one.
    expect(repo.installs, isEmpty);
    expect(finishButton(tester).onPressed, isNull);

    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(repo.installs, ['deezer']);
    expect(find.text('Installed'), findsOneWidget);
    expect(finishButton(tester).onPressed, isNotNull);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    expect(finishButton(tester).onPressed, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a failed install offers continuing without downloading', (
    tester,
  ) async {
    await pumpSetup(tester, installSucceeds: false);

    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();

    expect(find.text('Continue without downloading'), findsOneWidget);
    expect(finishButton(tester).onPressed, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
