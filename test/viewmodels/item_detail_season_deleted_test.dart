// Une saison supprimée quitte la fiche de sa série, épisodes compris.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/repositories/item_mutation_repository.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/tmdb_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _ItemsApi extends Mock implements ItemsApi {}

class _PluginSync extends Mock implements PluginSyncService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ItemsApi items;
  late ItemDetailViewModel vm;
  late List<int> onServer;
  late bool down;

  Map<String, dynamic> episode(int s) => {
    'Id': 'e$s',
    'Type': 'Episode',
    'Name': 'Épisode',
    'SeasonId': 's$s',
    'ParentIndexNumber': s,
    'IndexNumber': 1,
  };

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    final plugin = _PluginSync();
    when(() => plugin.seerrAvailable).thenReturn(false);
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<PluginSyncService>(plugin);

    onServer = [1, 2];
    down = false;
    final client = _Client();
    items = _ItemsApi();
    when(() => client.itemsApi).thenReturn(items);
    when(() => client.baseUrl).thenReturn('http://server');
    when(() => items.getItem('serie', mediaSourceId: any(named: 'mediaSourceId')))
        .thenAnswer((_) async => {'Id': 'serie', 'Type': 'Series', 'Name': 'Les Îles'});
    when(() => items.getSeasons(any(), fields: any(named: 'fields'))).thenAnswer(
      (_) async => {
        'Items': [for (final s in onServer) {'Id': 's$s', 'Type': 'Season', 'Name': 'Saison $s'}],
      },
    );
    when(() => items.getEpisodes(any(), fields: any(named: 'fields'))).thenAnswer((_) async {
      if (down) throw Exception('coupure');
      return {'Items': [for (final s in onServer) episode(s)]};
    });
    final tmdb = TmdbRepository(client);
    vm = ItemDetailViewModel(
      itemId: 'serie',
      client: client,
      mutations: ItemMutationRepository(client),
      mdbListRepository: MdbListRepository(client, tmdb),
      tmdbRepository: tmdb,
    );
    await vm.load();
    await vm.loadAllSeriesEpisodes();
    await pumpEventQueue();
    expect(vm.seriesEpisodes.map((e) => e.id), ['e1', 'e2']);
  });

  tearDown(() {
    vm.dispose();
    return GetIt.instance.reset();
  });

  test('ses épisodes ne sont plus là, ceux des autres saisons si', () async {
    onServer = [1];
    await vm.reloadAfterSeasonDeleted('s2');
    await pumpEventQueue();
    expect(vm.seriesEpisodes.map((e) => e.id), ['e1']);
    expect(vm.seasons.map((s) => s.id), ['s1']);
    expect(vm.seriesEpisodesLoaded, isTrue);
  });

  test('même si le serveur ne répond pas à la relecture', () async {
    down = true;
    await vm.reloadAfterSeasonDeleted('s2');
    await pumpEventQueue();
    expect(vm.seriesEpisodes.map((e) => e.id), ['e1']);
  });

  test('une lecture partie avant la suppression ne ramène pas la saison', () async {
    final old = Completer<Map<String, dynamic>>();
    when(() => items.getEpisodes(any(), fields: any(named: 'fields'))).thenAnswer((_) => old.future);
    final late = vm.refreshSeriesEpisodes();
    when(() => items.getEpisodes(any(), fields: any(named: 'fields')))
        .thenAnswer((_) async => {'Items': [episode(1)]});
    await vm.reloadAfterSeasonDeleted('s2');
    old.complete({'Items': [episode(1), episode(2)]});
    await late;
    expect(vm.seriesEpisodes.map((e) => e.id), ['e1']);
  });

  test('la fiche relit le serveur : un épisode arrivé entre-temps paraît', () async {
    onServer = [1, 3];
    await vm.reloadAfterSeasonDeleted('s2');
    expect(vm.seriesEpisodes.map((e) => e.id), ['e1', 'e3']);
  });
}
