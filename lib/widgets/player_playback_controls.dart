import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_3_expressive/material_3_expressive.dart' show M3ETheme;
import 'package:mornye_neo/controllers/player_metadata_controller.dart';
import 'package:mornye_neo/l10n/l10n.dart';
import 'package:mornye_neo/models/settings.dart';
import 'package:mornye_neo/providers/music_player_provider.dart';
import 'package:mornye_neo/providers/settings_provider.dart';
import 'package:mornye_neo/services/link/link_source_names.dart';
import 'package:mornye_neo/theme/app_motion.dart';
import 'package:mornye_neo/theme/app_tokens.dart';
import 'package:mornye_neo/theme/material_expressive.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/utils/audio_quality_badge_policy.dart';
import 'package:mornye_neo/utils/playback_seek_preview.dart';
import 'package:mornye_neo/utils/string_utils.dart';
import 'package:mornye_neo/widgets/app_icon.dart';
import 'package:mornye_neo/widgets/app_icon_button.dart';
import 'package:mornye_neo/widgets/app_loading_indicator.dart';
import 'package:mornye_neo/widgets/audio_info_sheet.dart';
import 'package:mornye_neo/widgets/automix_status_badge.dart';
import 'package:mornye_neo/widgets/expressive_button_group.dart';
import 'package:mornye_neo/widgets/expressive_icon_button.dart';
import 'package:mornye_neo/widgets/expressive_playback_transport.dart';
import 'package:mornye_neo/widgets/lossless_mark.dart';
import 'package:mornye_neo/widgets/mornye_neo_playback_button.dart';
import 'package:mornye_neo/widgets/mornye_neo_playback_time.dart';
import 'package:mornye_neo/widgets/mornye_neo_player_slider.dart';
import 'package:mornye_neo/widgets/playback_seek_slider.dart';
import 'package:mornye_neo/widgets/playback_tempo_sheet.dart';
import 'package:mornye_neo/widgets/playback_time_builder.dart';
import 'package:mornye_neo/widgets/player_kinds/player_kind_state.dart';
import 'package:mornye_neo/widgets/player_kinds/player_kind_widgets.dart';
import 'package:mornye_neo/widgets/player_timeline_pill.dart';

const _mornyeTimelinePadding = 28.0;

/// Shuffle and repeat in the desktop player, drawn as large as the
/// reference app's.
const _desktopModeIconSize = 24.0;

/// Mornye Neo's times drop to the plate's text line, except beside the
/// desktop's plain label.
Widget _mornyeClock(Widget time, {required bool plain}) =>
    plain ? time : MornyeNeoTimelineText(child: time);

class PlayerPlaybackControls extends ConsumerWidget {
  final String mediaId;
  final Duration duration;
  final PlaybackSeekPreview seekPreview;
  final ColorScheme colorScheme;
  final PlayerMetadataController metadata;
  final bool compact;
  final double transportTopPadding;

  /// The timeline, its times and the transport span the full width with no
  /// side insets, lining up with the artwork above.
  final bool edgeAligned;

  /// Material puts shuffle and repeat beside the transport unless the layout
  /// shows them elsewhere, as the phone player's [PlayerPlaybackModeToolbar].
  final bool showPlaybackModes;

  const PlayerPlaybackControls({
    super.key,
    required this.mediaId,
    required this.duration,
    required this.seekPreview,
    required this.colorScheme,
    required this.metadata,
    this.compact = false,
    this.transportTopPadding = 16,
    this.edgeAligned = false,
    this.showPlaybackModes = true,
    this.kind = MediaKind.song,
  });

  /// What plays. A station shows a Live mark in place of the timeline and
  /// changes station with previous and next; an episode or audiobook file
  /// skips by seconds beside play, with previous and next at the ends.
  final MediaKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(musicPlayerControllerProvider);
    final mornye = context.isMornye;
    final isPlaying = ref.watch(playbackPlayingProvider);
    final isLoading = ref.watch(playbackLoadingProvider);
    final l10n = context.l10n;
    final live = kind.isLive;
    final spoken = kind.isSpoken;
    final chapters = spoken && ref.watch(playerChaptersProvider).isNotEmpty;
    final skip = spoken ? watchSkipSeconds(ref) : null;
    final previousTooltip = playerPreviousTooltip(
      l10n,
      kind,
      chapters: chapters,
    );
    final nextTooltip = playerNextTooltip(l10n, kind, chapters: chapters);
    // Mornye Neo's desktop player keeps a compact transport, with shuffle
    // and repeat at the timeline's ends; its phone player has them in the queue.
    final desktopMornye = mornye && edgeAligned;
    final showModes =
        kind.isSong && showPlaybackModes && (!mornye || edgeAligned);
    final skipSize = desktopMornye ? 30.0 : 40.0;
    final playPauseSize = desktopMornye
        ? (isPlaying ? 34.0 : 32.0)
        : compact
        ? (isPlaying ? 44.0 : 40.0)
        : (isPlaying ? 60.0 : 54.0);
    // The desktop times are faint, white at 31% in the reference app.
    final timeStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: desktopMornye ? 10 : null,
      color: desktopMornye
          ? colorScheme.onSurface.withValues(alpha: 0.31)
          : colorScheme.onSurfaceVariant,
    );
    // Time runs left to right in every language: the timeline and the
    // transport keep their order in right-to-left layouts, as Material and
    // Apple's guidelines ask for media controls.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          // A station has no length to seek in or count down.
          if (live)
            SizedBox(
              key: const ValueKey('player-live-row'),
              height: mornye ? 44 : 56,
              child: Center(
                child: PlayerLiveMark(color: colorScheme.onSurfaceVariant),
              ),
            )
          else
            // Position ticks repaint only the timeline.
            RepaintBoundary(
              child: ValueListenableBuilder<Duration?>(
                valueListenable: seekPreview,
                builder: (context, preview, _) => Consumer(
                  builder: (context, ref, quality) {
                    final visible = TickerMode.valuesOf(context).enabled;
                    final position = visible
                        ? ref.watch(playbackPositionProvider)
                        : ref.read(playbackPositionProvider);
                    final playback = visible
                        ? ref.watch(playbackStateProvider).value
                        : ref.read(playbackStateProvider).value;
                    return Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: edgeAligned
                            ? 0
                            : mornye
                            ? _mornyeTimelinePadding
                            : 16,
                      ),
                      child: Column(
                        children: [
                          SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 4,
                              activeTrackColor: mornye
                                  ? colorScheme.onSurface
                                  : colorScheme.primary,
                              // Material matches the volume slider's M3 inactive
                              // track below it.
                              inactiveTrackColor: mornye
                                  ? colorScheme.onSurface.withValues(
                                      alpha: 0.18,
                                    )
                                  : colorScheme.secondaryContainer,
                              thumbColor: mornye
                                  ? colorScheme.onSurface
                                  : colorScheme.primary,
                              // A 7dp thumb was hard to grab; 10dp with a 24dp overlay
                              // gives the drag gesture a full-size target.
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 10,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 24,
                              ),
                            ),
                            child: PlaybackSeekSlider(
                              key: ValueKey(mediaId),
                              position: position,
                              duration: duration,
                              onSeek: controller.seek,
                              preview: seekPreview,
                              playing: isPlaying && !isLoading,
                              edgeAligned: edgeAligned,
                            ),
                          ),
                          if (!mornye) const SizedBox(height: 8),
                          // Mornye Neo sets the times and the pill between them
                          // close under the track, inside its touch band.
                          Transform.translate(
                            offset: Offset(
                              0,
                              mornye ? -mornyeTimelineLineLift : 0,
                            ),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: edgeAligned
                                    ? 0
                                    : mornye
                                    ? MornyeNeoPlayerSlider.horizontalInset
                                    : 12,
                              ),
                              child: PlaybackTimeBuilder(
                                key: ValueKey(mediaId),
                                position: position,
                                duration: duration,
                                playback: playback,
                                preview: preview,
                                builder: (context, elapsedSeconds) => Stack(
                                  alignment: mornye
                                      ? AlignmentDirectional.topCenter
                                      : Alignment.center,
                                  children: [
                                    Row(
                                      children: [
                                        if (mornye)
                                          _mornyeClock(
                                            plain: desktopMornye,
                                            MornyeNeoPlaybackTime(
                                              key: ValueKey('elapsed:$mediaId'),
                                              seconds: elapsedSeconds,
                                              style: timeStyle,
                                              hours: spoken,
                                            ),
                                          )
                                        else
                                          Text(
                                            spoken
                                                ? formatPlayerClock(
                                                    elapsedSeconds,
                                                  )
                                                : formatClock(elapsedSeconds),
                                            maxLines: 1,
                                            style: timeStyle,
                                          ),
                                        const Spacer(),
                                        if (mornye)
                                          _mornyeClock(
                                            plain: desktopMornye,
                                            MornyeNeoPlaybackTime(
                                              key: ValueKey(
                                                'remaining:$mediaId',
                                              ),
                                              // Subtract whole seconds so both labels roll together,
                                              // even when the track duration includes milliseconds.
                                              seconds:
                                                  (duration.inSeconds -
                                                          elapsedSeconds)
                                                      .clamp(
                                                        0,
                                                        duration.inSeconds,
                                                      ),
                                              remaining: true,
                                              style: timeStyle,
                                              hours: spoken,
                                            ),
                                          )
                                        else
                                          Text(
                                            spoken
                                                ? formatPlayerClock(
                                                    duration.inSeconds,
                                                  )
                                                : formatClock(
                                                    duration.inSeconds,
                                                  ),
                                            maxLines: 1,
                                            style: timeStyle,
                                          ),
                                      ],
                                    ),
                                    // Centred in the row itself, so the quality
                                    // pill keeps one spot as the clocks grow
                                    // or roll.
                                    ?quality,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                  // Talk has no audio format to show here and no AutoMix; its
                  // speed takes the place, always in reach.
                  child: spoken
                      ? PlayerSpeedChip(colorScheme: colorScheme)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: _QualityBadge(
                                    metadata: metadata,
                                    colorScheme: colorScheme,
                                    plain: desktopMornye,
                                  ),
                                ),
                                PlaybackTempoBadge(colorScheme: colorScheme),
                              ],
                            ),
                            // Mornye Neo's pills sit at the top of their touch
                            // target: the status goes right under them.
                            Transform.translate(
                              offset: Offset(
                                0,
                                mornye ? mornyeTimelineLineHeight - 44 : 0,
                              ),
                              child: const AutoMixStatusBadge(),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          SizedBox(
            height: desktopMornye
                ? 0
                : compact
                ? 8
                : transportTopPadding + (mornye ? 0 : 8),
          ),
          // The reference app sets previous and next 87 pt either side of
          // play, whatever the timeline's width, with the modes' glyphs
          // 5 pt inside its ends.
          if (desktopMornye && showModes && !spoken)
            // The buttons' glyphs hang from their top padding, so the row
            // moves up rather than shrinking.
            Transform.translate(
              offset: const Offset(0, -3.5),
              child: SizedBox(
                height: 37,
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Transform.translate(
                        offset: const Offset(-7, 0),
                        child: PlayerPlaybackModeButton(
                          mode: PlayerPlaybackMode.shuffle,
                          colorScheme: colorScheme,
                          mornyeIconSize: _desktopModeIconSize,
                          dimWhenOff: true,
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Transform.translate(
                        offset: const Offset(6.5, 0),
                        child: PlayerPlaybackModeButton(
                          mode: PlayerPlaybackMode.repeat,
                          colorScheme: colorScheme,
                          mornyeIconSize: _desktopModeIconSize,
                          dimWhenOff: true,
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(-87, 0),
                      child: MornyeNeoPlaybackButton(
                        icon: CupertinoIcons.backward_fill,
                        color: colorScheme.onSurface,
                        iconSize: skipSize,
                        tooltip: previousTooltip,
                        onPressed: controller.previous,
                      ),
                    ),
                    MornyeNeoPlaybackButton(
                      icon: isPlaying
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      tooltip: isPlaying
                          ? context.l10n.actionPause
                          : context.l10n.tooltipPlay,
                      color: colorScheme.onSurface,
                      iconSize: playPauseSize,
                      padding: EdgeInsets.all((44 - playPauseSize) / 2),
                      loading: isLoading,
                      onPressed: () => controller.togglePlayPause(isPlaying),
                    ),
                    Transform.translate(
                      offset: const Offset(87, 0),
                      child: MornyeNeoPlaybackButton(
                        icon: CupertinoIcons.forward_fill,
                        color: colorScheme.onSurface,
                        iconSize: skipSize,
                        tooltip: nextTooltip,
                        onPressed: controller.next,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (!mornye && materialExpressiveEnabled(context))
            Padding(
              padding: EdgeInsets.symmetric(horizontal: edgeAligned ? 0 : 16),
              child: ExpressivePlaybackTransport(
                colorScheme: colorScheme,
                playing: isPlaying,
                loading: isLoading,
                compact: compact,
                // Shuffle and repeat line up with the timeline's ends. Without
                // them, the full-size transport spans the timeline alone.
                fill:
                    edgeAligned ||
                    ((!showPlaybackModes || !kind.isSong) && !compact),
                playTooltip: isPlaying
                    ? context.l10n.actionPause
                    : context.l10n.tooltipPlay,
                previousTooltip: skip == null
                    ? previousTooltip
                    : l10n.playerSkipBack(skip.back),
                nextTooltip: skip == null
                    ? nextTooltip
                    : l10n.playerSkipForward(skip.forward),
                onPlayPause: () => controller.togglePlayPause(isPlaying),
                onPrevious: spoken ? controller.skipBack : controller.previous,
                onNext: spoken ? controller.skipForward : controller.next,
                previousIcon: skip == null
                    ? null
                    : SkipSecondsIcon(seconds: skip.back, forward: false),
                nextIcon: skip == null
                    ? null
                    : SkipSecondsIcon(seconds: skip.forward, forward: true),
                leading: showModes
                    ? PlayerPlaybackModeButton(
                        mode: PlayerPlaybackMode.shuffle,
                        colorScheme: colorScheme,
                      )
                    : spoken
                    ? ExpressiveIconButton(
                        foregroundColor: colorScheme.onSurfaceVariant,
                        tooltip: previousTooltip,
                        icon: const Icon(Icons.skip_previous),
                        onPressed: controller.previous,
                      )
                    : null,
                trailing: showModes
                    ? PlayerPlaybackModeButton(
                        mode: PlayerPlaybackMode.repeat,
                        colorScheme: colorScheme,
                      )
                    : spoken
                    ? ExpressiveIconButton(
                        foregroundColor: colorScheme.onSurfaceVariant,
                        tooltip: nextTooltip,
                        icon: const Icon(Icons.skip_next),
                        onPressed: controller.next,
                      )
                    : null,
              ),
            )
          else
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: mornye && !edgeAligned ? (compact ? 16 : 32) : 0,
              ),
              child: Row(
                // Edge to edge, the shuffle and repeat buttons line up with
                // the timeline's ends.
                mainAxisAlignment: edgeAligned
                    ? MainAxisAlignment.spaceBetween
                    : MainAxisAlignment.spaceEvenly,
                children: [
                  if (showModes)
                    PlayerPlaybackModeButton(
                      mode: PlayerPlaybackMode.shuffle,
                      colorScheme: colorScheme,
                    ),
                  // Previous and next stay at the row's ends, smaller, and
                  // move by chapter when the item has chapters.
                  if (spoken && mornye)
                    MornyeNeoPlaybackButton(
                      icon: CupertinoIcons.backward_fill,
                      color: colorScheme.onSurfaceVariant,
                      iconSize: skipSize * 0.6,
                      tooltip: previousTooltip,
                      onPressed: controller.previous,
                    )
                  else if (spoken)
                    ExpressiveIconButton(
                      foregroundColor: colorScheme.onSurfaceVariant,
                      tooltip: previousTooltip,
                      icon: const Icon(Icons.skip_previous),
                      onPressed: controller.previous,
                    ),
                  if (skip != null && mornye)
                    MornyeNeoPlaybackButton(
                      icon: SkipSecondsIcon.cupertinoGlyph(
                        skip.back,
                        forward: false,
                      ),
                      color: colorScheme.onSurface,
                      iconSize: skipSize * 0.85,
                      tooltip: l10n.playerSkipBack(skip.back),
                      onPressed: controller.skipBack,
                    )
                  else if (skip != null)
                    ExpressiveIconButton(
                      iconSize: 40,
                      foregroundColor: colorScheme.onSurface,
                      tooltip: l10n.playerSkipBack(skip.back),
                      icon: SkipSecondsIcon(seconds: skip.back, forward: false),
                      onPressed: controller.skipBack,
                    )
                  else if (mornye)
                    MornyeNeoPlaybackButton(
                      icon: CupertinoIcons.backward_fill,
                      color: colorScheme.onSurface,
                      iconSize: skipSize,
                      tooltip: previousTooltip,
                      onPressed: controller.previous,
                    )
                  else
                    ExpressiveIconButton(
                      iconSize: 44,
                      foregroundColor: colorScheme.onSurface,
                      tooltip: previousTooltip,
                      icon: const Icon(Icons.skip_previous),
                      onPressed: controller.previous,
                    ),
                  if (mornye)
                    MornyeNeoPlaybackButton(
                      icon: isPlaying
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      tooltip: isPlaying
                          ? context.l10n.actionPause
                          : context.l10n.tooltipPlay,
                      color: colorScheme.onSurface,
                      iconSize: playPauseSize,
                      // A smaller play glyph keeps the same 68dp touch target and
                      // does not move the timeline, artwork or adjacent buttons.
                      padding: EdgeInsets.all((68 - playPauseSize) / 2),
                      loading: isLoading,
                      onPressed: () => controller.togglePlayPause(isPlaying),
                    )
                  else
                    ExpressiveIconButton(
                      size: 68,
                      iconSize: 44,
                      selected: isPlaying,
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      tooltip: isPlaying
                          ? context.l10n.actionPause
                          : context.l10n.tooltipPlay,
                      icon: isLoading
                          ? AppLoadingIndicator(
                              color: colorScheme.onSurfaceVariant,
                            )
                          : Icon(isPlaying ? Icons.pause : Icons.play_arrow),
                      onPressed: isLoading
                          ? null
                          : () => controller.togglePlayPause(isPlaying),
                    ),
                  if (skip != null && mornye)
                    MornyeNeoPlaybackButton(
                      icon: SkipSecondsIcon.cupertinoGlyph(
                        skip.forward,
                        forward: true,
                      ),
                      color: colorScheme.onSurface,
                      iconSize: skipSize * 0.85,
                      tooltip: l10n.playerSkipForward(skip.forward),
                      onPressed: controller.skipForward,
                    )
                  else if (skip != null)
                    ExpressiveIconButton(
                      iconSize: 40,
                      foregroundColor: colorScheme.onSurface,
                      tooltip: l10n.playerSkipForward(skip.forward),
                      icon: SkipSecondsIcon(
                        seconds: skip.forward,
                        forward: true,
                      ),
                      onPressed: controller.skipForward,
                    )
                  else if (mornye)
                    MornyeNeoPlaybackButton(
                      icon: CupertinoIcons.forward_fill,
                      color: colorScheme.onSurface,
                      iconSize: skipSize,
                      tooltip: nextTooltip,
                      onPressed: controller.next,
                    )
                  else
                    ExpressiveIconButton(
                      iconSize: 44,
                      foregroundColor: colorScheme.onSurface,
                      tooltip: nextTooltip,
                      icon: const Icon(Icons.skip_next),
                      onPressed: controller.next,
                    ),
                  if (spoken && mornye)
                    MornyeNeoPlaybackButton(
                      icon: CupertinoIcons.forward_fill,
                      color: colorScheme.onSurfaceVariant,
                      iconSize: skipSize * 0.6,
                      tooltip: nextTooltip,
                      onPressed: controller.next,
                    )
                  else if (spoken)
                    ExpressiveIconButton(
                      foregroundColor: colorScheme.onSurfaceVariant,
                      tooltip: nextTooltip,
                      icon: const Icon(Icons.skip_next),
                      onPressed: controller.next,
                    ),
                  if (showModes)
                    PlayerPlaybackModeButton(
                      mode: PlayerPlaybackMode.repeat,
                      colorScheme: colorScheme,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

enum PlayerPlaybackMode { autoplay, repeat, shuffle }

/// The state and action of [mode], watched by the button that shows it.
({bool selected, IconData icon, String tooltip, VoidCallback onPressed})
_watchPlaybackMode(
  BuildContext context,
  WidgetRef ref,
  PlayerPlaybackMode mode,
) {
  final controller = ref.read(musicPlayerControllerProvider);
  late final bool selected;
  late final IconData icon;
  late final String tooltip;
  late final VoidCallback onPressed;
  switch (mode) {
    case PlayerPlaybackMode.autoplay:
      selected = ref.watch(
        settingsProvider.select((settings) => settings.autoplay),
      );
      icon = Icons.all_inclusive;
      tooltip = selected ? context.l10n.autoplayOn : context.l10n.autoplayOff;
      onPressed = () =>
          ref.read(settingsProvider.notifier).setAutoplay(!selected);
    case PlayerPlaybackMode.shuffle:
      selected = ref.watch(
        playbackStateProvider.select(
          (state) => state.value?.shuffleMode == AudioServiceShuffleMode.all,
        ),
      );
      icon = Icons.shuffle;
      tooltip = selected
          ? context.l10n.nowPlayingShuffleOn
          : context.l10n.nowPlayingPlayInOrder;
      onPressed = () => controller.setShuffle(!selected);
    case PlayerPlaybackMode.repeat:
      final repeatMode = ref.watch(
        playbackStateProvider.select(
          (state) => state.value?.repeatMode ?? AudioServiceRepeatMode.none,
        ),
      );
      selected = repeatMode != AudioServiceRepeatMode.none;
      icon = repeatMode == AudioServiceRepeatMode.one
          ? Icons.repeat_one
          : Icons.repeat;
      tooltip = switch (repeatMode) {
        AudioServiceRepeatMode.one => context.l10n.nowPlayingRepeatOne,
        AudioServiceRepeatMode.none => context.l10n.nowPlayingRepeatOff,
        _ => context.l10n.nowPlayingRepeatAll,
      };
      onPressed = () => controller.setRepeatMode(switch (repeatMode) {
        AudioServiceRepeatMode.none => AudioServiceRepeatMode.all,
        AudioServiceRepeatMode.all => AudioServiceRepeatMode.one,
        _ => AudioServiceRepeatMode.none,
      });
  }
  return (
    selected: selected,
    icon: icon,
    tooltip: tooltip,
    onPressed: onPressed,
  );
}

/// Queue and transport buttons share behavior while keeping independent watches.
class PlayerPlaybackModeButton extends ConsumerWidget {
  const PlayerPlaybackModeButton({
    super.key,
    required this.mode,
    required this.colorScheme,
    this.secondary = false,
    this.size = 48,
    this.iconSize = 24,
    this.mornyeIconSize = 20,
    this.dimWhenOff = false,
    this.enabled = true,
  });

  final PlayerPlaybackMode mode;
  final ColorScheme colorScheme;
  final bool secondary;

  /// Material only: the button's height and width.
  final double size;
  final double iconSize;

  /// The glyph's size in Mornye Neo, which keeps the plain icon button.
  final double mornyeIconSize;

  /// Mornye Neo only: an off mode draws at 55%, as the reference app's desktop
  /// player draws it.
  final bool dimWhenOff;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:selected, :icon, :tooltip, onPressed: toggle) = _watchPlaybackMode(
      context,
      ref,
      mode,
    );
    final onPressed = enabled ? toggle : null;
    if (context.isMornye) {
      // Plain over the player's backdrop; a fill marks the active mode, as
      // on the capsule.
      return Semantics(
        toggled: selected,
        child: AppIconButton(
          tooltip: tooltip,
          iconSize: mornyeIconSize,
          isSelected: selected,
          color: dimWhenOff && !selected
              ? colorScheme.onSurface.withValues(alpha: 0.55)
              : colorScheme.onSurface,
          style: selected
              ? IconButton.styleFrom(
                  backgroundColor: colorScheme.onSurface.withValues(
                    alpha: 0.18,
                  ),
                )
              : null,
          icon: AppIcon(icon),
          onPressed: onPressed,
        ),
      );
    }
    return ExpressiveIconButton(
      size: size,
      iconSize: iconSize,
      selected: selected,
      tooltip: tooltip,
      icon: Icon(icon),
      // Each fill takes its own content role: primary on primaryContainer
      // turns white on light gray with a neutral cover scheme.
      foregroundColor: selected
          ? (secondary
                ? colorScheme.onSecondaryContainer
                : colorScheme.onPrimaryContainer)
          : colorScheme.onSurfaceVariant,
      backgroundColor: selected
          ? (secondary
                ? colorScheme.secondaryContainer
                : colorScheme.primaryContainer)
          : null,
      onPressed: onPressed,
    );
  }
}

/// Shuffle and repeat as one connected button group in the Material phone
/// player's footer: round outer ends, small inner corners and a hairline
/// gap, like the Library toolbar. A selected segment fills its own shape
/// instead of morphing, and a pressed one widens while the other yields.
class PlayerPlaybackModeToolbar extends StatefulWidget {
  const PlayerPlaybackModeToolbar({super.key, required this.colorScheme});

  /// Width of each segment at rest; the footer's lone buttons match it.
  static const segmentWidth = 56.0;

  final ColorScheme colorScheme;

  @override
  State<PlayerPlaybackModeToolbar> createState() =>
      _PlayerPlaybackModeToolbarState();
}

class _PlayerPlaybackModeToolbarState extends State<PlayerPlaybackModeToolbar>
    with ExpressivePressSquish {
  static const _segmentWidth = PlayerPlaybackModeToolbar.segmentWidth;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final height = tokens.minTouchTarget;
    final outer = Radius.circular(height / 2);
    final inner = Radius.circular(tokens.radiusThumb);
    final expressive = materialExpressiveEnabled(context);
    Widget slot(int index, PlayerPlaybackMode mode, BorderRadiusGeometry ends) {
      final pressed = pressedIndex;
      final width = !expressive || pressed == null
          ? _segmentWidth
          : _segmentWidth *
                (pressed == index ? 1 + squishRatio : 1 - squishRatio);
      final motion = pressMotion;
      return pressSlot(
        index,
        TweenAnimationBuilder<double>(
          tween: Tween(end: width),
          duration: motion.duration,
          curve: motion.curve,
          builder: (context, width, segment) =>
              SizedBox(width: width, height: height, child: segment),
          child: _PlaybackModeSegment(
            mode: mode,
            colorScheme: widget.colorScheme,
            borderRadius: ends,
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        slot(
          0,
          PlayerPlaybackMode.shuffle,
          BorderRadiusDirectional.horizontal(start: outer, end: inner),
        ),
        SizedBox(width: M3ETheme.of(context).buttonGroupTheme.connectedGap),
        slot(
          1,
          PlayerPlaybackMode.repeat,
          BorderRadiusDirectional.horizontal(start: inner, end: outer),
        ),
      ],
    );
  }
}

class _PlaybackModeSegment extends ConsumerWidget {
  const _PlaybackModeSegment({
    required this.mode,
    required this.colorScheme,
    required this.borderRadius,
  });

  final PlayerPlaybackMode mode;
  final ColorScheme colorScheme;
  final BorderRadiusGeometry borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:selected, :icon, :tooltip, :onPressed) = _watchPlaybackMode(
      context,
      ref,
      mode,
    );
    final shape = RoundedRectangleBorder(borderRadius: borderRadius);
    final motion = AppMotion.effectsFast(
      context,
      AppMotionSpec(
        MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        Curves.easeOut,
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: selected ? 1 : 0),
          duration: motion.duration,
          curve: motion.curve,
          builder: (context, fill, _) => Material(
            color: Color.lerp(
              colorScheme.surfaceContainerHigh,
              colorScheme.primaryContainer,
              fill,
            ),
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: shape,
              onTap: onPressed,
              child: Center(
                child: AppIcon(
                  icon,
                  size: 24,
                  color: Color.lerp(
                    colorScheme.onSurfaceVariant,
                    colorScheme.onPrimaryContainer,
                    fill,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QualityBadge extends ConsumerWidget {
  final PlayerMetadataController metadata;
  final ColorScheme colorScheme;

  /// The desktop player's plain 10 pt label, with no plate behind it.
  final bool plain;

  const _QualityBadge({
    required this.metadata,
    required this.colorScheme,
    this.plain = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The Library's Simple label mode shortens this line as well.
    final simple = ref.watch(
      settingsProvider.select(
        (s) =>
            s.libraryQualityLabelMode == AppSettings.libraryQualityLabelSimple,
      ),
    );
    return ListenableBuilder(
      listenable: metadata,
      builder: (context, _) => _buildBadge(context, simple: simple),
    );
  }

  Widget _buildBadge(BuildContext context, {required bool simple}) {
    final mornye = context.isMornye;
    // Mornye Neo names a lossless tier in a small plate (Lossless, Hi-Res
    // Lossless); its bit depth and sample rate are one tap away in the Audio
    // info sheet. Any other format keeps its figures.
    final word = metadata.simpleQualityLabel;
    final tier = word == simpleQualityLossless || word == simpleQualityHiRes;
    final text = mornye && tier
        ? playerQualityBadgeLabel(word)
        : simple
        ? word
        : metadata.qualityLabel;
    if (text == null || text.isEmpty) return const SizedBox.shrink();
    final radius = BorderRadius.circular(mornye ? 6 : 20);
    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: plain
            ? 4
            : mornye
            ? 8
            : 10,
        vertical: plain
            ? 0
            : mornye
            ? 3
            : 5,
      ),
      decoration: BoxDecoration(
        color: plain
            ? null
            : mornye
            ? colorScheme.onSurface.withValues(alpha: 0.10)
            : colorScheme.surfaceContainerHigh,
        borderRadius: radius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mornye && tier)
            LosslessMark(
              size: plain ? 10 : 11,
              color: colorScheme.onSurfaceVariant,
            )
          else
            AppIcon.adaptive(
              Icons.graphic_eq,
              size: mornye ? 13 : 14,
              color: colorScheme.onSurfaceVariant,
            ),
          SizedBox(width: mornye ? 5 : 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: plain ? 10 : 12,
                fontWeight: mornye ? FontWeight.w500 : null,
                color: colorScheme.onSurfaceVariant,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
    final label = context.l10n.audioInfoTitle;
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: () => showAudioInfoSheet(
              context,
              metadata: metadata,
              linkSources: ProviderScope.containerOf(
                context,
                listen: false,
              ).read(linkSourceNamesProvider),
            ),
            // A pointer needs no 44 pt band; the plain label stays on its line.
            child: plain ? badge : PlayerTimelinePillBox(child: badge),
          ),
        ),
      ),
    );
  }
}
