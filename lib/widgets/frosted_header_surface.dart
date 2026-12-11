import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye_neo/providers/runtime_profile_provider.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/utils/desktop_platform.dart';

/// The translucent fill every phone header shares with the bottom navigation
/// bar: the page's color at the navigation tint over the same 10-point blur.
///
/// Headers hosted outside the app's provider scope fall back to no blur.
class FrostedHeaderSurface extends StatelessWidget {
  const FrostedHeaderSurface({
    super.key,
    required this.child,
    this.color,
    this.mornyeOpacity,
    this.materialOpacity = 0.72,
  });

  /// The color behind the frost; the theme's surface by default.
  final Color? color;

  /// The Mornye Neo tint; the navigation opacity by default.
  final double? mornyeOpacity;

  /// The Material phone's fill, as the bottom bar uses.
  final double materialOpacity;

  final Widget child;

  static final _blur = ImageFilter.blur(sigmaX: 10, sigmaY: 10);

  @override
  Widget build(BuildContext context) {
    final mornye = context.isMornye;
    try {
      ProviderScope.containerOf(context, listen: false);
    } on StateError {
      return _surface(context, mornye, false);
    }
    return Consumer(
      builder: (context, ref, _) => _surface(
        context,
        mornye,
        ref.watch(
          mornye ? mornyeBlurEnabledProvider : backdropBlurEnabledProvider,
        ),
      ),
    );
  }

  Widget _surface(BuildContext context, bool mornye, bool blurEnabled) {
    final base = color ?? Theme.of(context).colorScheme.surface;
    // A computer keeps its solid chrome; frost is a phone surface.
    if (isDesktopPlatform) return ColoredBox(color: base, child: child);
    final tint = mornye
        ? mornyeOpacity ?? MornyeNeoTheme.navigationOpacity(context)
        : materialOpacity;
    // A Mornye Neo bar without backdrop blur is flat; a Material bar keeps its
    // resting tint, as the shell's bottom bar does.
    final fill = ColoredBox(
      color: base.withValues(
        alpha: blurEnabled
            ? tint
            : mornye
            ? 1
            : tint,
      ),
      child: child,
    );
    if (!blurEnabled) return fill;
    return ClipRect(
      child: BackdropFilter(
        filter: _blur,
        blendMode: BlendMode.src,
        child: fill,
      ),
    );
  }
}

/// Frosts a collapsing header's flexible space once it has docked under its
/// toolbar, so a page only reads as glass where its content actually scrolls
/// beneath it.
class DockedHeaderFrost extends StatelessWidget {
  const DockedHeaderFrost({super.key, required this.child, this.color});

  final Widget child;
  final Color? color;

  /// How much taller than the toolbar the flexible space may be before the
  /// artwork has fully given way to the frost. Crossfading avoids a visible
  /// jump at the moment the bar docks.
  static const double _fadeExtent = 40;

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final dockedHeight = kToolbarHeight + MediaQuery.paddingOf(context).top;
        // 1 while the expanded artwork fills the bar, 0 once it has docked.
        final artwork = ((constraints.maxHeight - dockedHeight) / _fadeExtent)
            .clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            // Keep the artwork in the tree while it fades, so docking does
            // not dispose the header's image and blur state.
            Opacity(opacity: artwork, child: child),
            if (artwork < 1)
              IgnorePointer(
                child: Opacity(
                  opacity: 1 - artwork,
                  child: FrostedHeaderSurface(
                    color: color,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
