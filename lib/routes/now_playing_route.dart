import 'dart:async' show scheduleMicrotask;
import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart'
    show Simulation, SpringSimulation, Tolerance;
import 'package:flutter/services.dart' show PredictiveBackEvent;
import 'package:material_3_expressive/material_3_expressive.dart'
    show M3EMotion;
import 'package:mornye_neo/services/app_orientation.dart';
import 'package:mornye_neo/theme/app_motion.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';

/// Hero tag shared by the mini player artwork and the full player artwork so
/// the cover visually expands when the player opens.
const kNowPlayingArtworkHeroTag = 'now-playing-artwork';

/// The Material cover flight, in step with the player's surface: its Heroes
/// fly on the route's own time and the route says how far the surface is.
class PlayerCoverRectTween extends RectTween {
  PlayerCoverRectTween._(
    this._route, {
    required bool landing,
    Rect? measureBounds,
    super.begin,
    super.end,
  }) : _landing = landing,
       _measureBounds = measureBounds;

  final NowPlayingRoute _route;

  /// Onto the mini player, rather than out of it.
  final bool _landing;

  /// Surface bounds laid out on the frame [begin] was measured, so a live
  /// downward drag can unshift [begin] back to its unshifted resting rect.
  final Rect? _measureBounds;

  // A Tween skips lerp at either end; the route decides there too.
  @override
  Rect? transform(double t) => lerp(t);

  @override
  Rect? lerp(double t) => _landing
      ? _route._landingRect(begin, end, t, _measureBounds)
      : _route._openingRect(begin, end, t);
}

/// Slide-up / Oto-Music-style morph route for the full player. Supports live
/// 1:1 drag-to-dismiss morphing in both themes: the sheet, corners, background
/// blend, controls, and artwork follow the finger and settle on a spring from
/// the finger's release velocity.
class NowPlayingRoute extends PageRoute<void> with SteadyStartRoute<void> {
  NowPlayingRoute({
    required this.child,
    this.miniPlayerGeometry,
    this.morph,
    this.initialOpenProgress = 0,
    this.initialOpenVelocity = 0,
    this.initialPlaying = true,
    this.miniBlurEnabled = false,
    this.miniHeaderHeight,
    this.bottomNavOverlay,
    this.initialCoverTarget,
    this.materialFullBleedMorph = false,
    this.materialFullBleedBackdrop,
    this.materialFullBleedCover,
    this.materialFullBleedFadeStart = 0.58,
    this.materialFullBleedWholeCover = false,
    this.miniPlayerHeader,
    this.miniSurfaceColor,
    this.openingCover,
  }) : super(
         fullscreenDialog: true,
         settings: const RouteSettings(name: fullPlayerRouteName),
       );

  final Widget child;

  /// Read at dismissal so rotation and collapsing navigation cannot leave a
  /// stale destination from when the player was opened.
  final ({Rect surface, Rect artwork})? Function()? miniPlayerGeometry;

  /// The opening morph motion. A zero duration (reduced motion) opens and
  /// closes at once. Null keeps the slide up and, for Mornye Neo, the shrink
  /// on close.
  final AppMotionSpec? morph;

  /// Starting progress when handed off from an interactive upward drag on the
  /// mini player (0 opens normally from rest; > 0 continues on a spring from
  /// that linear progress without a jump).
  final double initialOpenProgress;

  /// Finger release velocity in controller units per second for an
  /// [initialOpenProgress] handoff.
  final double initialOpenVelocity;

  /// Whether playback was active when the route opened (used to look up and
  /// cache play vs pause artwork bounds separately).
  final bool initialPlaying;

  /// Whether the Material mini player uses backdrop blur at rest, so the
  /// morphing sheet starts at the exact same translucency (0.72 + blur) and
  /// fades to opaque smoothly.
  final bool miniBlurEnabled;

  /// Height of the mini-player row alone when [miniPlayerGeometry] reports the
  /// unified mini-player + bottom-nav glass chrome rect.
  final double? miniHeaderHeight;

  /// Transparent bottom-navigation icons rendered inside the unified morphing
  /// glass surface so only the icons glide out/in while the glass stays one
  /// seamless layer with zero border.
  final WidgetBuilder? bottomNavOverlay;

  /// Pre-measured resting cover rect (e.g. handed off from an upward drag
  /// preview) so Hero flights never jump before metadata finishes loading.
  final Rect? initialCoverTarget;

  /// Whether Material full-screen artwork is active and should morph inside
  /// the sheet behind the AppBar and controls instead of as a foreground Hero.
  final bool materialFullBleedMorph;

  /// Blurred full-screen artwork backdrop rendered behind [materialFullBleedCover]
  /// throughout the morph so the lower half blooms smoothly instead of turning
  /// flat black until the route settles.
  final WidgetBuilder? materialFullBleedBackdrop;

  /// Artwork widget rendered inside the sheet when [materialFullBleedMorph] is
  /// true.
  final WidgetBuilder? materialFullBleedCover;

  /// Bottom fade start fraction matching [MaterialPlayerBackdrop].
  final double materialFullBleedFadeStart;

  /// Whether full-screen artwork keeps a 1:1 square height (`wholeCover`).
  final bool materialFullBleedWholeCover;

  /// Returns whether the full player is currently showing the full-bleed cover
  /// (portrait player page, not lyrics).
  bool Function()? showsFullBleedArtwork;

  /// Collapsed mini player content (without artwork) that rides the morphing
  /// surface's top edge while fading out early on open and back in on close.
  final WidgetBuilder? miniPlayerHeader;

  /// Base surface color of the mini player, which the morphing sheet starts on
  /// before blending into the full player background past the midpoint.
  final Color? miniSurfaceColor;

  /// The Mornye Neo cover that rises out of the mini player's onto the page's
  /// own as the player grows.
  final WidgetBuilder? openingCover;

  /// Unscaled root of the player page inside the morph surface, so artwork
  /// bounds can be measured at full screen size on the very first open.
  final _pageRootKey = GlobalKey();

  /// RenderObject of the unscaled player page root.
  RenderObject? get pageRootRenderObject =>
      _pageRootKey.currentContext?.findRenderObject();

  /// Where [openingCover] lands, while it rises.
  Rect? _openCoverTo;

  /// The shadow under the Mornye Neo player's square cover, which the rising
  /// cover takes on as it goes.
  static const coverShadow = BoxShadow(
    color: Color(0x40000000),
    blurRadius: 28,
    offset: Offset(0, 16),
  );

  bool get _coverRises =>
      _openCoverTo != null &&
      _openFrom != null &&
      (_openLinear || controller?.status == AnimationStatus.forward) &&
      (controller?.value ?? 1) < 1;

  /// How far a full predictive back swipe shrinks the player toward the
  /// mini player before the person lets go.
  static const _backGesturePreview = 0.25;

  /// Oto Music choreography intervals (0 = mini player, 1 = full player):
  /// - Mini-player text/controls clear quickly by 0.22.
  /// - Bottom navigation bar slides out over 0.0 -> 0.35.
  /// - Full-player background crossfades over the mini surface from 0.44 -> 0.88.
  /// - Full-player controls fade in smoothly from 0.48 -> 0.92.
  static const _handoverEnd = 0.22;
  static const _bottomBarSlideEnd = 0.35;
  static const _surfaceColorBlendEnd = 0.42;
  static const _surfaceFadeStart = 0.36;
  static const _surfaceFadeSpan = 0.44;
  static const _contentFadeStart = 0.44;
  static const _contentFadeSpan = 0.44;
  static const _materialCornerRadius = 28.0;
  static const _morphScrim = 0.36;

  /// The furthest a drag on the mini player may open the player before it
  /// is let go (close enough to 1.0 that holding at the top fills the screen
  /// without a jump on release).
  static const maxHandoffProgress = 0.995;

  static final _morphBlurFilter = ImageFilter.blur(sigmaX: 10, sigmaY: 10);

  /// Target corner radius of the Material full-player artwork (20dp playing,
  /// 26dp paused, 0dp full-screen), interpolated smoothly by [coverShuttle].
  static double materialCoverRadius = 20.0;

  /// Smooth translucency ramp for the morphing sheet and bottom nav bar:
  /// starts at the exact resting 0.72 alpha when backdrop blur is enabled and
  /// eases to 1.0 in sync with [surfaceColorBlend].
  static double surfaceAlpha(double open, {required bool blurEnabled}) =>
      blurEnabled ? lerpDouble(0.72, 1.0, surfaceColorBlend(open))! : 1.0;

  /// Whether [context] is inside a live upward-drag preview that renders its
  /// own floating morphing cover (so the page hides its static artwork slot
  /// without clipping adjacent text).
  static bool hidesPreviewArtwork(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<NowPlayingPreviewScope>()
          ?.hideArtwork ??
      false;

  /// True only on frames where [NowPlayingRoute] is actively painting both the
  /// opaque morphing sheet and the in-sheet full-bleed cover.
  static bool hidesFullBleedBackdrop(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_NowPlayingMorphScope>()
          ?.inSheetFullBleed ??
      false;

  /// How much of the mini-player header shows at [open] (0 = mini, 1 = full).
  /// Quadratic falloff clears the text before the growing artwork reaches it.
  static double handoverBarOpacity(double open) {
    final linear = (1.0 - open / _handoverEnd).clamp(0.0, 1.0);
    return linear * linear;
  }

  /// Smoothly blends the mini player and bottom navigation bar surface tint
  /// into the full player surface over the opening 42% of the morph.
  static double surfaceColorBlend(double open) => Curves.easeInOut.transform(
    (open / _surfaceColorBlendEnd).clamp(0.0, 1.0),
  );

  /// How far the full-player background has blended over the mini-player
  /// surface at [open] (0 = mini surface, 1 = full player surface).
  static double fullSurfaceOpacity(double open) => Curves.easeInOut.transform(
    ((open - _surfaceFadeStart) / _surfaceFadeSpan).clamp(0.0, 1.0),
  );

  /// How much of the full-player controls show at [open].
  static double fullContentOpacity(double open) => Curves.easeInOut.transform(
    ((open - _contentFadeStart) / _contentFadeSpan).clamp(0.0, 1.0),
  );

  /// How far the bottom navigation bar has slid out of view at [open].
  static double bottomBarSlideFactor(double open) =>
      Curves.easeOut.transform((open / _bottomBarSlideEnd).clamp(0.0, 1.0));

  /// Background scrim alpha behind the morphing sheet at [open].
  static double morphScrimAlpha(double open) =>
      _morphScrim * open.clamp(0.0, 1.0);

  /// Smoothly blooms the full-screen blurred artwork backdrop across the
  /// morphing sheet early (8% -> 56%) so the lower half stays rich and
  /// colorful throughout upward drags, downward drags, and back gestures.
  static double fullBackdropOpacity(double open) =>
      Curves.easeInOut.transform(((open - 0.08) / 0.48).clamp(0.0, 1.0));

  /// Renders the single full-bleed Material album cover inside the morphing
  /// sheet (behind the AppBar and controls, clipped to the sheet's top
  /// corners). Width and height expand together on an ease-out curve over the
  /// first 82% so the artwork keeps balanced proportions, stays flush
  /// edge-to-edge on small downward pulls / back gestures, flattens its
  /// corners 12 -> 0, and melts smoothly into the blurred backdrop below.
  static Widget buildFullBleedMorphCover({
    required Rect bounds,
    required double miniTop,
    required Rect miniArtwork,
    required Rect targetRect,
    required double open,
    required double fadeStart,
    required Widget child,
    Key? coverKey,
  }) {
    final p = open.clamp(0.0, 1.0);
    final sizeT = Curves.easeOut.transform((p / 0.82).clamp(0.0, 1.0));
    final left = lerpDouble(miniArtwork.left, targetRect.left, sizeT)!;
    final right = lerpDouble(miniArtwork.right, targetRect.right, sizeT)!;
    final topInset = lerpDouble(
      miniArtwork.top - miniTop,
      targetRect.top,
      sizeT,
    )!;
    final height = lerpDouble(miniArtwork.height, targetRect.height, sizeT)!;
    final rect = Rect.fromLTWH(
      left - bounds.left,
      topInset,
      right - left,
      height,
    );
    final radius = lerpDouble(12.0, 0.0, sizeT)!;
    final bottomFade = Curves.easeInOut.transform(
      ((p - 0.12) / 0.45).clamp(0.0, 1.0),
    );
    final topScrim = 0.28 * fullContentOpacity(p);
    Widget art = child;
    if (bottomFade > 0.001) {
      final start = fadeStart.clamp(0.2, 0.9);
      art = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, start, 1.0],
          colors: [
            Colors.white,
            Colors.white,
            Colors.white.withValues(alpha: 1.0 - bottomFade),
          ],
        ).createShader(r),
        child: art,
      );
    }
    if (topScrim > 0.001) {
      art = Stack(
        fit: StackFit.expand,
        children: [
          art,
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.28],
                  colors: [
                    Colors.black.withValues(alpha: topScrim),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Positioned.fromRect(
      rect: rect,
      child: radius > 0.1
          ? ClipRRect(
              key: coverKey,
              borderRadius: BorderRadius.circular(radius),
              child: art,
            )
          : KeyedSubtree(key: coverKey, child: art),
    );
  }

  /// Bounds of the morphing sheet at [open] (0 = mini player, 1 = full screen).
  /// Top/left/right track [open] 1:1 with the finger while the bottom edge
  /// glides smoothly over the bottom navigation bar in the first 35%.
  static Rect morphBounds(Rect mini, Size size, double open) {
    final p = open.clamp(0.0, 1.0);
    final bottomT = bottomBarSlideFactor(p);
    return Rect.fromLTRB(
      lerpDouble(mini.left, 0, p)!,
      lerpDouble(mini.top, 0, p)!,
      lerpDouble(mini.right, size.width, p)!,
      lerpDouble(mini.bottom, size.height, bottomT)!,
    );
  }

  /// Rounded corners of the morphing sheet at [open]: smoothly rounded
  /// throughout the drag and completely flat at full screen (`open == 1`).
  static BorderRadius morphBorderRadius(BuildContext context, double open) {
    final p = open.clamp(0.0, 1.0);
    final flatten = 1.0 - Curves.easeIn.transform(p);
    if (context.isMornye) {
      return BorderRadius.vertical(
        top: Radius.circular(_capsuleRadius * flatten),
        bottom: Radius.circular(_capsuleRadius * (1.0 - p)),
      );
    }
    final lift = (p / 0.06).clamp(0.0, 1.0);
    return BorderRadius.vertical(
      top: Radius.circular(_materialCornerRadius * lift * flatten),
    );
  }

  /// Where the player last drew its square cover at rest, keyed by
  /// (mornye, playing) and screen size so both play and pause morph smoothly.
  static ({Size size, Rect bounds})? _debugRestingCover;
  static final Map<(bool, bool), ({Size size, Rect bounds})> _restingCovers =
      {};

  /// The player's resting cover on a page of [size], when it is known.
  static Rect? restingCoverFor(
    Size size, {
    bool mornye = true,
    bool playing = true,
  }) {
    if (mornye && _debugRestingCover?.size == size) {
      return _debugRestingCover!.bounds;
    }
    final cached = _restingCovers[(mornye, playing)];
    return cached?.size == size ? cached!.bounds : null;
  }

  /// Caches a measured resting square cover rect for [size], [mornye], and
  /// [playing].
  static void cacheRestingCover(
    Size size,
    Rect bounds, {
    required bool mornye,
    bool playing = true,
  }) {
    if (bounds.width < size.width / 2) return;
    _restingCovers[(mornye, playing)] = (size: size, bounds: bounds);
  }

  /// Fallback target rect used only on the very first upward drag before the
  /// full player has ever laid out and cached its exact resting cover bounds.
  static Rect estimatedRestingCover(
    Size size, {
    required double topPadding,
    required bool mornye,
    bool playing = true,
  }) {
    if (mornye) {
      final pauseScale = playing ? 1.0 : 0.85;
      final topBar = topPadding + 36.0;
      final stageHeight = (size.height - topBar - 310.0).clamp(
        160.0,
        size.height * 0.55,
      );
      final artSize =
          (size.width - 40.0).clamp(
            120.0,
            (stageHeight - 8.0).clamp(120.0, 360.0),
          ) *
          pauseScale;
      return Rect.fromLTWH(
        (size.width - artSize) / 2,
        topBar + (stageHeight - artSize) / 2,
        artSize,
        artSize,
      );
    }
    final pauseScale = playing ? 1.0 : 0.93;
    final topBar = topPadding + kToolbarHeight;
    final artSize =
        (size.width - 52.0).clamp(
          160.0,
          (size.height * 0.42).clamp(160.0, 348.0),
        ) *
        pauseScale;
    return Rect.fromLTWH(
      (size.width - artSize) / 2,
      topBar + 20.0,
      artSize,
      artSize,
    );
  }

  @visibleForTesting
  static set debugRestingCover(({Size size, Rect bounds})? value) {
    _debugRestingCover = value;
    if (value == null) _restingCovers.clear();
  }

  void _noteRestingCover() {
    final size = _overlaySize;
    if (size == null || !(controller?.isCompleted ?? false)) return;
    final context = subtreeContext;
    if (context != null && !context.isMornye) {
      if (materialFullBleedMorph) return;
      final bounds = readRestingArtworkBounds?.call();
      if (bounds != null && bounds.width >= size.width / 2) {
        cacheRestingCover(size, bounds, mornye: false, playing: initialPlaying);
      }
      return;
    }
    final cover = readArtwork?.call();
    if (cover == null ||
        cover.fullBleed ||
        // The lyrics and queue pages' small cover is not where it opens.
        cover.bounds.width < size.width / 2) {
      return;
    }
    _restingCovers[(true, initialPlaying)] = (size: size, bounds: cover.bounds);
  }

  /// The cover flight of a player that grows out of the mini player, for
  /// the player's own Hero. Null keeps the default flight.
  static CreateRectTween? coverFlightOf(BuildContext context) {
    final route = routeOf(context);
    if (route is! NowPlayingRoute || route.morph == null) return null;
    return (begin, end) =>
        PlayerCoverRectTween._(route, landing: false, begin: begin, end: end);
  }

  /// The mini player's half of the Material cover flight: onto it from the
  /// player that is shrinking into it, else on the usual Material arc.
  static Tween<Rect?> landingFlight(Rect? begin, Rect? end) {
    final route = _shrinking;
    return route == null
        ? MaterialRectArcTween(begin: begin, end: end)
        : PlayerCoverRectTween._(
            route,
            landing: true,
            measureBounds: route._lastSurfaceBounds,
            begin: begin,
            end: end,
          );
  }

  /// Both ways the Material cover flight shows the player's own cover, at
  /// its resolution and crop, smoothly interpolating its corner radius between
  /// the mini player (12dp) and the full player ([materialCoverRadius]).
  static Widget coverShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final player = direction == HeroFlightDirection.push
        ? toHeroContext
        : fromHeroContext;
    final child = (player.widget as Hero).child;
    return AnimatedBuilder(
      animation: Listenable.merge([animation, morphProgress]),
      builder: (context, child) {
        final p = moving.value
            ? morphProgress.value.clamp(0.0, 1.0)
            : animation.value.clamp(0.0, 1.0);
        final radius = lerpDouble(12.0, materialCoverRadius, p)!;
        if (radius <= 0.1) return child!;
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: child,
        );
      },
      child: child,
    );
  }

  /// The player whose surface is shrinking into the mini player.
  static NowPlayingRoute? _shrinking;

  /// The player route whose page holds [context]. Unlike [ModalRoute.of], it
  /// does not rebuild [context] when a sheet or menu opens over the player.
  static NowPlayingRoute? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_NowPlayingRouteScope>()
      ?.route;

  /// [maybeOf], or else the [ModalRoute] of [context], such as the embedded
  /// desktop player's.
  static ModalRoute<Object?>? routeOf(BuildContext context) =>
      maybeOf(context) ?? ModalRoute.of(context);

  /// True while a player route is on its way open or closed, a held drag
  /// included. The page under it is drawn as one picture meanwhile.
  static final ValueNotifier<bool> moving = ValueNotifier(false);

  /// Live morph progress from 0 (mini player at rest) to 1 (full player open),
  /// shared across upward drag preview and route transitions so the bottom bar
  /// slides out in sync.
  static final ValueNotifier<double> morphProgress = ValueNotifier(0);

  /// True while a closing or opening player flies its cover onto/from the mini
  /// player, which hides its own until that cover lands.
  static final ValueNotifier<bool> coverLanding = ValueNotifier(false);

  /// How far, in points, a player dragged shut has carried the mini player
  /// past its resting place. The bar draws itself that much lower.
  static final ValueNotifier<double> landingDip = ValueNotifier(0);

  /// The mini player's bounds while the player grows out of them.
  ({Rect surface, Rect artwork})? _openFrom;
  Size? _openSize;
  ({Rect surface, Rect artwork})? _cachedMiniGeometry;
  Size? _cachedMiniSize;
  Rect? _lastSurfaceBounds;
  Widget? _cachedFullBleedBackdrop;
  _PlayerBackGesture? _backGesture;
  bool _backGestureActive = false;
  bool _backUserGesture = false;
  bool _dragUserGesture = false;
  ({Rect bounds, Widget child, bool fullBleed})? Function()? readArtwork;

  /// Measures the unscaled full-screen artwork bounds inside [_pageRootKey] so
  /// even the very first tap-to-open can morph the cover accurately.
  Rect? Function()? readRestingArtworkBounds;

  /// How much of its own cover the page shows while the route's copy is on
  /// its way to/from the mini player. A card cover is the copy from the start.
  /// A full bleed cover stays until the page starts to fade ([_coverSwap]).
  double get pageArtworkOpacity => switch (_dismissArtwork?.fullBleed) {
    // The route's copy is rising onto it.
    null when _coverRises => 0,
    null => 1,
    false => 0,
    true => 1 - _coverSwap.transform(_dismissProgress),
  };

  /// How far the surface has closed onto the mini player.
  double get _dismissProgress =>
      (1 - (animation?.value ?? 1) / _dismissStartValue).clamp(0.0, 1.0);
  ({Rect surface, Rect artwork})? _dismissTarget;
  ({Rect bounds, Widget child, bool fullBleed})? _dismissArtwork;
  Rect? _dismissStart;
  Size? _dismissSize;
  double _dismissStartValue = 1;

  /// How far down the surface's top edge travels to the mini player.
  double _dismissTravel = 0;

  /// A drag closed the player, which then lands with a bounce.
  bool _draggedShut = false;
  _LandingSimulation? _landing;

  /// A full-screen drag leaves the page's own cover in place; when the finger
  /// lets go, the route takes the cover from where it is drawn for the flight
  /// to the mini player.
  bool _coverOnRelease = false;

  /// How far open the surface was when its dismissal began.
  double _dismissOpen = 1;

  /// Whether the active dismissal started from a morphing sheet or full
  /// screen, so its bottom edge stays locked to [bottomBarSlideFactor].
  bool _dismissFromMorph = false;

  bool _interactiveTransition = false;
  bool _openLinear = false;
  double _openFromProgress = 0;
  int _dragGeneration = 0;

  double _openValue(double t) =>
      _openFromProgress + (1 - _openFromProgress) * t;

  static final _slideCurveTween = CurveTween(
    curve: Easing.emphasizedDecelerate,
  );
  static final _slidePositionTween = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  );
  Animation<double>? _cachedSlideSource;
  Animation<double>? _cachedCurvedSlide;
  Animation<Offset>? _cachedDirectSlidePosition;
  Animation<Offset>? _cachedCurvedSlidePosition;
  Animation<Offset>? _cachedHandoffSlidePosition;
  double _cachedHandoffFrom = -1;

  void _ensureSlideAnimations(Animation<double> animation) {
    if (!identical(_cachedSlideSource, animation)) {
      _cachedSlideSource = animation;
      final curved = animation.drive(_slideCurveTween);
      _cachedCurvedSlide = curved;
      _cachedDirectSlidePosition = animation.drive(_slidePositionTween);
      _cachedCurvedSlidePosition = curved.drive(_slidePositionTween);
      _cachedHandoffFrom = -1;
    }
    if (_openFromProgress > 0 && _cachedHandoffFrom != _openFromProgress) {
      _cachedHandoffFrom = _openFromProgress;
      _cachedHandoffSlidePosition = animation.drive(
        Tween<Offset>(
          begin: Offset(0, 1 - _openFromProgress),
          end: Offset.zero,
        ),
      );
    }
  }

  /// The finger's speed when the last drag was let go, in controller units
  /// a second (positive opens). The spring that finishes the move starts
  /// from it, once.
  double _releaseVelocity = 0;

  double _takeReleaseVelocity() {
    final velocity = _releaseVelocity;
    _releaseVelocity = 0;
    return velocity;
  }

  // The player paints an opaque surface over the whole screen, including the
  // status bar and bottom safe area. Once settled, the framework therefore
  // keeps the pages below offstage: their glass, marquees and tickers stop
  // compositing. Every drag or dismissal moves the animation off `completed`,
  // which makes this route translucent again before the page is exposed.
  @override
  bool get opaque => true;

  /// Overlay size when the pages below were last laid out, recorded while this
  /// route hides them. A rotation while hidden leaves their geometry stale.
  Size? _coveredOverlaySize;

  Size? get _overlaySize {
    final box = navigator?.overlay?.context.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : null;
  }

  @override
  void install() {
    // The player ends editing. Clear the saved search focus too, so closing
    // the route cannot reopen the IME and shrink Home behind the bottom bar.
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.findAncestorStateOfType<EditableTextState>() != null) {
      focus?.unfocus();
    }
    super.install();
    animation!.addStatusListener((status) {
      _coveredOverlaySize = status.isCompleted ? _overlaySize : null;
    });
    // The controller, not [animation]: the Hero controller's measuring frame
    // shows the route offstage, where [animation] reads as completed.
    controller!.addStatusListener((status) {
      if (status.isCompleted) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _noteRestingCover(),
        );
        if (_openCoverTo != null) {
          _openCoverTo = null;
          coverLanding.value = false;
        }
        _openFrom = null;
        // Only a handoff ends here. A drag on the open page also reaches
        // this value, under the finger, and keeps following it.
        if (_openLinear) _interactiveTransition = false;
        _openLinear = false;
        _openFromProgress = 0;
      }
      moving.value = status.isAnimating || _interactiveTransition;
      _syncMorphProgress();
      // The frame that removes the closed player shows the mini player's.
      if (status.isDismissed) {
        _openLinear = false;
        _openFromProgress = 0;
        coverLanding.value = false;
        if (morphProgress.value != 0) morphProgress.value = 0;
        _endLanding();
        _endShrink();
      }
    });
    controller!.addListener(_onControllerTick);
    if (morph != null) {
      WidgetsBinding.instance.addObserver(
        _backGesture = _PlayerBackGesture(this),
      );
    }
  }

  void _onControllerTick() {
    _followLanding();
    _syncMorphProgress();
  }

  void _syncMorphProgress() {
    final ctrl = controller;
    if (ctrl == null) return;
    if (ctrl.isDismissed) {
      if (morphProgress.value != 0) morphProgress.value = 0;
      return;
    }
    if (ctrl.isCompleted && !_interactiveTransition && _dismissTarget == null) {
      if (morphProgress.value != 1) morphProgress.value = 1;
      return;
    }
    final next = _openFrom != null || _dismissTarget != null
        ? _openFraction(ctrl.value)
        : _slideAt(ctrl.value).clamp(0.0, 1.0);
    if (morphProgress.value != next) morphProgress.value = next;
  }

  @override
  TickerFuture didPush() {
    // Reduced motion opens every style at once, without the slide.
    if (_reduceMotion) controller!.duration = Duration.zero;
    if (morph case final morph? when morph.duration > Duration.zero) {
      final from = miniPlayerGeometry?.call();
      if (from != null && !from.surface.isEmpty) {
        _openFrom = from;
        _openSize = _overlaySize;
        _cachedMiniGeometry = from;
        _cachedMiniSize = _openSize;
        if (openingCover != null && _openSize != null) {
          _openCoverTo = restingCoverFor(
            _openSize!,
            mornye: true,
            playing: initialPlaying,
          );
          // The bar's own cover is the one on its way.
          if (_openCoverTo != null) {
            coverLanding.value = true;
          } else {
            // Measure the unscaled resting cover after the first offstage
            // layout frame so the very first open morphs cleanly too.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!isActive || _openFrom == null || _openCoverTo != null) {
                return;
              }
              final bounds = readRestingArtworkBounds?.call();
              final size = _openSize;
              if (bounds == null ||
                  size == null ||
                  bounds.width < size.width / 2) {
                return;
              }
              cacheRestingCover(
                size,
                bounds,
                mornye: true,
                playing: initialPlaying,
              );
              _openCoverTo = bounds;
              coverLanding.value = true;
              changedInternalState();
            });
          }
        }
      }
    }
    if (initialOpenProgress > 0 && !_reduceMotion) {
      _openFromProgress = initialOpenProgress.clamp(0.0, maxHandoffProgress);
      _openLinear = true;
      _interactiveTransition = true;
      // Remap finger velocity into the controller's [0, 1] space so Hero still
      // sees initial animation.value == 0 on push while motion is identical.
      final remaining = (1 - _openFromProgress).clamp(0.05, 1.0);
      _releaseVelocity = (initialOpenVelocity / remaining).clamp(-12.0, 12.0);
    }
    return super.didPush();
  }

  @override
  void dispose() {
    if (_backGesture case final observer?) {
      WidgetsBinding.instance.removeObserver(observer);
    }
    if (_dragUserGesture) {
      _dragUserGesture = false;
      navigator?.didStopUserGesture();
    }
    if (_backUserGesture) {
      _backUserGesture = false;
      navigator?.didStopUserGesture();
    }
    // A route removed while it moves never reports that it stopped.
    moving.value = false;
    coverLanding.value = false;
    // The bar rebuilds for these, which a tree being taken down forbids.
    if (_landing != null) scheduleMicrotask(_endLanding);
    if (morphProgress.value != 0) {
      scheduleMicrotask(() {
        if (!moving.value) morphProgress.value = 0;
      });
    }
    _endShrink();
    super.dispose();
  }

  void _endShrink() {
    if (identical(_shrinking, this)) _shrinking = null;
  }

  /// Lowers the mini player by as far as the closing spring has passed it.
  void _followLanding() {
    final landing = _landing;
    if (landing == null) return;
    final dip = landing.past / _dismissStartValue * _dismissTravel;
    landingDip.value = dip > 0 ? dip : 0;
  }

  void _endLanding() {
    if (_landing == null) return;
    _landing = null;
    landingDip.value = 0;
  }

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      morph?.duration ?? MotionPace.duration(const Duration(milliseconds: 400));

  @override
  Duration get reverseTransitionDuration => morph?.duration == Duration.zero
      ? Duration.zero
      : MotionPace.duration(const Duration(milliseconds: 300));

  /// Moves Material's full-screen slide at the stiffness of the entrance,
  /// critically damped: about 430ms.
  static final _exitSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: M3EMotion.expressiveSpatialDefault.stiffness,
    ratio: 1,
  );

  /// Moves the Material shrink at the pace of the entrance, critically damped
  /// so the surface never passes the mini player: about 330ms.
  static final _shrinkSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: M3EMotion.expressiveSpatialFast.stiffness,
    ratio: 1,
  );

  /// Settled once within a fraction of a pixel per screen, as [SpringCurve]
  /// judges the app's other springs.
  static const _exitTolerance = Tolerance(distance: 0.002, velocity: 0.02);

  /// Finer, as the mini player itself rides the end of a landing.
  static const _landingTolerance = Tolerance(distance: 0.0005, velocity: 0.005);

  /// Full-screen slides run directly on a spring simulation in both styles
  /// (Mornye Neo's slow spring or Material's critically damped full-screen spring),
  /// so the controller's value is the page's position. A Mornye Neo player that
  /// is not growing out of the bar slides that way too.
  bool get _usesSpringSlide =>
      morph == null ||
      (_openFrom == null && (navigator?.context.isMornye ?? false));

  SpringDescription _slideSpring(BuildContext? context) =>
      context != null && context.isMornye
      ? MornyeNeoMotion.slowSpring
      : MotionPace.spring(_exitSpring);

  /// Where the page sits for a controller [value].
  double _slideAt(double value) => _openLinear
      ? _openValue(value)
      : _interactiveTransition || _usesSpringSlide
      ? value
      : Easing.emphasizedDecelerate.transform(value);

  SpringSimulation _spring(
    SpringDescription spring,
    double end,
    double velocity,
  ) => SpringSimulation(
    spring,
    controller!.value,
    end,
    velocity,
    tolerance: _exitTolerance,
    snapToEnd: true,
  );

  /// Full-screen slides (Mornye Neo, or Material opened without a mini player)
  /// open and close on the style's critically damped full-screen spring, and
  /// the Material shrink on [_shrinkSpring]. Each starts from wherever the
  /// page is and from the finger's velocity, so a released drag or back
  /// gesture carries on without a seam.
  @override
  Simulation? createSimulation({required bool forward}) {
    final velocity = _takeReleaseVelocity();
    if (_reduceMotion) return null;
    final context = navigator?.context;
    final spring = _slideSpring(context);
    if (forward) {
      if (_openLinear && morph != null) {
        return _spring(
          context != null && context.isMornye
              ? MornyeNeoMotion.standardSpring
              : MotionPace.spring(M3EMotion.spatialDefault.toDescription()),
          1,
          velocity,
        );
      }
      return _usesSpringSlide ? _spring(spring, 1, velocity) : null;
    }
    if (context != null && context.isMornye) {
      // A player dragged shut lands on the mini player with its weight.
      if (_draggedShut && _dismissTarget != null) {
        return _landing = _LandingSimulation(
          SpringSimulation(
            MornyeNeoMotion.landingSpring,
            controller!.value,
            0,
            velocity,
            tolerance: _landingTolerance,
            snapToEnd: true,
          ),
        );
      }
      return _spring(spring, 0, velocity);
    }
    final shrinks =
        _dismissTarget != null &&
        (morph?.duration ?? Duration.zero) > Duration.zero;
    if (!shrinks && !_interactiveTransition && !_usesSpringSlide) return null;
    return _spring(
      shrinks ? MotionPace.spring(_shrinkSpring) : spring,
      0,
      velocity,
    );
  }

  Rect _openRect(Size size, double value) => morphBounds(
    _openFrom!.surface,
    size,
    (_openLinear ? _openValue(value) : morph!.curve.transform(value)).clamp(
      0.0,
      1.0,
    ),
  );

  // A touch that began before the player closed still ends afterwards.
  // Driving a popped route would put the page back on screen for good.
  void startDrag() {
    if (!isActive) return;
    _dragGeneration++;
    _releaseVelocity = 0;
    _draggedShut = false;
    _coverOnRelease = false;
    final ctrl = controller;
    if (ctrl == null) return;
    ctrl.stop();
    if (_openFrom != null) {
      // Caught mid-open: convert cleanly into a live morph at the same open
      // fraction so there is zero position jump.
      final currentOpen = _openFraction(ctrl.value);
      _openFrom = null;
      if (_openCoverTo != null) {
        _openCoverTo = null;
        coverLanding.value = false;
      }
      _openLinear = false;
      _openFromProgress = 0;
      ctrl.value = currentOpen;
      if (isCurrent) _captureDismiss(fromFullScreen: true);
    } else if (_dismissTarget == null) {
      // Start a live Oto Music morph right as the finger begins dragging down.
      ctrl.value = _slideAt(ctrl.value);
      if (isCurrent && _captureDismiss(fromFullScreen: true)) {
        // The page draws its own cover while the finger drags. The route's
        // copy only takes over on release, from the cover as drawn then.
        _dismissArtwork = null;
        coverLanding.value = false;
        _coverOnRelease = true;
      }
    }
    _openLinear = false;
    _openFromProgress = 0;
    _interactiveTransition = true;
    moving.value = true;
    _syncMorphProgress();
    changedInternalState();
  }

  void updateDrag(DragUpdateDetails details, double pageHeight) {
    if (!isActive) return;
    final ctrl = controller;
    if (ctrl == null) return;
    final span = _dismissTarget != null && _dismissTravel > 0
        ? _dismissTravel
        : pageHeight;
    final next = (ctrl.value - (details.primaryDelta ?? 0) / span).clamp(
      0.0,
      _dragUserGesture ? 0.9999 : 1.0,
    );
    ctrl.value = next;
    // Engage the interactive Material Hero flight only once ctrl.value < 1.0
    // so HeroController never receives AnimationStatus.completed on frame 0.
    final context = subtreeContext;
    if (_dismissTarget != null &&
        !_dragUserGesture &&
        next < 1.0 &&
        context != null &&
        !context.isMornye &&
        !materialFullBleedMorph &&
        morph != null) {
      _dragUserGesture = true;
      navigator?.didStartUserGesture();
      changedInternalState();
    }
  }

  void endDrag(DragEndDetails details, double pageHeight) {
    if (!isActive) return;
    final span = _dismissTarget != null && _dismissTravel > 0
        ? _dismissTravel
        : pageHeight;
    final velocity = (details.primaryVelocity ?? 0) / span;
    final value = controller?.value ?? 1.0;
    // The finger moves down, the controller toward zero.
    _releaseVelocity = -velocity;
    // Only the player itself is popped, never a route above or below it.
    if (isCurrent && (velocity > 1.0 || (velocity >= 0 && value < 0.7))) {
      _draggedShut = true;
      if (_coverOnRelease) _captureCoverOnRelease();
      final nav = navigator;
      nav?.pop();
      if (_dragUserGesture) {
        _dragUserGesture = false;
        nav?.didStopUserGesture();
      }
    } else {
      _settleOpen();
    }
  }

  void cancelDrag() {
    if (!isActive) return;
    _releaseVelocity = 0;
    _settleOpen();
  }

  /// Returns the page to open on the style's page spring, from the finger's
  /// velocity: Material's standard spatial spring, which stops at the top,
  /// or Mornye Neo's standard spring. Reduced motion puts it back at once.
  void _settleOpen() {
    final generation = _dragGeneration;
    final velocity = _takeReleaseVelocity();
    if (_dragUserGesture) {
      _dragUserGesture = false;
      navigator?.didStopUserGesture();
    }
    final controller = this.controller;
    if (controller == null) return;
    void settled() {
      if (generation != _dragGeneration || !isCurrent) return;
      _clearDismiss();
      _interactiveTransition = false;
      moving.value = false;
      _syncMorphProgress();
      changedInternalState();
    }

    if (_reduceMotion) {
      controller.value = 1;
      settled();
      return;
    }
    // Keep the same linear position mapping until settling finishes. Switching
    // to the entrance curve on release jumps away from the finger's position.
    final spring = (navigator?.context.isMornye ?? false)
        ? MornyeNeoMotion.standardSpring
        : MotionPace.spring(M3EMotion.spatialDefault.toDescription());
    controller
        .animateWith(_spring(spring, 1, velocity))
        .whenCompleteOrCancel(settled);
  }

  @override
  bool didPop(void result) {
    // A committed back gesture or live drag-down already morphs toward the bar.
    if (_dismissTarget == null) _captureDismiss();
    // A handoff closed with no shrink goes on from where the page is drawn.
    if (_openLinear && _dismissTarget == null) {
      controller!.value = _openValue(controller!.value);
    }
    _openLinear = false;
    _openFromProgress = 0;
    if (_reduceMotion) controller!.reverseDuration = Duration.zero;
    _poppedAt = controller!.value;
    return super.didPop(result);
  }

  /// Where the route was when it was popped, from a finger or settled.
  double? _poppedAt;

  /// How far open the growing surface is for a controller [value]: its own
  /// progress while it opens or shrinks, fully open otherwise.
  double _openFraction(double value) {
    if (_dismissTarget != null) {
      return (_dismissOpen * value / _dismissStartValue).clamp(0.0, 1.0);
    }
    if (_openFrom != null &&
        (_openLinear || controller?.status == AnimationStatus.forward)) {
      return (_openLinear ? _openValue(value) : morph!.curve.transform(value))
          .clamp(0.0, 1.0);
    }
    return 1;
  }

  double _contentShown(double value) =>
      fullContentOpacity(_openFraction(value));

  /// The player's own content over the route's animation. A player that
  /// morphs out of the mini player fades its controls on the Oto Music curve
  /// both ways; a sliding one runs [fade] and holds it from the pop.
  Animation<double> contentOpacity(Animatable<double> fade) => animation!.drive(
    morph == null ? _HeldAfterPop(this, fade) : _SurfaceContent(this),
  );

  /// The Mornye Neo player's content when sliding without a morph.
  late final Animation<double> handoffContentOpacity = animation!.drive(
    _HandoffContent(this),
  );

  /// How far a closing player has come onto the mini player, and zero until
  /// it closes: a landing cover turns into the bar's own picture on it.
  late final Animation<double> landingProgress = animation!.drive(
    _Landing(this),
  );

  bool get _reduceMotion {
    final context = navigator?.context;
    return context != null &&
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
  }

  bool _captureDismiss({bool fromFullScreen = false}) {
    final context = subtreeContext;
    if (context == null ||
        !(context.isMornye || morph != null) ||
        MediaQuery.disableAnimationsOf(context) ||
        (controller?.value ?? 0) <= 0) {
      return false;
    }
    final coveredSize = _coveredOverlaySize;
    final liveTarget = coveredSize == null || coveredSize == _overlaySize
        ? miniPlayerGeometry?.call()
        : null;
    final target = liveTarget != null && !liveTarget.surface.isEmpty
        ? liveTarget
        : (_cachedMiniSize == _overlaySize ? _cachedMiniGeometry : null);
    if (target == null || target.surface.isEmpty) return false;
    _cachedMiniGeometry = target;
    _cachedMiniSize = _overlaySize;
    final size = MediaQuery.sizeOf(context);
    if (fromFullScreen) {
      _dismissStartValue = 1;
      _dismissOpen = 1;
      _dismissStart = Offset.zero & size;
      _dismissFromMorph = true;
    } else {
      _dismissStartValue = controller!.value;
      _dismissOpen = _openFraction(_dismissStartValue);
      final opening = _openFrom != null && _openSize == size
          ? _openRect(size, _dismissStartValue)
          : null;
      if (opening != null) {
        _dismissStart = opening;
        _dismissFromMorph = true;
      } else {
        final position = _slideAt(_dismissStartValue);
        _dismissStart = Rect.fromLTWH(
          0,
          size.height * (1 - position),
          size.width,
          size.height,
        );
        _dismissFromMorph = _dismissStart == (Offset.zero & size);
      }
    }
    // A cover still rising lands from where it is.
    final risen = !fromFullScreen && _coverRises
        ? Rect.lerp(_openFrom!.artwork, _openCoverTo, _dismissOpen)
        : null;
    _openCoverTo = null;
    _openFrom = null;
    _dismissSize = size;
    _dismissTravel = target.surface.top - _dismissStart!.top;
    _dismissTarget = target;
    _dismissArtwork = switch (readArtwork?.call()) {
      final art? when risen != null => (
        bounds: risen,
        child: art.child,
        fullBleed: art.fullBleed,
      ),
      final art => art,
    };
    coverLanding.value = _dismissArtwork != null;
    _shrinking = this;
    return true;
  }

  /// Takes the cover's current drawn bounds when a full-screen drag is let go,
  /// so the flight to the mini player starts where the finger left the page.
  void _captureCoverOnRelease() {
    final context = subtreeContext;
    final target = _dismissTarget;
    final cover = readArtwork?.call();
    if (context == null || target == null || cover == null) return;
    final size = MediaQuery.sizeOf(context);
    final value = (controller?.value ?? 1).clamp(0.0001, 1.0);
    final open = _openFraction(value);
    _dismissStartValue = value;
    _dismissOpen = open;
    _dismissStart = morphBounds(target.surface, size, open);
    _dismissFromMorph = true;
    _dismissArtwork = cover;
    coverLanding.value = true;
    _coverOnRelease = false;
  }

  /// The opening cover flight at [value]: as far as the surface is open, and
  /// back with it when the player closes before the flight has ended.
  Rect? _openingRect(Rect? from, Rect? to, double value) {
    final liveTo = readRestingArtworkBounds?.call();
    final targetTo =
        liveTo ?? (initialOpenProgress > 0 ? initialCoverTarget : null) ?? to;
    return Rect.lerp(
      from,
      targetTo,
      (_dismissTarget != null
              ? _dismissOpen * value / _dismissStartValue
              : _openLinear
              ? _openValue(value)
              : morph!.curve.transform(value))
          .clamp(0.0, 1.0),
    );
  }

  /// The landing cover flight at [time] (0 as closing starts): unshifts [from]
  /// by [measureBounds] so even a fast frame-1 downward drag stays 100% locked
  /// to the morphing surface without jumping or squishing.
  Rect? _landingRect(Rect? from, Rect? to, double time, Rect? measureBounds) {
    final start = _dismissStart;
    final size = _dismissSize;
    if (from == null || start == null || size == null) {
      return Rect.lerp(from, to, time);
    }
    Rect resting = from;
    if (measureBounds != null && measureBounds.width > 0 && size.width > 0) {
      final mScale = measureBounds.width / size.width;
      resting = Rect.fromLTWH(
        (from.left - measureBounds.left) / mScale,
        (from.top - measureBounds.top) / mScale,
        from.width / mScale,
        from.height / mScale,
      );
    }
    final scale = start.width / size.width;
    final drawn = Rect.fromLTWH(
      start.left + resting.left * scale,
      start.top + resting.top * scale,
      resting.width * scale,
      resting.height * scale,
    );
    final progress = (1 - (1 - time) / _dismissStartValue).clamp(0.0, 1.0);
    return Rect.lerp(drawn, to, progress);
  }

  bool _startBackGesture(PredictiveBackEvent event) {
    if (event.isButtonEvent ||
        !isCurrent ||
        popDisposition != RoutePopDisposition.pop ||
        !(controller?.isCompleted ?? false) ||
        !_captureDismiss(fromFullScreen: true)) {
      return false;
    }
    _dragGeneration++;
    _backGestureActive = true;
    _interactiveTransition = true;
    moving.value = true;
    if (!materialFullBleedMorph) {
      _backUserGesture = true;
      navigator?.didStartUserGesture();
    }
    _updateBackGesture(event);
    _syncMorphProgress();
    changedInternalState();
    return true;
  }

  void _updateBackGesture(PredictiveBackEvent event) {
    if (!_backGestureActive || !isCurrent) return;
    controller?.value = 1 - _backGesturePreview * event.progress;
  }

  void _commitBackGesture() {
    if (!_backGestureActive) return;
    _backGestureActive = false;
    // The cover's Hero has flown since the gesture began, so popping inside
    // it carries that flight on to the mini player.
    final navigator = this.navigator;
    if (isCurrent) {
      navigator?.pop();
    } else if (isActive) {
      // Another route arrived during the gesture; the player stays open.
      _clearDismiss();
      _interactiveTransition = false;
      moving.value = false;
      controller?.value = 1;
      _syncMorphProgress();
    }
    if (_backUserGesture) {
      _backUserGesture = false;
      navigator?.didStopUserGesture();
    }
  }

  void _clearDismiss() {
    _dismissTarget = null;
    _dismissStart = null;
    _dismissSize = null;
    _dismissArtwork = null;
    _dismissFromMorph = false;
    _coverOnRelease = false;
    coverLanding.value = false;
    _endShrink();
  }

  void _cancelBackGesture() {
    if (!_backGestureActive) return;
    _backGestureActive = false;
    if (_backUserGesture) {
      _backUserGesture = false;
      navigator?.didStopUserGesture();
    }
    if (!isActive) return;
    final generation = _dragGeneration;
    void finish() {
      if (generation != _dragGeneration || !isCurrent) return;
      _clearDismiss();
      _interactiveTransition = false;
      moving.value = false;
      _syncMorphProgress();
      changedInternalState();
    }

    if (_reduceMotion) {
      controller?.value = 1;
      finish();
      return;
    }
    controller
        ?.animateWith(_spring(_slideSpring(subtreeContext), 1, 0))
        .whenCompleteOrCancel(finish);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _NowPlayingRouteScope(
      route: this,
      child: _RouteDragRegion(route: this, child: child),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    var target = _dismissTarget;
    final size = MediaQuery.sizeOf(context);
    // Every state builds the same layers, idle ones at rest values: a new
    // parent would move the page by its GlobalKey and rebuild all of it.
    double? scrimOpacity;
    Rect? bounds;
    var borderRadius = BorderRadius.zero;
    var surfaceColor = Colors.transparent;
    var sheetAlpha = 1.0;
    var pageOpacity = 1.0;
    Animation<Offset> position = const AlwaysStoppedAnimation(Offset.zero);
    Animation<double> fade = kAlwaysCompleteAnimation;
    var cornerRadius = 0.0;
    Widget? cover;
    Widget? handover;
    Widget? fullBleedBackdropLayer;
    Widget? fullBleedLayer;
    Widget? navOverlay;
    Widget? buildNavIconsOverlay(double open) {
      if (bottomNavOverlay == null) return null;
      final navSlide = bottomBarSlideFactor(open);
      final navOpacity = (1.0 - navSlide).clamp(0.0, 1.0);
      if (navOpacity <= 0.001) return null;
      return Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: Opacity(
              opacity: navOpacity,
              child: Transform.translate(
                offset: Offset(0, navSlide * 28),
                child: bottomNavOverlay!(context),
              ),
            ),
          ),
        ),
      );
    }

    Widget? buildFullBleedBackdropLayer(Rect sheetBounds, double open) {
      if (!materialFullBleedMorph ||
          materialFullBleedBackdrop == null ||
          open >= 0.999 ||
          !(showsFullBleedArtwork?.call() ?? true)) {
        return null;
      }
      final opacity = fullBackdropOpacity(open);
      if (opacity <= 0.001) return null;
      final backdrop = _cachedFullBleedBackdrop ??= RepaintBoundary(
        child: materialFullBleedBackdrop!(context),
      );
      return OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: size.width,
        maxWidth: size.width,
        minHeight: size.height,
        maxHeight: size.height,
        child: Opacity(
          opacity: opacity,
          child: Transform.scale(
            scale: sheetBounds.width / size.width,
            alignment: Alignment.topLeft,
            filterQuality: sheetBounds.width == size.width
                ? null
                : FilterQuality.low,
            child: backdrop,
          ),
        ),
      );
    }

    Widget? buildFullBleedLayer(
      Rect sheetBounds,
      double miniTop,
      Rect miniArtwork,
      double open,
    ) {
      if (!materialFullBleedMorph ||
          materialFullBleedCover == null ||
          open >= 0.999 ||
          !(showsFullBleedArtwork?.call() ?? true)) {
        return null;
      }
      final fullTarget =
          readRestingArtworkBounds?.call() ??
          initialCoverTarget ??
          Rect.fromLTWH(
            0,
            0,
            size.width,
            materialFullBleedWholeCover ? size.width : size.height * 0.56,
          );
      return buildFullBleedMorphCover(
        bounds: sheetBounds,
        miniTop: miniTop,
        miniArtwork: miniArtwork,
        targetRect: fullTarget,
        open: open,
        fadeStart: materialFullBleedFadeStart,
        child: materialFullBleedCover!(context),
      );
    }

    // Restoring portrait can resize the window during dismissal. Geometry
    // captured in landscape no longer points at the mini player in that case.
    if (target != null && _dismissSize == size) {
      // The page below still takes touches, and a scroll there can move the
      // mini player: the landing follows it.
      final live = miniPlayerGeometry?.call();
      if (live != null && !live.surface.isEmpty) {
        target = _dismissTarget = live;
      }
      final progress = _dismissProgress;
      final open = (_dismissOpen * (1.0 - progress)).clamp(0.0, 1.0);
      scrimOpacity = morphScrimAlpha(open);
      bounds = _dismissFromMorph
          ? morphBounds(target.surface, size, open)
          : Rect.lerp(_dismissStart, target.surface, progress)!;
      borderRadius = morphBorderRadius(context, open);
      final baseMini =
          miniSurfaceColor ?? Theme.of(context).colorScheme.surface;
      surfaceColor = context.isMornye
          ? baseMini
          : Color.lerp(
              baseMini,
              Theme.of(context).colorScheme.surface,
              surfaceColorBlend(open),
            )!;
      sheetAlpha = context.isMornye
          ? 1.0
          : surfaceAlpha(open, blurEnabled: miniBlurEnabled);
      pageOpacity = fullSurfaceOpacity(open);
      fullBleedLayer = buildFullBleedLayer(
        bounds,
        target.surface.top,
        target.artwork,
        open,
      );
      if (fullBleedLayer != null) {
        fullBleedBackdropLayer = buildFullBleedBackdropLayer(bounds, open);
      }
      navOverlay = buildNavIconsOverlay(open);
      if (miniPlayerHeader != null) {
        final headerOpacity = handoverBarOpacity(open);
        if (headerOpacity > 0) {
          handover = _handoverBar(
            context,
            bounds: bounds,
            height: miniHeaderHeight ?? target.surface.height,
            borderRadius: borderRadius,
            opacity: headerOpacity,
          );
        }
      }
      if (_dismissArtwork case final artwork?) {
        cover = _dismissCover(artwork, target.artwork, progress);
      }
    } else if (_openFrom != null &&
        _openSize == size &&
        (_openLinear || animation.status == AnimationStatus.forward)) {
      // A rotation while opening leaves the mini player's bounds stale.
      final open =
          (_openLinear
                  ? _openValue(animation.value)
                  : morph!.curve.transform(animation.value))
              .clamp(0.0, 1.0);
      final waitFirstFrame =
          open <= 0 &&
          !_openLinear &&
          (miniBlurEnabled || bottomNavOverlay != null);
      scrimOpacity = morphScrimAlpha(open);
      bounds = _openRect(size, animation.value);
      borderRadius = morphBorderRadius(context, open);
      final baseMini =
          miniSurfaceColor ?? Theme.of(context).colorScheme.surface;
      surfaceColor = context.isMornye
          ? baseMini
          : Color.lerp(
              baseMini,
              Theme.of(context).colorScheme.surface,
              surfaceColorBlend(open),
            )!;
      sheetAlpha = waitFirstFrame
          ? 0.0
          : context.isMornye
          ? 1.0
          : surfaceAlpha(open, blurEnabled: miniBlurEnabled);
      pageOpacity = fullSurfaceOpacity(open);
      if (!waitFirstFrame) {
        fullBleedLayer = buildFullBleedLayer(
          bounds,
          _openFrom!.surface.top,
          _openFrom!.artwork,
          open,
        );
        if (fullBleedLayer != null) {
          fullBleedBackdropLayer = buildFullBleedBackdropLayer(bounds, open);
        }
        navOverlay = buildNavIconsOverlay(open);
      }
      if (!waitFirstFrame && miniPlayerHeader != null) {
        final headerOpacity = handoverBarOpacity(open);
        if (headerOpacity > 0) {
          handover = _handoverBar(
            context,
            bounds: bounds,
            height: miniHeaderHeight ?? _openFrom!.surface.height,
            borderRadius: borderRadius,
            opacity: headerOpacity,
          );
        }
      }
      if (_coverRises) {
        final corner = BorderRadius.circular(6 + 6 * open);
        cover = Positioned.fromRect(
          rect: Rect.lerp(_openFrom!.artwork, _openCoverTo, open)!,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: corner,
              boxShadow: [BoxShadow.lerp(null, coverShadow, open)!],
            ),
            child: ClipRRect(
              key: const ValueKey('player-rising-cover'),
              borderRadius: corner,
              child: openingCover!(context),
            ),
          ),
        );
      }
    } else {
      final reversing = animation.status == AnimationStatus.reverse;
      // Mornye Neo's full-bleed artwork travels with its panel. Material keeps
      // the independent cover flight back to the mini-player on button/back
      // pop.
      final inPlacePop =
          reversing && !_interactiveTransition && !context.isMornye;
      _ensureSlideAnimations(animation);
      final directSlide = _interactiveTransition || _usesSpringSlide;
      final handoffSlide = _openLinear && _openFromProgress > 0 && !reversing;
      final slideValue = handoffSlide
          ? _openValue(animation.value)
          : (directSlide ? animation : _cachedCurvedSlide!).value;
      if (!inPlacePop) {
        position = handoffSlide
            ? _cachedHandoffSlidePosition!
            : directSlide
            ? _cachedDirectSlidePosition!
            : _cachedCurvedSlidePosition!;
      }
      if (inPlacePop) fade = animation;
      cornerRadius = _pageRadius(context, size.height * (1 - slideValue));
    }
    _lastSurfaceBounds = bounds ?? (Offset.zero & size);
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: scrimOpacity == null
              ? const SizedBox.shrink()
              : ColoredBox(color: Colors.black.withValues(alpha: scrimOpacity)),
        ),
        _surface(
          bounds: bounds,
          size: size,
          borderRadius: borderRadius,
          surfaceColor: surfaceColor,
          sheetAlpha: sheetAlpha,
          pageOpacity: pageOpacity,
          fullBleedBackdropLayer: fullBleedBackdropLayer,
          fullBleedLayer: fullBleedLayer,
          navOverlay: navOverlay,
          child: SlideTransition(
            position: position,
            child: FadeTransition(
              opacity: fade,
              child: _NowPlayingMorphScope(
                inSheetFullBleed: bounds != null && fullBleedLayer != null,
                child: KeyedSubtree(
                  key: _pageRootKey,
                  child: context.isMornye
                      ? ClipRRect(
                          key: const ValueKey('player-slide-corners'),
                          clipBehavior: cornerRadius > 0
                              ? Clip.antiAlias
                              : Clip.none,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(cornerRadius),
                          ),
                          child: child,
                        )
                      : child,
                ),
              ),
            ),
          ),
        ),
        ?handover,
        ?cover,
      ],
    );
  }

  /// Collapsed mini player content riding the moving surface's top edge while
  /// handing over to or from the full player.
  Widget _handoverBar(
    BuildContext context, {
    required Rect bounds,
    required double height,
    required BorderRadius borderRadius,
    required double opacity,
  }) => Positioned(
    left: bounds.left,
    top: bounds.top,
    width: bounds.width,
    height: height,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: borderRadius,
          child: Opacity(
            key: const ValueKey('player-mini-handover'),
            opacity: opacity,
            child: miniPlayerHeader!(context),
          ),
        ),
      ),
    ),
  );

  /// The captured cover on its way from [cover]'s bounds onto [artwork].
  Widget _dismissCover(
    ({Rect bounds, Widget child, bool fullBleed}) cover,
    Rect artwork,
    double progress,
  ) {
    final open = (1.0 - progress).clamp(0.0, 1.0);
    final corner = BorderRadius.circular(
      cover.fullBleed ? 6 * progress : 6 + 6 * open,
    );
    final clipped = ClipRRect(
      key: const ValueKey('player-minimize-artwork'),
      borderRadius: corner,
      child: cover.fullBleed
          // Takes over from the page's own cover ([pageArtworkOpacity]).
          ? Opacity(
              opacity: _coverSwap.transform(progress),
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, 0.58, 1],
                  colors: [
                    Colors.white,
                    Colors.white,
                    Colors.white.withValues(alpha: progress),
                  ],
                ).createShader(bounds),
                child: cover.child,
              ),
            )
          : cover.child,
    );
    return Positioned.fromRect(
      rect: Rect.lerp(cover.bounds, artwork, progress)!,
      child: cover.fullBleed
          ? clipped
          : DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: corner,
                boxShadow: [BoxShadow.lerp(null, coverShadow, open)!],
              ),
              child: clipped,
            ),
    );
  }

  /// Where a full bleed cover gives way to the copy that lands: as the page
  /// starts to fade, and quickly, so the two are not read as two covers.
  static const _coverSwap = Interval(0.15, 0.45);

  /// The Mornye Neo mini player's corner, which the page keeps while it moves.
  static const _capsuleRadius = 32.0;

  /// A full-size page drawn [width] wide, scaled as a picture from its top
  /// left, so the drag preview grows the way the player then does.
  static Widget growingPage({
    required Size size,
    required double width,
    required Widget child,
  }) => OverflowBox(
    alignment: Alignment.topLeft,
    minWidth: size.width,
    maxWidth: size.width,
    minHeight: size.height,
    maxHeight: size.height,
    child: Transform.scale(
      scale: width / size.width,
      alignment: Alignment.topLeft,
      filterQuality: width == size.width ? null : FilterQuality.low,
      child: child,
    ),
  );

  /// The corner of a page whose top edge is [top] below the screen's: square
  /// at rest, round within the corner's own length of leaving.
  double _pageRadius(BuildContext context, double top) =>
      context.isMornye ? top.clamp(0.0, _capsuleRadius) : 0;

  /// The full-size page at [bounds], scaled to their width and clipped to
  /// their height, so its layout never changes while the surface moves.
  /// Without [bounds] it fills the route unclipped and unscaled.
  Widget _surface({
    required Rect? bounds,
    required Size size,
    required BorderRadius borderRadius,
    required Color surfaceColor,
    required double sheetAlpha,
    required double pageOpacity,
    required Widget? fullBleedBackdropLayer,
    required Widget? fullBleedLayer,
    required Widget? navOverlay,
    required Widget child,
  }) {
    final useBlur =
        bounds != null &&
        miniBlurEnabled &&
        sheetAlpha > 0.001 &&
        sheetAlpha < 0.999;
    final pageLayer = OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: bounds == null ? null : size.width,
      maxWidth: bounds == null ? null : size.width,
      minHeight: bounds == null ? null : size.height,
      maxHeight: bounds == null ? null : size.height,
      // Outside the scale, so the fade joins the picture's own layer
      // instead of taking a second full-screen pass.
      child: Opacity(
        opacity: pageOpacity,
        child: Transform.scale(
          scale: bounds == null ? 1 : bounds.width / size.width,
          alignment: Alignment.topLeft,
          // Scaled as a picture, so its text is not drawn again at a new
          // size on every frame.
          filterQuality: bounds == null || bounds.width == size.width
              ? null
              : FilterQuality.low,
          child: child,
        ),
      ),
    );
    final fill =
        fullBleedBackdropLayer == null &&
            fullBleedLayer == null &&
            navOverlay == null
        ? ColoredBox(
            color: bounds == null
                ? Colors.transparent
                : surfaceColor.withValues(alpha: sheetAlpha),
            child: pageLayer,
          )
        : Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: bounds == null
                    ? Colors.transparent
                    : surfaceColor.withValues(alpha: sheetAlpha),
              ),
              ?fullBleedBackdropLayer,
              ?fullBleedLayer,
              pageLayer,
              ?navOverlay,
            ],
          );
    final surface = ClipRRect(
      key: const ValueKey('player-surface'),
      clipBehavior: bounds == null ? Clip.none : Clip.antiAlias,
      borderRadius: borderRadius,
      child: useBlur
          ? BackdropFilter(
              filter: _morphBlurFilter,
              blendMode: BlendMode.src,
              child: fill,
            )
          : fill,
    );
    return bounds == null
        ? Positioned.fill(child: surface)
        : Positioned.fromRect(rect: bounds, child: surface);
  }
}

/// A closing spring that remembers how far it is past its end, which the
/// route's controller clamps away.
class _LandingSimulation extends Simulation {
  _LandingSimulation(this._spring) : super(tolerance: _spring.tolerance);

  final SpringSimulation _spring;

  /// How far past closed, in the controller's units.
  double past = 0;

  @override
  double x(double time) {
    final x = _spring.x(time);
    past = x < 0 ? -x : 0;
    return x;
  }

  @override
  double dx(double time) => _spring.dx(time);

  @override
  bool isDone(double time) => _spring.isDone(time);
}

class _HeldAfterPop extends Animatable<double> {
  _HeldAfterPop(this.route, this.fade);

  final NowPlayingRoute route;
  final Animatable<double> fade;

  @override
  double transform(double t) => fade.transform(route._poppedAt ?? t);
}

class _HandoffContent extends Animatable<double> {
  _HandoffContent(this.route);

  final NowPlayingRoute route;

  @override
  double transform(double t) =>
      route._openLinear ? (t / 0.5).clamp(0.0, 1.0) : 1;
}

class _Landing extends Animatable<double> {
  _Landing(this.route);

  final NowPlayingRoute route;

  @override
  double transform(double t) =>
      route._dismissTarget == null ? 0 : route._dismissProgress;
}

class _SurfaceContent extends Animatable<double> {
  _SurfaceContent(this.route);

  final NowPlayingRoute route;

  @override
  double transform(double t) => route._contentShown(t);
}

/// Feeds Android's predictive back to the player route while it is the
/// current route of the root navigator. The app keeps the general
/// predictive back page transition off (flutter#152323), so only this
/// route previews its pop.
class _PlayerBackGesture with WidgetsBindingObserver {
  _PlayerBackGesture(this.route);

  final NowPlayingRoute route;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) =>
      route._startBackGesture(backEvent);

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      route._updateBackGesture(backEvent);

  @override
  void handleCommitBackGesture() => route._commitBackGesture();

  @override
  void handleCancelBackGesture() => route._cancelBackGesture();
}

/// Hands the player's page its route for [NowPlayingRoute.maybeOf].
class _NowPlayingRouteScope extends InheritedWidget {
  const _NowPlayingRouteScope({required this.route, required super.child});

  final NowPlayingRoute route;

  @override
  bool updateShouldNotify(_NowPlayingRouteScope oldWidget) =>
      route != oldWidget.route;
}

/// Routes vertical drags to [NowPlayingRoute]. Scrollables inside [child]
/// still win the gesture arena, so this only fires on non-scrolling regions
/// (app bar, artwork, tab bar).
class _RouteDragRegion extends StatelessWidget {
  final NowPlayingRoute route;
  final Widget child;

  const _RouteDragRegion({required this.route, required this.child});

  @override
  Widget build(BuildContext context) {
    final pageHeight = MediaQuery.sizeOf(context).height;
    return GestureDetector(
      onVerticalDragStart: (_) => route.startDrag(),
      onVerticalDragUpdate: (details) => route.updateDrag(details, pageHeight),
      onVerticalDragEnd: (details) => route.endDrag(details, pageHeight),
      onVerticalDragCancel: route.cancelDrag,
      child: child,
    );
  }
}

/// Marks a live upward-drag preview of [NowPlayingScreen] so its static
/// artwork slot hides cleanly without clipping surrounding text.
class NowPlayingPreviewScope extends InheritedWidget {
  const NowPlayingPreviewScope({
    super.key,
    required this.hideArtwork,
    required super.child,
  });

  final bool hideArtwork;

  @override
  bool updateShouldNotify(NowPlayingPreviewScope oldWidget) =>
      hideArtwork != oldWidget.hideArtwork;
}

/// Shared by [MainShell] (Material phone mode) so [MiniPlayer] and
/// [NowPlayingRoute] treat the mini player and bottom navigation bar as one
/// seamless translucent glass surface with zero border between them.
class MaterialBottomChromeScope extends InheritedWidget {
  const MaterialBottomChromeScope({
    super.key,
    required this.chromeBounds,
    required this.navIconsBuilder,
    required this.blurEnabled,
    required super.child,
  });

  final Rect? Function() chromeBounds;
  final WidgetBuilder navIconsBuilder;
  final bool blurEnabled;

  static MaterialBottomChromeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MaterialBottomChromeScope>();

  @override
  bool updateShouldNotify(MaterialBottomChromeScope oldWidget) =>
      blurEnabled != oldWidget.blurEnabled;
}

/// Signals to [NowPlayingScreen] on the exact frames where [NowPlayingRoute]
/// is painting both the opaque morphing sheet and the in-sheet full-bleed
/// cover, so the page's own backdrop never hides while the sheet is absent.
class _NowPlayingMorphScope extends InheritedWidget {
  const _NowPlayingMorphScope({
    required this.inSheetFullBleed,
    required super.child,
  });

  final bool inSheetFullBleed;

  @override
  bool updateShouldNotify(_NowPlayingMorphScope oldWidget) =>
      inSheetFullBleed != oldWidget.inSheetFullBleed;
}
