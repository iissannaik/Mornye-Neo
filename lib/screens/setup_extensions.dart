part of 'setup_screen.dart';

/// The download-provider page of the first-run wizard.
///
/// It loads the built-in repository and installs a recommended provider by
/// itself, so setup ends with something that can download music. The person
/// can install more from the list, or continue without one when the
/// repository cannot be reached.
class _SetupExtensionInstall extends ConsumerStatefulWidget {
  const _SetupExtensionInstall({required this.active, this.onContinueWithout});

  /// True while this is the step on screen. The page keeps its state in the
  /// wizard's [PageView], so loading waits until the person gets here.
  final bool active;

  final VoidCallback? onContinueWithout;

  @override
  ConsumerState<_SetupExtensionInstall> createState() =>
      _SetupExtensionInstallState();
}

class _SetupExtensionInstallState
    extends ConsumerState<_SetupExtensionInstall> {
  /// A broadly available provider, preferred over registry order.
  static const _preferredExtensionId = 'ytmusic-spotiflac';

  bool _started = false;
  bool _loading = false;
  bool _loadFailed = false;
  bool _autoInstallStarted = false;
  String? _installingId;
  String? _failedInstallId;
  String? _failedInstallName;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  @override
  void didUpdateWidget(covariant _SetupExtensionInstall oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  Future<void> _start() async {
    if (!mounted || !widget.active || _started) return;
    _started = true;
    await _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
      _failedInstallId = null;
      _failedInstallName = null;
    });
    try {
      // A hung native or network call must not hold setup on this step: the
      // page offers Retry and a way to continue without a provider.
      await ref
          .read(repoProvider.notifier)
          .initializeToDefaultPaths()
          .timeout(const Duration(seconds: 30));
      if (!mounted) return;
      final repo = ref.read(repoProvider);
      if (!repo.isInitialized) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
        return;
      }
      setState(() => _loading = false);
      await _autoInstallIfNeeded();
    } catch (e) {
      _log.w('Setup could not load the extension repository: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  List<RepoExtension> _downloadProviders(RepoState repo) {
    final entries = repo.extensions
        .where(
          (extension) =>
              extension.category == RepoCategory.download &&
              !extension.requiresNewerApp &&
              !extension.sourceMissing,
        )
        .toList();
    entries.sort((a, b) {
      if (a.id == _preferredExtensionId) return -1;
      if (b.id == _preferredExtensionId) return 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return entries;
  }

  Future<void> _autoInstallIfNeeded() async {
    if (_autoInstallStarted) return;
    final extensions = ref.read(extensionProvider).extensions;
    if (extensions.any((e) => e.enabled && e.hasDownloadProvider)) return;

    // A restored install may already have the provider switched off. Turn it
    // on instead of downloading the same package again.
    final installed = extensions
        .where((extension) => extension.hasDownloadProvider)
        .firstOrNull;
    if (installed != null) {
      _autoInstallStarted = true;
      await _enableProvider(installed.id, installed.displayName);
      return;
    }

    final entries = _downloadProviders(ref.read(repoProvider));
    if (entries.isEmpty) return;
    _autoInstallStarted = true;
    await _install(entries.first);
  }

  Future<void> _install(RepoExtension extension) async {
    if (_installingId != null) return;
    setState(() {
      _installingId = extension.id;
      _failedInstallId = null;
      _failedInstallName = null;
    });
    final installed = await ref
        .read(repoProvider.notifier)
        .installExtensionToDefaultPaths(extension.id);
    if (!mounted) return;
    if (installed && ref.read(settingsProvider).defaultService.trim().isEmpty) {
      ref.read(settingsProvider.notifier).setDefaultService(extension.id);
    }
    setState(() {
      _installingId = null;
      if (!installed) {
        _failedInstallId = extension.id;
        _failedInstallName = extension.displayName;
      }
    });
  }

  Future<void> _enableProvider(String id, String name) async {
    if (_installingId != null) return;
    setState(() {
      _installingId = id;
      _failedInstallId = null;
      _failedInstallName = null;
    });
    try {
      await ref.read(extensionProvider.notifier).setExtensionEnabled(id, true);
    } catch (e) {
      _log.w('Setup could not enable extension $id: $e');
    }
    if (!mounted) return;
    final enabled = ref
        .read(extensionProvider)
        .extensions
        .any(
          (extension) =>
              extension.id == id &&
              extension.enabled &&
              extension.hasDownloadProvider,
        );
    setState(() {
      _installingId = null;
      if (!enabled) {
        _failedInstallId = id;
        _failedInstallName = name;
      }
    });
  }

  Future<void> _retry() async {
    if (_installingId != null) return;
    final failedId = _failedInstallId;
    if (failedId != null) {
      // A failure can come after the package landed: enable it instead of
      // downloading it again.
      final installed = ref
          .read(extensionProvider)
          .extensions
          .where((extension) => extension.id == failedId)
          .firstOrNull;
      if (installed != null) {
        await _enableProvider(installed.id, installed.displayName);
        return;
      }
      final entry = _downloadProviders(
        ref.read(repoProvider),
      ).where((extension) => extension.id == failedId).firstOrNull;
      if (entry != null) {
        await _install(entry);
        return;
      }
    }
    _autoInstallStarted = false;
    await _loadCatalog();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final repo = ref.watch(repoProvider);
    final extensions = ref.watch(extensionProvider).extensions;
    final enabledIds = {
      for (final extension in extensions)
        if (extension.enabled && extension.hasDownloadProvider) extension.id,
    };
    final installedIds = {
      for (final extension in extensions)
        if (extension.hasDownloadProvider) extension.id,
    };
    final entries = _downloadProviders(repo);
    final hasProvider = enabledIds.isNotEmpty;
    final loading = _loading || (repo.isLoading && entries.isEmpty);
    final failed = _loadFailed || _failedInstallId != null;
    final canContinueWithout =
        widget.onContinueWithout != null &&
        !hasProvider &&
        !loading &&
        (failed || entries.isEmpty);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasProvider)
          _SuccessCard(
            text: context.l10n.setupExtensionReady,
            colorScheme: colorScheme,
          ),
        if (!hasProvider && loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppLoadingIndicator(),
                const SizedBox(height: 12),
                Text(
                  context.l10n.setupExtensionLoading,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          )
        else if (!hasProvider && entries.isEmpty)
          _buildFailure(context, colorScheme, failed),
        // Near the top, so a long list never hides the way out.
        if (canContinueWithout)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Center(
              child: TextButton(
                onPressed: widget.onContinueWithout,
                child: Text(context.l10n.setupExtensionContinueWithout),
              ),
            ),
          ),
        if (entries.isNotEmpty) ...[
          if (!hasProvider && failed) ...[
            Text(
              _failedInstallName == null
                  ? context.l10n.setupExtensionLoadFailed
                  : context.l10n.setupExtensionInstallFailed(
                      _failedInstallName!,
                    ),
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colorScheme.error),
            ),
            const SizedBox(height: 8),
            Center(
              child: ExpressiveButton(
                text: true,
                onPressed: _installingId == null ? _retry : null,
                child: Text(context.l10n.dialogRetry),
              ),
            ),
            const SizedBox(height: 8),
          ],
          AppContentCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, extension) in entries.indexed)
                  ExtensionRow(
                    avatar: ExtensionAvatar(
                      fallbackIcon: Icons.download,
                      imageUrl: extension.iconUrl,
                    ),
                    title: Text(extension.displayName),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (extension.id == _preferredExtensionId)
                          Text(
                            context.l10n.setupExtensionRecommended,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        Text(
                          extension.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                    showDivider: index < entries.length - 1,
                    trailingWidth: 120,
                    trailing: _buildTrailing(
                      context,
                      extension,
                      enabled: enabledIds.contains(extension.id),
                      installed:
                          installedIds.contains(extension.id) ||
                          extension.isInstalled,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFailure(
    BuildContext context,
    ColorScheme colorScheme,
    bool failed,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          failed
              ? context.l10n.setupExtensionLoadFailed
              : context.l10n.setupExtensionEmpty,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        ExpressiveButton(
          tonal: true,
          onPressed: _loading ? null : _retry,
          icon: const Icon(Icons.refresh),
          child: Text(context.l10n.dialogRetry),
        ),
      ],
    );
  }

  Widget _buildTrailing(
    BuildContext context,
    RepoExtension extension, {
    required bool enabled,
    required bool installed,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    if (enabled) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle, size: 18, color: colorScheme.primary),
          const SizedBox(width: 6),
          Text(context.l10n.storeInstalled),
        ],
      );
    }
    if (_installingId == extension.id) {
      return const SizedBox.square(
        dimension: 22,
        child: AppLoadingIndicator(size: 18),
      );
    }
    return FilledButton.tonal(
      onPressed: _installingId != null
          ? null
          : () => installed
                ? _enableProvider(extension.id, extension.displayName)
                : _install(extension),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
      child: Text(
        installed
            ? context.l10n.setupExtensionEnable
            : context.l10n.storeInstall,
      ),
    );
  }
}
