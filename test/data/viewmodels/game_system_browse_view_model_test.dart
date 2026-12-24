import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:moonfin/data/viewmodels/game_system_browse_view_model.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:moonfin/util/games/merged_game_library.dart';
import 'package:server_core/server_core.dart';

// Added on top of the view model's own debounce durations so a wait is
// guaranteed to land after the timer fires, without hard-coding unrelated
// millisecond counts that silently drift out of sync if a duration changes.
const _settleBuffer = Duration(milliseconds: 25);

void main() {
  late _FakeGamesApi api;
  late GameSystemBrowseViewModel viewModel;

  setUp(() {
    api = _FakeGamesApi();
    viewModel = GameSystemBrowseViewModel(
      gamesApi: api,
      libraryId: 'retro',
      systemId: 'atari2600',
    );
  });

  tearDown(() => viewModel.dispose());

  test('loads sorted games without inventing an active selection', () async {
    await viewModel.load();

    expect(viewModel.loading, isFalse);
    expect(viewModel.error, isNull);
    expect(viewModel.displaySystemName, 'Atari 2600');
    expect(viewModel.visibleGames.map((game) => game.title), [
      'Élite',
      'River Raid',
    ]);
    expect(viewModel.activeGame, isNull);
    expect(api.detailRequests, 0);
  });

  test('debounces filtering and folds accents', () async {
    await viewModel.load();
    const searchDebounce = GameSystemBrowseViewModel.searchDebounceDuration;

    viewModel.updateSearch('elite');
    // Before the debounce elapses, the unfiltered list is still showing.
    await Future<void>.delayed(searchDebounce - _settleBuffer);
    expect(viewModel.visibleGames, hasLength(2));

    await Future<void>.delayed(_settleBuffer * 2);
    expect(viewModel.visibleGames.map((game) => game.title), ['Élite']);
  });

  test('starting a search resets an existing alphabet filter', () async {
    await viewModel.load();
    viewModel.selectLetter('R');
    expect(viewModel.selectedLetter, 'R');
    expect(viewModel.visibleGames.map((game) => game.title), ['River Raid']);

    viewModel.updateSearch('elite');

    expect(viewModel.selectedLetter, isEmpty);
    expect(viewModel.visibleGames, hasLength(2));
    await Future<void>.delayed(
      GameSystemBrowseViewModel.searchDebounceDuration + _settleBuffer,
    );
    expect(viewModel.visibleGames.map((game) => game.title), ['Élite']);
  });

  test('only requests details when the caller displays the HUD', () async {
    await viewModel.load();
    final game = viewModel.visibleGames.first;
    final afterDetailDebounce =
        GameSystemBrowseViewModel.detailDebounceDuration + _settleBuffer;

    viewModel.activateGame(game, showBackdrop: false, loadDetails: false);
    await Future<void>.delayed(afterDetailDebounce);
    expect(api.detailRequests, 0);

    viewModel.activateGame(game, showBackdrop: false, loadDetails: true);
    await Future<void>.delayed(afterDetailDebounce);
    expect(api.detailRequests, 1);
    expect(viewModel.hudGame?.id, game.id);
    expect(viewModel.gameDetails[game.id]?.overview, 'Game overview');
  });

  test(
    'reveals the title and description together after the hover guard',
    () async {
      await viewModel.load();
      final game = viewModel.visibleGames.first;

      viewModel.activateGame(game, showBackdrop: false, loadDetails: true);

      expect(viewModel.activeGame?.id, game.id);
      expect(viewModel.hudGame, isNull);
      await Future<void>.delayed(
        GameSystemBrowseViewModel.detailDebounceDuration + _settleBuffer,
      );
      expect(viewModel.hudGame?.id, game.id);
      expect(viewModel.gameDetails[game.id]?.overview, 'Game overview');
    },
  );

  test('loads description details before changing the backdrop', () async {
    await viewModel.load();
    final game = viewModel.visibleGames.first;
    final afterDetailDebounce =
        GameSystemBrowseViewModel.detailDebounceDuration + _settleBuffer;

    viewModel.activateGame(game, showBackdrop: true, loadDetails: true);
    await Future<void>.delayed(afterDetailDebounce);

    expect(api.detailRequests, 1);
    expect(viewModel.backdropGame, isNull);

    // The backdrop debounce is measured from activation, not from the point
    // above: wait out the remainder so the cumulative delay clears it.
    await Future<void>.delayed(
      GameSystemBrowseViewModel.backdropDebounceDuration -
          afterDetailDebounce +
          _settleBuffer,
    );
    expect(viewModel.backdropGame?.id, game.id);
  });

  testWidgets('detail cache evicts the least recently used entry', (
    tester,
  ) async {
    final games = List.generate(
      GameSystemBrowseViewModel.detailCacheCapacity + 1,
      (index) => GameSummary(
        id: 'game-${index.toString().padLeft(3, '0')}',
        title: 'Game ${index.toString().padLeft(3, '0')}',
        system: 'atari2600',
        core: 'stella',
        fileName: 'Game ${index.toString().padLeft(3, '0')}.a26',
      ),
    );
    final cacheApi = _FakeGamesApi(games: games);
    final cacheViewModel = GameSystemBrowseViewModel(
      gamesApi: cacheApi,
      libraryId: 'retro',
      systemId: 'atari2600',
    );
    addTearDown(cacheViewModel.dispose);
    await cacheViewModel.load();

    final orderedGames = cacheViewModel.games;
    for (
      var index = 0;
      index < GameSystemBrowseViewModel.detailCacheCapacity;
      index++
    ) {
      cacheViewModel.activateGame(
        orderedGames[index],
        showBackdrop: false,
        loadDetails: true,
      );
      await tester.pump(GameSystemBrowseViewModel.detailDebounceDuration);
      await tester.pump();
    }

    expect(
      cacheViewModel.gameDetails,
      hasLength(GameSystemBrowseViewModel.detailCacheCapacity),
    );
    final mostRecentlyReused = orderedGames.first;
    cacheViewModel.activateGame(
      mostRecentlyReused,
      showBackdrop: false,
      loadDetails: true,
    );
    await tester.pump(GameSystemBrowseViewModel.detailDebounceDuration);
    await tester.pump();

    final newlyLoaded = orderedGames.last;
    cacheViewModel.activateGame(
      newlyLoaded,
      showBackdrop: false,
      loadDetails: true,
    );
    await tester.pump(GameSystemBrowseViewModel.detailDebounceDuration);
    await tester.pump();

    expect(
      cacheViewModel.gameDetails,
      hasLength(GameSystemBrowseViewModel.detailCacheCapacity),
    );
    expect(cacheViewModel.gameDetails, contains(mostRecentlyReused.id));
    expect(cacheViewModel.gameDetails, isNot(contains(orderedGames[1].id)));
    expect(cacheViewModel.gameDetails, contains(newlyLoaded.id));
    expect(
      cacheApi.detailRequests,
      GameSystemBrowseViewModel.detailCacheCapacity + 1,
    );
  });

  // R-SILENCE-JEUX-12 : une liste plus courte, comme si les autres jeux
  // avaient été effacés.
  test('serveur muet : les jeux de l\'appareil restent, et ça se sait', () async {
    GameLists.clear();
    final muet = _FakeGamesApi()..down = true;
    final vm = GameSystemBrowseViewModel(
      gamesApi: muet,
      libraryId: 'retro',
      systemId: 'atari2600',
      localGames: () async => [
        LocalGame(
          id: 'local:1',
          path: '/jeux/atari2600/Pitfall.a26',
          title: 'Pitfall',
          fileName: 'Pitfall.a26',
          system: 'atari2600',
          sizeBytes: 1,
          modified: DateTime(2026),
        ),
      ],
    );
    addTearDown(vm.dispose);

    await vm.load();
    expect(vm.error, isNull);
    expect(vm.visibleGames.map((game) => game.title), ['Pitfall']);
    expect(vm.serverMissing, isTrue);

    // « Réessayer » : la liste ne laisse pas la place à une roue.
    final again = vm.load();
    expect(vm.loading, isFalse);
    expect(vm.retrying, isTrue);
    await again;
    expect(vm.serverMissing, isTrue);
    expect(vm.retrying, isFalse);

    muet.down = false;
    await vm.load();
    expect(vm.serverMissing, isFalse);
    expect(vm.visibleGames, hasLength(3));
  });

  // B-JEUX-01 : la console s'ouvrait vide, sans le bouton pour en sortir.
  test('« Appareil » gardé d\'une autre console : une console sans jeu de '
      'l\'appareil s\'ouvre pleine', () async {
    GameLists.clear();
    final local = LocalGame(
      id: 'local:1',
      path: '/jeux/atari2600/Pitfall.a26',
      title: 'Pitfall',
      fileName: 'Pitfall.a26',
      system: 'atari2600',
      sizeBytes: 1,
      modified: DateTime(2026),
    );
    final serverOnly = GameSystemBrowseViewModel(
      gamesApi: _FakeGamesApi(),
      libraryId: 'retro',
      systemId: 'atari2600',
      localGames: () async => const [],
      originFilter: GameOriginFilter.device,
    );
    addTearDown(serverOnly.dispose);
    await serverOnly.load();
    expect(serverOnly.hasBothOrigins, isFalse);
    expect(serverOnly.visibleGames, hasLength(2));

    // Avec les deux, le choix gardé vaut toujours.
    final both = GameSystemBrowseViewModel(
      gamesApi: _FakeGamesApi(),
      libraryId: 'retro',
      systemId: 'atari2600',
      localGames: () async => [local],
      originFilter: GameOriginFilter.device,
    );
    addTearDown(both.dispose);
    await both.load();
    expect(both.visibleGames.map((game) => game.title), ['Pitfall']);

    // « Serveur », et il ne répond plus : les jeux de l'appareil restent.
    final offline = GameSystemBrowseViewModel(
      gamesApi: _FakeGamesApi()..down = true,
      libraryId: 'retro',
      systemId: 'atari2600',
      localGames: () async => [local],
      originFilter: GameOriginFilter.server,
    );
    addTearDown(offline.dispose);
    await offline.load();
    expect(offline.visibleGames.map((game) => game.title), ['Pitfall']);
  });

  test('unsupported servers expose a stable error state', () async {
    final unsupported = GameSystemBrowseViewModel(
      gamesApi: null,
      libraryId: 'retro',
      systemId: 'atari2600',
    );
    addTearDown(unsupported.dispose);

    await unsupported.load();

    expect(unsupported.loading, isFalse);
    expect(unsupported.error, GameSystemBrowseError.unsupported);
  });
}

class _FakeGamesApi extends GamesApi {
  _FakeGamesApi({List<GameSummary>? games}) : games = games ?? _defaultGames;

  int detailRequests = 0;
  bool down = false;
  final List<GameSummary> games;

  static const _defaultGames = [
    GameSummary(
      id: 'river',
      title: 'River Raid',
      system: 'atari2600',
      core: 'stella',
      fileName: 'River Raid (USA).a26',
    ),
    GameSummary(
      id: 'elite',
      title: 'Élite',
      system: 'atari2600',
      core: 'stella',
      fileName: 'Elite (Europe).a26',
    ),
  ];

  @override
  Future<List<GameSummary>> getGames(
    String libraryId, {
    String? system,
  }) async {
    if (down) throw StateError('coupé');
    // Unmodifiable, not a growable spread copy: the view model's defensive
    // copy (List<GameSummary>.of(...)) has no regression coverage
    // otherwise, since a growable list here would silently tolerate a
    // caller that mutated or held onto the API result directly.
    return List.unmodifiable(games);
  }

  @override
  Future<List<GameSystem>> getSystems(String libraryId) async => [
    GameSystem(
      id: 'atari2600',
      name: 'Atari 2600',
      core: 'stella',
      gameCount: games.length,
    ),
  ];

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) async {
    detailRequests++;
    final game = games.firstWhere((candidate) => candidate.id == gameId);
    return GameDetail(
      id: game.id,
      title: game.title,
      system: game.system,
      core: game.core,
      fileName: game.fileName,
      sizeBytes: 0,
      bios: const [],
      overview: 'Game overview',
    );
  }

  @override
  Future<GameDetail?> setGameCoreOverride(
    String libraryId,
    String gameId, {
    String? core,
  }) async => null;

  @override
  Future<GameDetail?> setGameBackendOverride(
    String libraryId,
    String gameId, {
    String? backend,
  }) async => null;

  @override
  Future<List<GameLibrary>> getLibraries() async => const [];

  @override
  String thumbUrl({
    required String libraryId,
    required String gameId,
    String kind = 'boxart',
  }) => '';

  @override
  String playerUrl({
    required String libraryId,
    required String gameId,
    required String core,
    String? romFileName,
    String? biosId,
    String? gameName,
    bool includeSaveUrl = false,
    String? saveId,
  }) => '';

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) async {}

  @override
  Future<void> downloadBios(
    String libraryId,
    String biosId,
    String destPath,
  ) async {}

  @override
  Future<List<int>?> getSave(String gameId, {String kind = 'state'}) async =>
      null;

  @override
  Future<void> putSave(
    String gameId,
    List<int> data, {
    String kind = 'state',
  }) async {}
}
