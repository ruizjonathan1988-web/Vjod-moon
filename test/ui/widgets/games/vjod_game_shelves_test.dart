// VJOD 5.45 : l'onglet Jeux en rangées de jaquettes, comme Films et Séries.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_shelves.dart';
import 'package:server_core/server_core.dart';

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
        body: SingleChildScrollView(
          child: VjodGameShelves(
            shelves: [shelf('nes'), shelf('psx')],
            onOpenGame: (_, _) {},
            onOpenSystem: (s) => opened.add(s.system.id),
          ),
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
}
