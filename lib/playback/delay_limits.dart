import 'package:playback_core/playback_core.dart';

import 'aether_backend.dart';
import 'html_video_backend.dart';
import 'media3_player_backend.dart';
import 'media_kit_player_backend.dart';

/// How far ExoPlayer moves subtitles either way (SubtitleOffsetPolicy.kt).
const subtitleDelayLimitSeconds = 600.0;

/// The same for subtitles inside the film's own file. ExoPlayer reads those
/// along with the picture: further than this, the line wanted is either not
/// loaded yet or already gone, and nothing would show.
const embeddedSubtitleDelayLimitSeconds = 10.0;

/// The range [backend] honors for a delay, or null when it cant offset this
/// track at all. Either bound being null means it takes anything.
///
/// Aether has its own subtitle overlay to shift but no say over AVFoundation
/// audio timing.
(double?, double?)? delayLimitsFor(
  PlayerBackend? backend, {
  required bool audio,
  bool embedded = false,
}) {
  if (backend is MediaKitPlayerBackend) return (null, null);
  if (backend is Media3PlayerBackend) {
    if (audio) return (-2.0, 2.0);
    final limit = embedded ? embeddedSubtitleDelayLimitSeconds : subtitleDelayLimitSeconds;
    return (-limit, limit);
  }
  if (backend is AetherBackend || backend is HtmlVideoBackend) return audio ? null : (null, null);
  return null;
}
