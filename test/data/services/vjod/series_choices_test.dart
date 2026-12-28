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

  test('deux séries du serveur au même nom gardent chacune leur choix', () {
    const japanese = SeriesTrackPreference(language: 'jpn');
    choices.rememberAudioFor('live', 'One Piece', const SeriesTrackPreference(language: 'eng'));
    choices.rememberAudioFor('anime', 'One Piece', japanese);
    expect(choices.audioFor('live', 'One Piece').language, 'eng');
    expect(choices.audioFor('anime', 'One Piece').language, 'jpn');
  });

  test('le dernier choix gagne, d\'où qu\'il vienne', () {
    final x = SeriesChoices.keys(name: 'X', tmdb: '7');
    choices.rememberSubtitles(x, iptvFull);
    choices.rememberSubtitlesFor('id', 'X', SeriesTrackPreference.none);
    choices.clear();
    expect(choices.subtitles(x).isNone, isTrue);
    choices.rememberSubtitles(SeriesChoices.keys(name: 'X VOSTFR', tmdb: '7'), iptvFull);
    expect(choices.subtitles(x).isNone, isFalse);
    choices.rememberSubtitles(x, SeriesTrackPreference.none);
    expect(choices.subtitlesFor('id', 'X').isNone, isTrue);
  });

  test('deux pistes du même nom : la forcée ne remplace pas la complète', () {
    const streams = <Map<String, dynamic>>[
      {'Type': 'Subtitle', 'Index': 3, 'Language': 'fre', 'Title': 'Français', 'IsForced': true},
      {'Type': 'Subtitle', 'Index': 4, 'Language': 'fre', 'Title': 'Français'},
    ];
    final pref = createSeriesTrackPreferenceFromStream(streams: streams, selectedIndex: 4);
    expect(matchSeriesTrackIndex(streams: streams, pref: pref), 4);
    // L'IPTV ne dit pas laquelle est forcée : la place les distingue.
    final bare = [for (final s in streams) {...s, 'IsForced': false}];
    final second = createSeriesTrackPreferenceFromStream(streams: bare, selectedIndex: 4);
    expect(matchSeriesTrackIndex(streams: bare, pref: second), 4);
  });

  test('un film n\'a pas de clé : rien n\'est gardé pour lui', () {
    choices.rememberSpeed(const [], 2);
    expect(choices.speed(const []), isNull);
    expect(SeriesChoices.keys(), isEmpty);
    expect(SeriesChoices.keys(name: 'Слово пацана'), isNotEmpty);
  });
}
