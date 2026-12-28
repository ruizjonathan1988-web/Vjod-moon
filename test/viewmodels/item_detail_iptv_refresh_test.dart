// Les épisodes d'une série Ma TV, relus après une lecture : « vu » avance, et
// une Ma TV muette n'efface rien.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/repositories/item_mutation_repository.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/tmdb_repository.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Mock implements SessionRepository {}

class _Client extends Mock implements MediaServerClient {}

const _series = XtreamTitle(
  kind: XtreamKind.series,
  id: '9',
  name: 'Les Îles',
  tag: '',
  poster: '',
  extension: '',
  searchKey: 'les iles',
  tmdbId: '42',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ItemDetailViewModel vm;
  late int episode;
  late bool down;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    final session = _Session();
    when(() => session.activeUserId).thenReturn('u');
    final client = _Client();
    when(() => client.baseUrl).thenReturn('https://exemple.test');
    when(() => client.userId).thenReturn('u');
    GetIt.instance
      ..registerSingleton<SeerrPreferences>(SeerrPreferences(store, session))
      ..registerSingleton<MediaServerClient>(client);
    await saveTvSourcesServer(const TvSourcesServer(url: 'https://exemple.test/iptv', key: 'k'));
    episode = 2;
    down = false;
    IptvProgressStore.contextForTest = (
      endpoint: (path, [params = const {}]) => Uri.https('exemple.test', path, params),
      user: 'jon',
    );
    IptvProgressStore.clientForTest = MockClient((_) async => down
        ? http.Response('', 502)
        : http.Response(
            jsonEncode({
              'progress': {
                'kind': 'series', 'id': '9', 'ep': 'e$episode', 'season': 1, 'episode': episode,
                'pos': 600, 'dur': 2400, 'done': false, //
              },
            }),
            200,
          ));
    final tmdb = TmdbRepository(client);
    vm = ItemDetailViewModel(
      itemId: 'tmdb:tv:42',
      client: client,
      mutations: ItemMutationRepository(client),
      mdbListRepository: MdbListRepository(client, tmdb),
      tmdbRepository: tmdb,
    );
  });

  tearDown(() {
    vm.dispose();
    IptvProgressStore.contextForTest = null;
    IptvProgressStore.clientForTest = null;
    return GetIt.instance.reset();
  });

  Future<T> withInfo<T>(Future<T> Function() body) => http.runWithClient(
    body,
    () => MockClient((_) async => http.Response(
      jsonEncode({
        'episodes': {
          '1': [
            for (var n = 1; n <= 3; n++) {'id': 'e$n', 'episode_num': n, 'title': 'Partie $n', 'season': 1},
          ],
        },
      }),
      200,
    )),
  );

  List<bool> seen() => [for (final e in vm.seriesEpisodes) e.isPlayed];

  test('l’épisode suivant commencé, le précédent passe à « vu »', () async {
    await withInfo(() => vm.showIptvSeries(_series));
    expect(seen(), [true, false, false]);
    episode = 3;
    await withInfo(vm.refreshIptvEpisodes);
    expect(seen(), [true, true, false]);
  });

  test('Ma TV muette au retour : les « vu » restent', () async {
    await withInfo(() => vm.showIptvSeries(_series));
    down = true;
    await withInfo(vm.refreshIptvEpisodes);
    expect(seen(), [true, false, false]);
  });

  test('une saison absente de la version affichée se trouve dans une autre', () async {
    const english = XtreamTitle(
      kind: XtreamKind.series, id: '10', name: 'The Islands', tag: 'EN', poster: '', extension: '',
      searchKey: 'the islands', tmdbId: '42', //
    );
    const silent = XtreamTitle(
      kind: XtreamKind.series, id: '11', name: 'Muette', tag: '', poster: '', extension: '',
      searchKey: 'muette', tmdbId: '42', //
    );
    await http.runWithClient(
      () async {
        await vm.showIptvSeries(_series);
        await vm.readCopiesForTest(vm.providerCatalog!, const [_series, silent, english]);
      },
      () => MockClient((r) async {
        final id = r.url.queryParameters['id'];
        if (id == '11') return http.Response('', 502);
        final season = id == '10' ? 2 : 1;
        return http.Response(
          jsonEncode({
            'episodes': {
              '$season': [{'id': 'x$season', 'episode_num': 1, 'title': 'Un', 'season': season}],
            },
          }),
          200,
        );
      }),
    );
    expect(vm.iptvCopyWithSeason(2)?.id, '10');
    expect(vm.iptvCopyWithSeason(1), isNull, reason: 'déjà dans la version affichée');
    expect(vm.iptvCopyWithSeason(3), isNull);
  });

  test('deux choix de suite : le dernier reste, même si le premier répond après', () async {
    const other = XtreamTitle(
      kind: XtreamKind.series, id: '10', name: 'The Islands', tag: 'EN', poster: '', extension: '',
      searchKey: 'the islands', tmdbId: '42', //
    );
    final slow = Completer<void>();
    await http.runWithClient(
      () async {
        final first = vm.showIptvSeries(_series);
        expect(await vm.showIptvSeries(other), isTrue);
        slow.complete();
        expect(await first, isNull);
      },
      () => MockClient((r) async {
        if (r.url.queryParameters['id'] == '9') await slow.future;
        return http.Response(
          jsonEncode({
            'episodes': {
              '1': [{'id': 'x', 'episode_num': 1, 'title': 'Un', 'season': 1}],
            },
          }),
          200,
        );
      }),
    );
    expect(vm.iptvSeries?.id, '10');
  });
}
