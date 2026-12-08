import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye_neo/l10n/l10n.dart';
import 'package:mornye_neo/screens/settings/donate_page.dart';
import 'package:mornye_neo/services/app_remote_config_service.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/utils/desktop_platform.dart';
import 'package:mornye_neo/widgets/app_content_card.dart';
import 'package:mornye_neo/widgets/settings_form.dart';

/// Test donation methods: no cache, no network.
final _donate = DonateConfig.fromJson({
  'enabled': true,
  'title': 'Support Mornye Neo',
  'methods': [
    {
      'id': 'ko-fi',
      'title': 'Ko-fi',
      'subtitle': 'ko-fi.com/example',
      'url': 'https://ko-fi.com/example',
      'icon': 'kofi',
    },
    {
      'id': 'usdt-trc20',
      'title': 'USDT (TRC20)',
      'subtitle': 'TExampleWallet',
      'wallet_address': 'TExampleWallet',
    },
  ],
});

class _OfflineConfig extends AppRemoteConfigService {
  @override
  Future<RemoteConfigSnapshot?> readCachedConfig() async => null;

  @override
  Future<RemoteConfigSnapshot?> fetchConfigSnapshot({String? locale}) async =>
      RemoteConfigSnapshot(
        config: AppRemoteConfig(donate: _donate),
        rawJson: 'test-config',
        changed: false,
      );
}

void main() {
  const browser = MethodChannel('plugins.flutter.io/url_launcher');
  final l10n = lookupAppLocalizations(const Locale('en'));

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(browser, null),
  );

  testWidgets('a link that cannot open says so', (tester) async {
    final opened = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(browser, (call) async {
          if (call.method == 'canLaunch') return false;
          opened.add(call.method);
          return false;
        });
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DonatePage(remoteConfigService: _OfflineConfig()),
      ),
    );
    await tester.pump();

    final method = _donate.methods.firstWhere(
      (method) => !method.isWallet && (method.url ?? '').isNotEmpty,
    );
    final row = find.text(method.title);
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(opened, isNotEmpty);
    expect(find.text(l10n.announcementUnableToOpenLink), findsOneWidget);
  });

  testWidgets('a copied address says so in the app language', (tester) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('id'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DonatePage(remoteConfigService: _OfflineConfig()),
      ),
    );
    await tester.pump();

    final method = _donate.methods.firstWhere(
      (method) => method.isWallet,
    );
    final row = find.text(method.title);
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(copied, [method.walletAddress]);
    expect(
      find.text(
        lookupAppLocalizations(
          const Locale('id'),
        ).donateAddressCopied(method.title),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the desktop form lists the methods as link rows', (
    tester,
  ) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    debugDesktopPlatformOverride = true;
    addTearDown(() => debugDesktopPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MornyeNeoTheme.build(Brightness.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MornyeNeoSettingsForm(
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) =>
                      DonatePage(remoteConfigService: _OfflineConfig()),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final methods = _donate.methods;
    expect(find.byType(SettingsFormLinkRow), findsNWidgets(methods.length));
    expect(find.byType(AppContentCard), findsNothing);

    final wallet = methods.firstWhere((method) => method.isWallet);
    await tester.tap(find.text(wallet.title));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(copied, [wallet.walletAddress]);
  });
}
