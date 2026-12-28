import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/models/series_track_preference.dart';
import 'package:moonfin/data/services/vjod/series_choices.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/util/subtitle_track_logic.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final choices = SeriesChoices.instance;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton(UserPreferences(store));
    choices.clear();
  });
  tearDown(() => GetIt.instance.reset());

  // L'IPTV dit « fra », le serveur « fre ».
  const iptvFull = SeriesTrackPreference(language: 'fra', title: 'complets', relativeIndex: 0, forced: false);
  const server = [
    {'Type': 'Subtitle', 'Index': 3, 'Language': 'fre', 'Title': 'FR forced', 'IsForced': true},
    {'Type': 'Subtitle', 'Index': 4, 'Language': 'fre', 'Title': 'FR'},
  ];

  test('le choix fait sur l\'IPTV vaut pour la même série sur le serveur', () {
    choices.rememberSubtitles(SeriesChoices.keys(name: 'Élite (2018)', tmdb: '7'), iptvFull);
    final pref = choices.subtitlesFor('id-du-serveur', 'Elite');
    expect(matchSeriesTrackIndex(streams: server, pref: pref), 4);
    expect(choices.subtitlesFor('autre', 'Autre série').isEmpty, isTrue);
  });

  test('il est encore là après une relance de l\'appli', () {
    choices.rememberSubtitles(SeriesChoices.keys(name: 'Elite'), iptvFull);
    choices.clear();
    final pref = choices.subtitlesFor('id', 'Elite');
    expect((pref.title, pref.forced), ('complets', false));
  });

  test('une copie nommée autrement se reconnaît à son numéro TMDB', () {
    choices.rememberSpeed(SeriesChoices.keys(name: 'Elite', tmdb: '7'), 1.25);
    expect(choices.speed(SeriesChoices.keys(name: 'Elite VOSTFR', tmdb: '7')), 1.25);
    expect(choices.speed(SeriesChoices.keys(name: 'Elite VOSTFR')), isNull);
  });

  test('un choix gardé avant le partage reste valable', () async {
    await GetIt.instance<UserPreferences>().setSeriesSubtitlePreference('id', SeriesTrackPreference.none);
    expect(choices.subtitlesFor('id', 'Elite').isNone, isTrue);
  });

  test('un film n\'a pas de clé : rien n\'est gardé pour lui', () {
    choices.rememberSpeed(const [], 2);
    expect(choices.speed(const []), isNull);
    expect(SeriesChoices.keys(), isEmpty);
    expect(SeriesChoices.keys(name: 'Слово пацана'), isNotEmpty);
  });
}
