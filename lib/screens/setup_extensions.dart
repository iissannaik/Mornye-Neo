part of 'setup_screen.dart';

/// The download-provider page of the first-run wizard.
///
/// It loads the built-in repository and lists its download providers. One has
/// to be installed and enabled before setup finishes, so the app can download
/// music right away. When the repository cannot be reached, the person can
/// still continue without one and install it later from the Repo tab.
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
  bool _started = false;
  bool _loading = false;
  bool _loadFailed = false;

  /// The extension whose install, enable or undo is in flight.
  String? _busyId;
  String? _failedId;
  String? _failedName;

  /// The last extension this page installed or enabled, so it can be undone.
  String? _undoId;
  bool _undoWasEnable = false;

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
      _failedId = null;
      _failedName = null;
    });
    try {
      // A hung native or network call must not hold setup on this step: the
      // page offers Retry and a way to continue without a provider.
      await ref
          .read(repoProvider.notifier)
          .initializeToDefaultPaths()
          .timeout(const Duration(seconds: 30));
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = !ref.read(repoProvider).isInitialized;
      });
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
    entries.sort(
      (a, b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );
    return entries;
  }

  Future<void> _install(RepoExtension extension) async {
    if (_busyId != null) return;
    setState(() {
      _busyId = extension.id;
      _failedId = null;
      _failedName = null;
    });
    final installed = await ref
        .read(repoProvider.notifier)
        .installExtensionToDefaultPaths(extension.id);
    if (!mounted) return;
    if (installed) {
      if (ref.read(settingsProvider).defaultService.trim().isEmpty) {
        ref.read(settingsProvider.notifier).setDefaultService(extension.id);
      }
      _undoId = extension.id;
      _undoWasEnable = false;
    }
    setState(() {
      _busyId = null;
      if (!installed) {
        _failedId = extension.id;
        _failedName = extension.displayName;
      }
    });
  }

  Future<void> _enableProvider(String id, String name) async {
    if (_busyId != null) return;
    setState(() {
      _busyId = id;
      _failedId = null;
      _failedName = null;
    });
    var enabled = false;
    try {
      await ref.read(extensionProvider.notifier).setExtensionEnabled(id, true);
      enabled = true;
    } catch (e) {
      _log.w('Setup could not enable extension $id: $e');
    }
    if (!mounted) return;
    if (enabled) {
      _undoId = id;
      _undoWasEnable = true;
    }
    setState(() {
      _busyId = null;
      if (!enabled) {
        _failedId = id;
        _failedName = name;
      }
    });
  }

  /// Takes back what this page did last: uninstalls an extension it installed,
  /// or disables one it only turned on.
  Future<void> _undo() async {
    final id = _undoId;
    if (id == null || _busyId != null) return;
    setState(() => _busyId = id);
    var undone = false;
    if (_undoWasEnable) {
      try {
        await ref
            .read(extensionProvider.notifier)
            .setExtensionEnabled(id, false);
        undone = true;
      } catch (e) {
        _log.w('Setup could not disable extension $id: $e');
      }
    } else {
      undone = await ref.read(extensionProvider.notifier).removeExtension(id);
    }
    if (!mounted) return;
    if (undone) {
      if (ref.read(settingsProvider).defaultService == id) {
        ref.read(settingsProvider.notifier).setDefaultService('');
      }
      _undoId = null;
    }
    setState(() => _busyId = null);
  }

  Future<void> _retry() async {
    if (_busyId != null) return;
    final failedId = _failedId;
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
    final failed = _loadFailed || _failedId != null;
    final canContinueWithout =
        widget.onContinueWithout != null &&
        !hasProvider &&
        !loading &&
        (failed || entries.isEmpty);
    final undoId = _undoId;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasProvider)
          _SuccessCard(
            text: context.l10n.setupExtensionReady,
            colorScheme: colorScheme,
            action: undoId != null && enabledIds.contains(undoId)
                ? TextButton(
                    onPressed: _busyId == null ? _undo : null,
                    child: Text(context.l10n.setupExtensionUndo),
                  )
                : null,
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
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8, left: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10n.setupExtensionProviders,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${entries.length}',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (!hasProvider && failed) ...[
            Text(
              _failedName == null
                  ? context.l10n.setupExtensionLoadFailed
                  : context.l10n.setupExtensionInstallFailed(_failedName!),
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colorScheme.error),
            ),
            const SizedBox(height: 8),
            Center(
              child: ExpressiveButton(
                text: true,
                onPressed: _busyId == null ? _retry : null,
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
                    subtitle: Text(
                      extension.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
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
        Icon(Icons.cloud_off, size: 40, color: colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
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
    if (_busyId == extension.id) {
      return const SizedBox.square(
        dimension: 22,
        child: AppLoadingIndicator(size: 18),
      );
    }
    return FilledButton.tonal(
      onPressed: _busyId != null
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
