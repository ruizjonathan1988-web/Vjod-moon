// Les listes de jeux partagées par les écrans Jeux : une demande pour tous,
// et une panne qui ne reste jamais en mémoire.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:server_core/server_core.dart';

class _MockGamesApi extends Mock implements GamesApi {}

GameSummary _game(String id) => GameSummary(
  id: id,
  title: id,
  system: 'nes',
  core: '',
  fileName: '$id.nes',
);

void main() {
  late _MockGamesApi api;

  setUp(() {
    GameLists.clear();
    api = _MockGamesApi();
  });

  test('deux écrans en même temps : une seule demande', () async {
    final answer = Completer<List<GameSummary>>();
    when(
      () => api.getGames('lib', system: 'nes'),
    ).thenAnswer((_) => answer.future);

    final first = GameLists.all(api, 'lib', 'nes');
    final second = GameLists.all(api, 'lib', 'nes', count: 1);
    answer.complete([_game('a')]);

    expect((await first).single.id, 'a');
    expect((await second).single.id, 'a');
    verify(() => api.getGames('lib', system: 'nes')).called(1);
  });

  test('un échec n\'est pas gardé : la demande suivante repart', () async {
    var calls = 0;
    when(() => api.getGames('lib', system: 'nes')).thenAnswer((_) async {
      if (calls++ == 0) throw StateError('coupé');
      return [_game('a')];
    });

    await expectLater(GameLists.all(api, 'lib', 'nes'), throwsStateError);
    expect(GameLists.knownFirst(api, 'lib', 'nes'), isNull);
    expect(await GameLists.all(api, 'lib', 'nes'), hasLength(1));
    expect(calls, 2);
  });

  test('une console qui a gagné un jeu est relue', () async {
    when(
      () => api.getGames('lib', system: 'nes'),
    ).thenAnswer((_) async => [_game('a')]);

    await GameLists.all(api, 'lib', 'nes', count: 1);
    await GameLists.all(api, 'lib', 'nes', count: 1);
    verify(() => api.getGames('lib', system: 'nes')).called(1);

    expect(GameLists.knownFirst(api, 'lib', 'nes', count: 2), isNull);
    await GameLists.all(api, 'lib', 'nes', count: 2);
    verify(() => api.getGames('lib', system: 'nes')).called(1);
  });

  test('un autre serveur a d\'autres jeux', () async {
    final other = _MockGamesApi();
    when(
      () => api.getSystems('lib'),
    ).thenAnswer((_) async => const [
      GameSystem(id: 'nes', name: 'NES', core: 'nes', gameCount: 1),
    ]);
    when(() => other.getSystems('lib')).thenAnswer((_) async => const []);

    expect(await GameLists.systems(api, 'lib'), hasLength(1));
    expect(GameLists.knownSystems(other, 'lib'), isNull);
    expect(await GameLists.systems(other, 'lib'), isEmpty);
  });

  test('hors RomM, les premiers jeux sont la liste du serveur', () async {
    when(
      () => api.getGames('lib', system: 'nes'),
    ).thenAnswer((_) async => [_game('a'), _game('b')]);

    expect(await GameLists.first(api, 'lib', 'nes', count: 500), hasLength(2));
    expect(await GameLists.all(api, 'lib', 'nes', count: 500), hasLength(2));
    verify(() => api.getGames('lib', system: 'nes')).called(1);
  });
}
