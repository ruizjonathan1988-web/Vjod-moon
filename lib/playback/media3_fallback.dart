// Media3, Android's own player, is the default on Android: it decodes on the
// box's video chip, passes HDR and surround sound through, and keeps the box
// cool. On some boxes it stutters or crashes on a format their decoder handles
// badly (the Wowlink stuttered on « Tous en scène 2 », the XGIMI crashed on an
// IPTV programme, while VLC played both). This remembers, on this device, the
// formats Media3 failed on, and plays them with mpv from then on.
//
// Two signs count as a failure:
//  * stutter: Media3 reports dropped frames in bursts while playing;
//  * a native crash while Media3 was playing (Android keeps the state, read at
//    the next launch).
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../util/vjod_build.dart';

class Media3Fallback {
  Media3Fallback._();

  static final instance = Media3Fallback._();

  static const avoidKey = 'vjod_media3_avoid';
  static const lastKey = 'vjod_media3_last_format';

  /// VJOD 5.14: an IPTV player (Ma TV, a provider's film or series) on
  /// ExoPlayer marks [lastKey] with this. Those players aren't the
  /// [PlaybackManager]'s, so before, a crash there was blamed on the last
  /// server film's format (the XGIMI crashed on IPTV and « h264/SDR/eac3 »
  /// went to mpv instead), and the IPTV crashes went on.
  static const iptvMark = 'iptv';

  /// Kept when ExoPlayer crashed in an IPTV player on this device: IPTV then
  /// plays on mpv in « Auto ». IPTV streams say little of their format, so
  /// the whole of it moves, not one format.
  static const iptvAvoidKey = 'vjod_media3_iptv_avoid';

  /// Quand ExoPlayer a planté en IPTV (millisecondes), et sous quelle version
  /// de VJOD : « Auto » ne l'évite plus pour toujours, il le réessaie au bout
  /// de [iptvRetryAfter] ou à la version suivante. S'il replante, c'est noté
  /// de nouveau : au plus un plantage tous les 3 jours, jamais une boucle.
  static const iptvAvoidAtKey = 'vjod_media3_iptv_avoid_at';
  static const iptvAvoidVersionKey = 'vjod_media3_iptv_avoid_version';
  static const iptvRetryAfter = Duration(days: 3);

  /// Combien de fois ExoPlayer a planté en IPTV sous cette version de VJOD.
  /// Dès le deuxième (télé Philips, 19/12 : un plantage natif, puis un autre
  /// trois jours après au nouvel essai), « Auto » ne le réessaie plus avant la
  /// version suivante : un plantage tous les 3 jours, c'est déjà trop.
  static const iptvAvoidCountKey = 'vjod_media3_iptv_avoid_count';
  static const iptvCrashesForVersion = 2;

  bool _iptvAvoided = false;
  int _iptvAvoidedCount = 0;
  int? _iptvAvoidedAt;
  String? _iptvAvoidedVersion;

  /// Whether IPTV skips ExoPlayer on this device (see [iptvAvoidKey]).
  bool get iptvAvoidsExo => iptvStillAvoided(
    crashed: _iptvAvoided,
    crashedAtMs: _iptvAvoidedAt,
    crashedVersion: _iptvAvoidedVersion,
    nowMs: DateTime.now().millisecondsSinceEpoch,
    currentVersion: VjodBuild.version,
    crashes: _iptvAvoidedCount,
  );

  /// Si l'IPTV évite encore ExoPlayer : un plantage noté, de moins de
  /// [retryAfter], sous la même version de VJOD. Un plantage noté avant que
  /// la date et la version soient gardées compte pour une autre version.
  /// Après [iptvCrashesForVersion] plantages ([crashes]) sous la même
  /// version, l'attente de [retryAfter] ne compte plus : mpv jusqu'à la
  /// version suivante.
  static bool iptvStillAvoided({
    required bool crashed,
    required int? crashedAtMs,
    required String? crashedVersion,
    required int nowMs,
    required String currentVersion,
    int crashes = 1,
    Duration retryAfter = iptvRetryAfter,
  }) {
    if (!crashed) return false;
    if (crashedVersion == null || crashedVersion != currentVersion) return false;
    if (crashes >= iptvCrashesForVersion) return true;
    if (crashedAtMs == null) return false;
    final age = nowMs - crashedAtMs;
    return age >= 0 && age < retryAfter.inMilliseconds;
  }

  /// Le compte des plantages IPTV après un nouveau : il repart à 1 avec une
  /// nouvelle version de VJOD (elle mérite un nouvel essai).
  static int nextIptvCrashCount({
    required int? previousCount,
    required String? previousVersion,
    required String currentVersion,
  }) {
    if (previousVersion != currentVersion) return 1;
    return (previousCount ?? 1) + 1;
  }

  /// At most this many formats are remembered; the oldest go first.
  static const maxRemembered = 30;

  /// A burst counts when at least this many frames were dropped within
  /// [burstWindowMs]. Media3 also reports a handful dropped at a seek or a
  /// stop, which stay under it.
  static const burstFrames = 40;
  static const burstWindowMs = 30000;

  /// Bursts in one film before switching to mpv.
  static const burstsToSwitch = 2;

  Set<String> _avoided = {};
  bool _loaded = false;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _avoided = {...?prefs.getStringList(avoidKey)};
      _iptvAvoided = prefs.getBool(iptvAvoidKey) ?? false;
      _iptvAvoidedAt = prefs.getInt(iptvAvoidAtKey);
      _iptvAvoidedVersion = prefs.getString(iptvAvoidVersionKey);
      _iptvAvoidedCount = prefs.getInt(iptvAvoidCountKey) ?? (_iptvAvoided ? 1 : 0);
      _loaded = true;
    } catch (_) {}
  }

  bool get loaded => _loaded;
  Set<String> get avoided => Set.unmodifiable(_avoided);

  /// Whether [resolution] should skip Media3 on this device.
  bool avoids(StreamResolutionResult resolution) =>
      _avoided.contains(formatKey(resolution.mediaStreams, resolution.selectedAudioStreamIndex));

  /// Media3 failed on [key]: play it with mpv from now on.
  Future<void> avoid(String key) async {
    _avoided = {..._avoided, key};
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = [...?prefs.getStringList(avoidKey)]..remove(key);
      list.add(key);
      while (list.length > maxRemembered) {
        list.removeAt(0);
      }
      await prefs.setStringList(avoidKey, list);
    } catch (_) {}
  }

  /// Media3 starts playing [key]: kept so a native crash, read at the next
  /// launch, knows which format it was.
  Future<void> playing(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(lastKey, key);
    } catch (_) {}
  }

  /// The previous run died in native code while Media3 was playing: that
  /// format goes to mpv. Returns the format, or null when nothing was marked.
  Future<String?> afterExit(Map<String, Object?> exit) async {
    if (!isMedia3NativeCrash(exit)) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      var key = prefs.getString(lastKey);
      // The crash note names the screen: a crash in the IPTV film player is
      // an IPTV crash even when the last format noted is an older Jellyfin
      // one. Read the other way, the wrong format went to mpv and the IPTV
      // player kept crashing (XGIMI, 7 times in VJOD 5.13).
      if ((exit['state']?.toString() ?? '').contains('route=/player/iptv')) key = iptvMark;
      if (key == null || key.isEmpty) return null;
      if (key == iptvMark) {
        _iptvAvoidedCount = nextIptvCrashCount(
          previousCount: prefs.getInt(iptvAvoidCountKey),
          previousVersion: prefs.getString(iptvAvoidVersionKey),
          currentVersion: VjodBuild.version,
        );
        await prefs.setInt(iptvAvoidCountKey, _iptvAvoidedCount);
        _iptvAvoided = true;
        final at = DateTime.now().millisecondsSinceEpoch;
        _iptvAvoidedAt = at;
        _iptvAvoidedVersion = VjodBuild.version;
        await prefs.setBool(iptvAvoidKey, true);
        await prefs.setInt(iptvAvoidAtKey, at);
        await prefs.setString(iptvAvoidVersionKey, VjodBuild.version);
        return 'IPTV';
      }
      await avoid(key);
      return key;
    } catch (_) {
      return null;
    }
  }

  /// « hevc/HDR10/eac3 »: the video codec, its range, and the audio codec
  /// being played. A source with no stream info (some IPTV films) reads
  /// « ?/?/? », so one crash there moves the other unknown ones to mpv too.
  static String formatKey(List<Map<String, dynamic>> streams, int? audioIndex) {
    String low(Object? v) => (v?.toString() ?? '').trim().toLowerCase();
    Map<String, dynamic>? video;
    Map<String, dynamic>? audio;
    for (final s in streams) {
      final type = low(s['Type']);
      if (type == 'video' && video == null) video = s;
      if (type == 'audio') {
        if (audioIndex != null && s['Index'] == audioIndex) audio = s;
        audio ??= s;
      }
    }
    String part(String v) => v.isEmpty ? '?' : v;
    final range = video == null ? '' : (video['VideoRangeType'] ?? video['VideoRange'] ?? '').toString().trim();
    return '${part(low(video?['Codec']))}/${part(range)}/${part(low(audio?['Codec']))}';
  }

  /// A native crash Android recorded while Media3 drew the main picture.
  static bool isMedia3NativeCrash(Map<String, Object?> exit) {
    final reason = exit['reason']?.toString() ?? '';
    final state = exit['state']?.toString() ?? '';
    return reason.contains('native crash') && state.contains('media3-main');
  }
}

/// Counts dropped-frame bursts in one film.
class StutterWatch {
  int _bursts = 0;
  bool _done = false;

  /// One report from Media3: [count] frames dropped over [elapsedMs].
  /// True once, when the film has stuttered enough to switch.
  bool add(int count, int elapsedMs) {
    if (_done) return false;
    if (count >= Media3Fallback.burstFrames && elapsedMs <= Media3Fallback.burstWindowMs) _bursts++;
    if (_bursts >= Media3Fallback.burstsToSwitch) {
      _done = true;
      return true;
    }
    return false;
  }
}
