import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityScope, LiquidGlassWidgets;
import 'package:mornye_neo/controllers/mornye_neo_glass_warmup.dart';
import 'package:mornye_neo/providers/runtime_profile_provider.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';

/// Starts the one-time preparation when the full glass theme is enabled,
/// including switching to Mornye Neo or enabling blur after the app has started.
class MornyeNeoGlassPreparation extends ConsumerWidget {
  const MornyeNeoGlassPreparation({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contrastBlocked = ref.watch(
      mornyeGlassContrastBlockedProvider(MediaQuery.highContrastOf(context)),
    );
    if (!MornyeNeoGlassWarmup.isReady &&
        context.isMornye &&
        ref.watch(mornyeGlassLevelProvider) == MornyeNeoGlassLevel.liquid &&
        MornyeNeoTheme.glassClarityOf(context) > 0.2 &&
        !contrastBlocked) {
      final view = View.maybeOf(context);
      if (view != null) unawaited(MornyeNeoGlassWarmup.prepare(view));
    }
    // The glass package follows the app's theme rather than the system's,
    // and the app's own rule for when contrast turns glass off.
    return LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: GlassAccessibilityScope(
        reduceMotion: MornyeNeoTheme.glassReduceMotionOf(context),
        reduceTransparency: contrastBlocked,
        child: child,
      ),
    );
  }
}
