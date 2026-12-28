import 'package:get_it/get_it.dart';

import '../../../preference/user_preferences.dart';
import '../../../util/accent_folding.dart';
import '../../models/aggregated_item.dart';
import '../../models/series_track_preference.dart';

/// Ce qui a été choisi en regardant une série (son, sous-titres, vitesse),
/// commun au lecteur du serveur et à celui de l'IPTV : l'épisode suivant le
/// retrouve même s'il vient de l'autre côté.
///
/// Les deux ne donnent pas le même numéro à une série. Elle est reconnue à son
/// nom, et entre deux copies de l'IPTV nommées autrement, à son numéro TMDB.
/// Le son et les sous-titres sont gardés sur l'appareil, la vitesse seulement
/// tant que l'appli reste ouverte.
class SeriesChoices {
  SeriesChoices._();
  static final instance = SeriesChoices._();

  final Map<String, SeriesTrackPreference> _audio = {};
  final Map<String, SeriesTrackPreference> _subtitles = {};
  final Map<String, double> _speed = {};

  void clear() {
    _audio.clear();
    _subtitles.clear();
    _speed.clear();
  }

  static List<String> keys({String name = '', String tmdb = ''}) {
    final folded = foldForSearch(name.replaceFirst(RegExp(r'\s*[(\[]\d{4}[)\]]\s*$'), ''))
        // Garde les autres alphabets : une série russe a aussi un nom.
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    return [
      if (folded.isNotEmpty) 'n_$folded',
      if (tmdb.trim().isNotEmpty) 't_${tmdb.trim()}',
    ];
  }

  static List<String> keysOf(AggregatedItem? item) => keys(name: item?.seriesName ?? '');

  UserPreferences? get _prefs =>
      GetIt.instance.isRegistered<UserPreferences>() ? GetIt.instance<UserPreferences>() : null;

  SeriesTrackPreference audio(List<String> keys) => _read(_audio, keys, (p, k) => p.getSeriesAudioPreference(k));
  SeriesTrackPreference subtitles(List<String> keys) =>
      _read(_subtitles, keys, (p, k) => p.getSeriesSubtitlePreference(k));

  /// Pour un épisode du serveur : le choix commun, sinon celui gardé par le
  /// lecteur du serveur seul (avant que les deux partagent).
  SeriesTrackPreference audioFor(String seriesId, String? seriesName) {
    final shared = audio(keys(name: seriesName ?? ''));
    return shared.isNotEmpty ? shared : _prefs?.getSeriesAudioPreference(seriesId) ?? SeriesTrackPreference.empty;
  }

  SeriesTrackPreference subtitlesFor(String seriesId, String? seriesName) {
    final shared = subtitles(keys(name: seriesName ?? ''));
    return shared.isNotEmpty ? shared : _prefs?.getSeriesSubtitlePreference(seriesId) ?? SeriesTrackPreference.empty;
  }

  double? speed(List<String> keys) => keys.map((k) => _speed[k]).nonNulls.firstOrNull;

  void rememberAudio(List<String> keys, SeriesTrackPreference pref) =>
      _write(_audio, keys, pref, (p, k) => p.setSeriesAudioPreference(k, pref));
  void rememberSubtitles(List<String> keys, SeriesTrackPreference pref) =>
      _write(_subtitles, keys, pref, (p, k) => p.setSeriesSubtitlePreference(k, pref));

  void rememberSpeed(List<String> keys, double speed) {
    for (final k in keys) {
      _speed[k] = speed;
    }
  }

  SeriesTrackPreference _read(
    Map<String, SeriesTrackPreference> known,
    List<String> keys,
    SeriesTrackPreference Function(UserPreferences, String) stored,
  ) {
    final prefs = _prefs;
    for (final k in keys) {
      final pref = known[k] ?? (prefs == null ? null : stored(prefs, k));
      if (pref != null && pref.isNotEmpty) return pref;
    }
    return SeriesTrackPreference.empty;
  }

  void _write(
    Map<String, SeriesTrackPreference> known,
    List<String> keys,
    SeriesTrackPreference pref,
    void Function(UserPreferences, String) store,
  ) {
    // Une piste sans langue ni nom ne se reconnaît pas ailleurs.
    if (pref.isEmpty) return;
    final prefs = _prefs;
    for (final k in keys) {
      known[k] = pref;
      if (prefs != null) store(prefs, k);
    }
  }
}
