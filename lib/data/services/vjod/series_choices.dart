import 'package:get_it/get_it.dart';

import '../../../preference/user_preferences.dart';
import '../../../util/accent_folding.dart';
import '../../models/aggregated_item.dart';
import '../../models/series_track_preference.dart';

/// Ce qui a été choisi en regardant une série (son, sous-titres, vitesse),
/// commun au lecteur du serveur et à celui de l'IPTV : l'épisode suivant le
/// retrouve même s'il vient de l'autre côté. Le choix le plus récent gagne.
///
/// Les deux ne donnent pas le même numéro à une série. Elle est reconnue à son
/// nom, et entre deux copies de l'IPTV nommées autrement, à son numéro TMDB.
/// Deux séries du serveur qui portent le même nom gardent chacune le leur.
/// Le son et les sous-titres sont gardés sur l'appareil, la vitesse seulement
/// tant que l'appli reste ouverte.
class SeriesChoices {
  SeriesChoices._();
  static final instance = SeriesChoices._();

  final Map<String, SeriesTrackPreference> _audio = {};
  final Map<String, SeriesTrackPreference> _subtitles = {};
  final Map<String, ({double speed, int at, String origin})> _speed = {};
  int _last = 0;

  void clear() {
    _audio.clear();
    _subtitles.clear();
    _speed.clear();
  }

  /// L'heure, jamais deux fois la même.
  int now() {
    final t = DateTime.now().millisecondsSinceEpoch;
    return _last = t > _last ? t : _last + 1;
  }

  static List<String> keys({String name = '', String tmdb = ''}) {
    // Sans l'année, que l'IPTV ajoute souvent et le serveur non. Garde les
    // autres alphabets : une série russe a aussi un nom.
    final bare = name.replaceFirst(RegExp(r'\s*[(\[]\d{4}[)\]]\s*$'), '');
    final folded = foldForSearch(bare).replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    return [
      if (folded.isNotEmpty) 'n_$folded',
      if (tmdb.trim().isNotEmpty) 't_${tmdb.trim()}',
    ];
  }

  UserPreferences? get _prefs =>
      GetIt.instance.isRegistered<UserPreferences>() ? GetIt.instance<UserPreferences>() : null;

  // Pour le lecteur de l'IPTV.
  SeriesTrackPreference audio(List<String> keys) => _read(_audio, keys, _storedAudio);
  SeriesTrackPreference subtitles(List<String> keys) => _read(_subtitles, keys, _storedSubtitles);
  double? speed(List<String> keys) => _speedOf(keys, null);
  void rememberAudio(List<String> keys, SeriesTrackPreference pref) => _write(_audio, keys, pref, '', _storeAudio);
  void rememberSubtitles(List<String> keys, SeriesTrackPreference pref) =>
      _write(_subtitles, keys, pref, '', _storeSubtitles);
  void rememberSpeed(List<String> keys, double speed) => _keepSpeed(keys, speed, '');

  // Pour le lecteur du serveur, qui connaît aussi le numéro de la série.
  SeriesTrackPreference audioFor(String seriesId, String? name) =>
      _read(_audio, _serverKeys(seriesId, name), _storedAudio, seriesId: seriesId);
  SeriesTrackPreference subtitlesFor(String seriesId, String? name) =>
      _read(_subtitles, _serverKeys(seriesId, name), _storedSubtitles, seriesId: seriesId);
  void rememberAudioFor(String seriesId, String? name, SeriesTrackPreference pref) =>
      _write(_audio, _serverKeys(seriesId, name), pref, seriesId, _storeAudio);
  void rememberSubtitlesFor(String seriesId, String? name, SeriesTrackPreference pref) =>
      _write(_subtitles, _serverKeys(seriesId, name), pref, seriesId, _storeSubtitles);

  double? speedFor(AggregatedItem item) {
    final id = item.seriesId ?? '';
    return id.isEmpty ? null : _speedOf(_serverKeys(id, item.seriesName), id);
  }

  void rememberSpeedFor(AggregatedItem item, double speed) {
    final id = item.seriesId ?? '';
    if (id.isNotEmpty) _keepSpeed(_serverKeys(id, item.seriesName), speed, id);
  }

  static List<String> _serverKeys(String seriesId, String? name) => [
    if (seriesId.isNotEmpty) seriesId,
    ...keys(name: name ?? ''),
  ];

  static SeriesTrackPreference _storedAudio(UserPreferences p, String k) => p.getSeriesAudioPreference(k);
  static SeriesTrackPreference _storedSubtitles(UserPreferences p, String k) => p.getSeriesSubtitlePreference(k);
  static void _storeAudio(UserPreferences p, String k, SeriesTrackPreference v) => p.setSeriesAudioPreference(k, v);
  static void _storeSubtitles(UserPreferences p, String k, SeriesTrackPreference v) =>
      p.setSeriesSubtitlePreference(k, v);

  /// Un choix fait sur une autre série du serveur, qui porte le même nom.
  static bool _isOthers(String origin, String? seriesId) =>
      seriesId != null && origin.isNotEmpty && origin != seriesId;

  double? _speedOf(List<String> keys, String? seriesId) {
    ({double speed, int at, String origin})? best;
    for (final k in keys) {
      final kept = _speed[k];
      if (kept == null || _isOthers(kept.origin, seriesId)) continue;
      if (best == null || kept.at > best.at) best = kept;
    }
    return best?.speed;
  }

  void _keepSpeed(List<String> keys, double speed, String origin) {
    final at = now();
    for (final k in keys) {
      _speed[k] = (speed: speed, at: at, origin: origin);
    }
  }

  SeriesTrackPreference _read(
    Map<String, SeriesTrackPreference> known,
    List<String> keys,
    SeriesTrackPreference Function(UserPreferences, String) stored, {
    String? seriesId,
  }) {
    final prefs = _prefs;
    var best = SeriesTrackPreference.empty;
    for (final k in keys) {
      final pref = known[k] ?? (prefs == null ? null : stored(prefs, k));
      if (pref == null || pref.isEmpty || _isOthers(pref.origin, seriesId)) continue;
      if (best.isEmpty || pref.at > best.at) best = pref;
    }
    return best;
  }

  void _write(
    Map<String, SeriesTrackPreference> known,
    List<String> keys,
    SeriesTrackPreference pref,
    String origin,
    void Function(UserPreferences, String, SeriesTrackPreference) store,
  ) {
    // Une piste sans langue ni nom ne se reconnaît pas ailleurs.
    if (pref.isEmpty) return;
    final kept = pref.stamped(now(), origin);
    final prefs = _prefs;
    for (final k in keys) {
      known[k] = kept;
      if (prefs != null) store(prefs, k, kept);
    }
  }
}
