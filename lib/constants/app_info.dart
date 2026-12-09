import 'package:flutter/foundation.dart';

class AppInfo {
  static const String version = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '5.5.1.1',
  );
  static const String buildNumber = String.fromEnvironment(
    'APP_BUILD_NUMBER',
    defaultValue: '183',
  );

  static const String gitCommit = String.fromEnvironment('GIT_COMMIT');
  static String get shortGitCommit =>
      gitCommit.length > 8 ? gitCommit.substring(0, 8) : gitCommit;

  /// The version shown to people; debug builds stay internal.
  static String get displayVersion => versionLabel();

  @visibleForTesting
  static String versionLabel({bool debug = kDebugMode}) =>
      debug ? 'Internal' : version;

  static const String appName = 'Mornye Neo';
  static const String license = 'LGPL-3.0-only';
  static const String copyright = '© 2026 Issan Naik';

  static const String mobileAuthor = 'Issan Naik';
  static const String mobileAuthorGithub = 'iissannaik';

  static const String githubRepo = 'iissannaik/Mornye-Neo';
  static const String githubUrl = 'https://github.com/$githubRepo';

  /// The official extension repository the store opens with on a fresh
  /// install.
  static const String extensionRepo = 'mornyeapp/Mornye-Extension';
  static const String extensionRegistryUrl =
      'https://raw.githubusercontent.com/$extensionRepo/main/registry.json';

  /// Desktop packages are published here; the source stays in [githubRepo].
  static const String desktopGithubRepo = 'iissannaik/Mornye-Neo';
  // The server keeps the endpoint name from before the rename.
  static const String remoteConfigApiUrl =
      'https://api.zarz.moe/v1/spotiflac-mobile/config';

  static const String kofiUrl = '';
  static const String githubSponsorsUrl = 'https://github.com/iissannaik';
}
