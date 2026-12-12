import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye_neo/l10n/l10n.dart';
import 'package:mornye_neo/providers/music_player_provider.dart';
import 'package:mornye_neo/services/cast_output.dart';
import 'package:mornye_neo/services/link/features/link_connect_devices.dart';
import 'package:mornye_neo/services/playback_automation.dart';
import 'package:mornye_neo/widgets/app_icon.dart';
import 'package:mornye_neo/widgets/audio_output_button.dart';

/// The Bluetooth or AirPlay device music plays on, null on this phone's own
/// speaker, on a wire and where the platform lists no devices.
final wirelessOutputNameProvider = StreamProvider.autoDispose<String?>((ref) {
  final mobile =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  return mobile ? wirelessOutputNames() : const Stream.empty();
});

/// "Playing on (device)" for a Cast receiver or a wireless speaker, in the
/// row under the player's actions that names the playback route. [idle]
/// shows while this phone's own output plays.
class PlaybackRouteLabel extends ConsumerWidget {
  const PlaybackRouteLabel({
    super.key,
    required this.color,
    this.style,
    this.glyphSize = 16,
    this.idle,
    this.output,
  });

  final Color color;

  /// The text style, drawn in [color].
  final TextStyle? style;
  final double glyphSize;
  final Widget? idle;

  /// The Cast session; [CastOutput.instance] when null.
  final CastOutput? output;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wireless = ref.watch(wirelessOutputNameProvider).value;
    final output = this.output ?? CastOutput.instance;
    return ListenableBuilder(
      listenable: output,
      builder: (context, _) {
        // A receiver plays in this phone's place, whatever is paired.
        final receiver = output.connected ? output.deviceName?.trim() : null;
        final casting = receiver != null && receiver.isNotEmpty;
        final name = casting ? receiver : wireless;
        if (name == null) return idle ?? const SizedBox.shrink();
        return Row(
          key: const ValueKey('playback-route'),
          mainAxisSize: MainAxisSize.min,
          children: [
            // The audio output button's own glyphs, which sits above.
            if (casting)
              AppIcon(Icons.cast_connected, size: glyphSize, color: color)
            else
              systemOutputGlyph(context, size: glyphSize, color: color),
            SizedBox(width: glyphSize * 0.375),
            Flexible(
              child: Text(
                context.l10n.linkPlayingOn(name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style?.copyWith(color: color) ?? TextStyle(color: color),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Where the music plays, named in the player's toolbar in place of a plain
/// "Now playing" title: the Cast receiver or wireless speaker that has the
/// sound, the paired computer driving this phone, or this phone itself.
class PlaybackDeviceTitle extends ConsumerWidget {
  const PlaybackDeviceTitle({super.key, this.style, this.output});

  final TextStyle? style;

  /// The Cast session; [CastOutput.instance] when null.
  final CastOutput? output;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remote = ref.watch(activeRemotePlaybackProvider);
    final linked = ref.watch(linkActiveConnectDeviceNameProvider);
    final wireless = ref.watch(wirelessOutputNameProvider).value;
    final output = this.output ?? CastOutput.instance;
    return ListenableBuilder(
      listenable: output,
      builder: (context, _) {
        final receiver = output.connected ? output.deviceName?.trim() : null;
        final name = receiver != null && receiver.isNotEmpty
            ? receiver
            : remote != null
            ? (linked ?? remote.name)
            : wireless ?? context.l10n.linkThisPhone;
        return Text(
          context.l10n.linkPlayingOn(name),
          key: const ValueKey('playback-device-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: style,
        );
      },
    );
  }
}
