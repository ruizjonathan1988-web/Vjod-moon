// VJOD 5.45 : l'onglet Jeux en rangées de jaquettes, comme Films et Séries.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/ui/widgets/game/game_poster_card.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_shelves.dart';
import 'package:server_core/server_core.dart';

class _MockGamesApi extends Mock implements GamesApi {}

GameSystem sys(String id, int n) => GameSystem(id: id, name: id, core: '', gameCount: n);
VjodShelfGame g(String id, String cover) =>
    (game: GameSummary(id: id, title: id, system: 's', core: '', fileName: '$id.zip'), cover: cover);

void main() {
  test('les consoles avec des jeux, les mieux fournies d’abord, bornées', () {
    final out = vjodShelfSystems([sys('gba', 12), sys('vide', 0), sys('n64', 40), sys('nes', 12)], maxRows: 2);
    expect(out.map((s) => s.id), ['n64', 'gba']);
  });

  test('les jeux avec jaquette d’abord, ordre gardé, bornés', () {
    final out = vjodShelfGames([g('a', ''), g('b', 'http://x/b'), g('c', ''), g('d', 'http://x/d')], perRow: 3);
    expect(out.map((e) => e.game.id), ['b', 'd', 'a']);
  });

  test('une console déjà montrée ne revient pas (RomM et serveur, plateformes en double)', () {
    final seen = <String>{};
    final romm = vjodShelfDedupe([
      const GameSystem(id: '3', name: 'Sega Mega Drive/Genesis', core: 'segaMD', gameCount: 1266),
      const GameSystem(id: '9', name: 'Sega Mega Drive/Genesis', core: 'segaMD', gameCount: 1266),
      const GameSystem(id: '4', name: 'Game Boy Color', core: 'gb', gameCount: 115),
    ], seen);
    expect(romm.map((s) => s.id), ['3', '4']);
    final server = vjodShelfDedupe([
      const GameSystem(id: 'genesis-slash-megadrive', name: 'genesis-slash-megadrive', core: 'segaMD', gameCount: 1266),
      const GameSystem(id: 'gba', name: 'gba', core: 'gba', gameCount: 244),
    ], seen);
    expect(server.map((s) => s.id), ['gba']);
  });

  test('un nom de dossier du serveur devient le nom de la console', () {
    expect(vjodShelfTitle(const GameSystem(id: 'dc', name: 'dc', core: 'dc', gameCount: 40)), 'Dreamcast');
    expect(vjodShelfTitle(const GameSystem(id: '3', name: 'Sega Mega Drive/Genesis', core: 'segaMD', gameCount: 1)), 'Sega Mega Drive/Genesis');
  });

  test('la Dreamcast du serveur reçoit son émulateur, plus celui de la PS1', () {
    expect(GameSummary.fromJson({'id': '1', 'system': 'dc', 'core': 'psx'}).core, 'dc');
    expect(GameSystem.fromJson({'id': 'dc', 'name': 'dc', 'core': 'psx', 'gameCount': 40}).core, 'dc');
    expect(GameSummary.fromJson({'id': '2', 'system': 'psx', 'core': 'psx'}).core, 'psx');
  });

  // 18/12 : sur la box, à la télécommande, « Tout voir » était inatteignable.
  testWidgets('télécommande : Haut depuis une jaquette va sur « Tout voir », Bas y revient', (tester) async {
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    VjodGameShelf shelf(String id) => VjodGameShelf(
          libraryId: 'romm',
          system: GameSystem(id: id, name: id, core: '', gameCount: 81),
          games: [for (var i = 0; i < 12; i++) g('$id-$i', '')],
        );
    final opened = <String>[];
    await tester.binding.setSurfaceSize(const Size(1280, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(ThemeRegistry.active),
      home: Scaffold(
        body: ListView(
          children: [
            for (final s in [shelf('nes'), shelf('psx')])
              VjodGameShelfRow(
                shelf: s,
                onOpenGame: (_, _) {},
                onOpenSystem: (s) => opened.add(s.system.id),
              ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // Une jaquette du milieu de la seconde rangée, loin du bouton.
    final card = find.byKey(const ValueKey('shelf-romm-psx-3'));
    Focus.of(tester.element(find.descendant(of: card, matching: find.byType(GestureDetector)).first)).requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final seeAll = find.byKey(const ValueKey('tout-voir-romm-psx'));
    expect(Focus.of(tester.element(find.descendant(of: seeAll, matching: find.byType(GestureDetector)).first)).hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opened, ['psx']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.descendant(of: card, matching: find.byType(GestureDetector)).first)).hasPrimaryFocus, isTrue);
  });

  // Les rangées ne se construisent plus toutes d'avance : Bas doit quand même
  // trouver la suivante jusqu'au bout.
  testWidgets('télécommande : Bas descend console par console, sans en sauter', (tester) async {
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(ThemeRegistry.active),
      home: Scaffold(
        body: ListView(
          scrollCacheExtent: const ScrollCacheExtent.viewport(1),
          children: [
            for (var c = 0; c < 20; c++)
              VjodGameShelfRow(
                shelf: VjodGameShelf(
                  libraryId: 'romm',
                  system: GameSystem(id: 'c$c', name: 'c$c', core: '', gameCount: 12),
                  games: [for (var i = 0; i < 12; i++) g('c$c-$i', '')],
                ),
                onOpenGame: (_, _) {},
                onOpenSystem: (_) {},
              ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList(find.byType(VjodGameShelfRow, skipOffstage: false)).length,
      lessThan(10),
      reason: 'les rangées loin de l’écran ne se construisent pas',
    );

    final first = find.byKey(const ValueKey('shelf-romm-c0-0'));
    Focus.of(tester.element(find.descendant(of: first, matching: find.byType(GestureDetector)).first)).requestFocus();
    await tester.pumpAndSettle();
    for (var c = 1; c < 20; c++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final card = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<GamePosterCard>();
      expect(card?.key, ValueKey('shelf-romm-c$c-0'));
    }
  });

  group('lecture des consoles', () {
    late _MockGamesApi api;

    setUp(() {
      GameLists.clear();
      api = _MockGamesApi();
      when(
        () => api.thumbUrl(
          libraryId: any(named: 'libraryId'),
          gameId: any(named: 'gameId'),
          kind: any(named: 'kind'),
        ),
      ).thenReturn('');
    });

    List<VjodGameSource> sources(int consoles) => [
      (
        libraryId: 'retro',
        api: api,
        systems: [for (var i = 0; i < consoles; i++) sys('s$i', 99 - i)],
      ),
    ];
    List<String> ids(List<VjodGameShelf> shelves) => [for (final s in shelves) s.system.id];

    test('les rangées arrivent du haut vers le bas, même si celle du dessous répond d’abord', () async {
      final slow = Completer<List<GameSummary>>();
      when(() => api.getGames('retro', system: any(named: 'system'))).thenAnswer(
        (call) => call.namedArguments[#system] == 's0' ? slow.future : Future.value([g('a', '').game]),
      );
      final seen = <List<String>>[];
      final loading = VjodGameShelvesLoader.load(sources(3), onProgress: (shelves) => seen.add(ids(shelves)));
      await pumpEventQueue();
      expect(seen, isEmpty);

      slow.complete([g('b', '').game]);
      final read = await loading;
      expect(ids(read.shelves), ['s0', 's1', 's2']);
      expect(seen.last, ['s0', 's1', 's2']);
      expect(read.missing, isFalse);
    });

    test('une console muette manque, puis est la seule redemandée', () async {
      var down = true;
      when(() => api.getGames('retro', system: any(named: 'system'))).thenAnswer((call) async {
        if (down && call.namedArguments[#system] == 's1') throw StateError('coupé');
        return [g('a', '').game];
      });
      final first = await VjodGameShelvesLoader.load(sources(3));
      expect(ids(first.shelves), ['s0', 's2']);
      expect(first.missing, isTrue);
      expect(VjodGameShelvesLoader.cached(sources(3)), isNull);

      down = false;
      final second = await VjodGameShelvesLoader.load(sources(3));
      expect(ids(second.shelves), ['s0', 's1', 's2']);
      expect(second.missing, isFalse);
      expect(VjodGameShelvesLoader.cached(sources(3)), hasLength(3));
      verify(() => api.getGames('retro', system: 's0')).called(1);
      verify(() => api.getGames('retro', system: 's1')).called(2);
    });

    test('une source coupée n’est pas attendue console par console', () async {
      var asked = 0;
      when(() => api.getGames('retro', system: any(named: 'system'))).thenAnswer((_) async {
        asked++;
        throw StateError('coupé');
      });
      final read = await VjodGameShelvesLoader.load(sources(30));
      expect(read.shelves, isEmpty);
      expect(read.missing, isTrue);
      expect(asked, lessThan(12));
    });

    test('la recherche dit combien de consoles restent à lire', () async {
      when(
        () => api.getGames('retro', system: any(named: 'system')),
      ).thenAnswer((call) async => [g('${call.namedArguments[#system]}-a', '').game]);
      final left = <int>[];
      final read = await VjodGameShelvesLoader.searchItems(sources(2), onProgress: (_, n) => left.add(n));
      expect(left, [1, 0]);
      expect([for (final i in read.items) i.game.id], ['s0-a', 's1-a']);
      expect(read.missing, isFalse);
    });
  });
}
