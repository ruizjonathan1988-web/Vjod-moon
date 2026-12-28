import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/games/game_cartridge.dart';
import 'package:moonfin/ui/widgets/games/vjod_console_bar.dart';
import 'package:moonfin/ui/widgets/games/vjod_recent_games.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_section.dart';
import 'package:moonfin_design/moonfin_design.dart';

void main() {
  // Une petite box redessine toute la page à chaque image du défilement.
  group('léger à dessiner', () {
    testWidgets('une coque est lue à sa taille à l’écran', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: SizedBox(
            width: 142,
            height: 100,
            child: GameCartridge(
              shell: gameShellOf(vjodConsoleOf(name: 'snes')),
              label: const SizedBox(),
              lit: true,
            ),
          ),
        ),
      ));
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(2));
      for (final i in images) {
        expect((i.image as ResizeImage).width, 142);
      }
    });

    testWidgets('le fond d’une rubrique est une image, pas un dégradé à calculer', (tester) async {
      ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
      await tester.pumpWidget(const MaterialApp(
        home: SizedBox.expand(child: VjodSectionGlow(VjodSection.jeux)),
      ));
      final glow = find.byType(VjodSectionGlow);
      expect(find.descendant(of: glow, matching: find.byType(Image)), findsOneWidget);
      expect(find.descendant(of: glow, matching: find.byType(DecoratedBox)), findsNothing);
      // Rien n'est dessiné là où la couleur est déjà éteinte.
      expect(tester.getSize(find.byType(Image)).height, closeTo(600 * 0.64, 1));
    });
  });

  group('famille d\'une console', () {
    void family(GameFamily expected, List<String> names) {
      for (final name in names) {
        test('$name : ${expected.label}', () {
          expect(gameFamilyOf(name: name), expected);
        });
      }
    }

    family(GameFamily.sixteen, ['Super Nintendo Entertainment System', 'Mega Drive', 'PC Engine', 'Sega 32X', 'Neo Geo']);
    family(GameFamily.eight, ['Nintendo Entertainment System', 'Famicom', 'Sega Master System', 'Atari 2600']);
    family(GameFamily.sixtyFour, ['Nintendo 64', 'Atari Jaguar']);
    family(GameFamily.portable, ['Game Boy', 'Nintendo DS', 'WonderSwan', 'PlayStation Portable']);
    family(GameFamily.disc, ['PlayStation', 'PlayStation 2', 'PC Engine CD', 'Sega Mega-CD', 'GameCube', 'Wii']);
    family(GameFamily.other, ['Arcade', 'DOS', 'Final Burn Neo', '']);
  });

  test('chaque console se reconnaît sous tous ses noms', () {
    const names = {
      'snes': ['snes', 'sfc', 'sfam', 'super-nintendo', 'Super Famicom', 'Super Nintendo Entertainment System'],
      'megadrive': ['md', 'megadrive', 'genesis', 'segaMD', 'genesis-slash-megadrive', 'Sega Mega Drive/Genesis'],
      'nes': ['nes', 'famicom', 'fc', 'fds', 'Nintendo Entertainment System'],
      'mastersystem': ['sms', 'segaMS', 'mastersystem', 'Sega Master System/Mark III'],
      'n64': ['n64', 'Nintendo 64', 'nintendo64'],
      'gb': ['gb', 'gameboy', 'Game Boy'],
      'gbc': ['gbc', 'gameboycolor', 'Game Boy Color'],
      'gba': ['gba', 'Game Boy Advance', 'gameboyadvance'],
      'psx': ['psx', 'ps1', 'ps', 'psone', 'PlayStation', 'Sony PlayStation 1', 'playstation'],
      'pcengine': ['pce', 'pcengine', 'tg16', 'turbografx-16-slash-pc-engine', 'PC Engine'],
      'neogeo': ['neogeo', 'neogeoaes', 'Neo Geo AES'],
      'neogeocd': ['neogeocd', 'neo-geo-cd'],
      'sega32x': ['32x', 'sega32x', 'Sega 32X', 'Mega Drive 32X'],
      'supergrafx': ['supergrafx', 'PC Engine SuperGrafx'],
      'atari2600': ['atari2600', 'Atari 2600', '2600', 'atarivcs'],
      'atari7800': ['atari7800', 'atari-7800'],
      'gamegear': ['gg', 'gamegear', 'segaGG', 'Sega Game Gear'],
      'ngpc': ['ngp', 'ngpc', 'Neo Geo Pocket Color'],
      'wonderswan': ['ws', 'wsc', 'wonderswan-color'],
      'nds': ['nds', 'ds', 'Nintendo DS'],
      'psp': ['psp', 'PS Portable', 'PlayStation Portable', 'PSP'],
      'virtualboy': ['vb', 'virtualboy', 'Virtual Boy'],
      'saturn': ['saturn', 'segasaturn', 'Sega Saturn'],
      'megacd': ['segacd', 'mega-cd', 'megacd', 'Sega CD'],
      'dreamcast': ['dc', 'dreamcast', 'Sega Dreamcast'],
      'gamecube': ['ngc', 'gc', 'gamecube', 'Nintendo GameCube'],
      '3do': ['3do', '3DO Interactive Multiplayer'],
      'sg-1000': ['sg1000', 'sg-1000', 'Sega SG-1000'],
    };
    names.forEach((key, all) {
      for (final n in all) {
        expect(vjodConsoleOf(name: n)?.key, key, reason: 'nom « $n »');
        expect(vjodConsoleOf(id: n)?.key, key, reason: 'dossier « $n »');
      }
    });
  });

  test('aucune console voisine ni récente ne prend une coque', () {
    for (final n in [
      'PlayStation 2', 'ps2', 'PS 2', 'PS Vita', 'ps-vita', 'PlayStation 3', 'PlayStation Vita', 'Nintendo Switch',
      'Nintendo 3DS', 'Wii', 'Wii U', 'Arcade', 'mame', 'PC Engine CD', 'Xbox', 'DOS', '',
    ]) {
      expect(vjodConsoleOf(name: n), isNull, reason: n);
    }
  });

  test('le nom de la console passe avant celui de son émulateur', () {
    expect(vjodConsoleOf(name: 'Game Boy Color', core: 'gb')?.key, 'gbc');
    expect(vjodConsoleOf(name: 'Sega CD', core: 'segaMD')?.key, 'megacd');
    expect(vjodConsoleOf(id: '12', name: 'Mes jeux', core: 'snes')?.key, 'snes');
    expect(vjodConsoleOf(name: 'PC Engine CD', core: 'pce'), isNull);
  });

  test('la coque suit le pays du fichier', () {
    final snes = vjodConsoleOf(name: 'snes');
    expect(gameShellOf(snes, fileName: 'Jeu (Europe).sfc'), GameShell.snesPalSfc);
    expect(gameShellOf(snes, fileName: 'Jeu (USA).sfc'), GameShell.snesUs);
    expect(gameShellOf(snes, fileName: 'Jeu (USA, Europe).sfc'), GameShell.snesPalSfc);
    final nes = vjodConsoleOf(name: 'nes');
    expect(gameShellOf(nes, fileName: 'Jeu.nes'), GameShell.nes);
    expect(gameShellOf(nes, fileName: 'Jeu (Japan).nes'), GameShell.famicom);
    expect(gameShellOf(nes, system: 'Famicom'), GameShell.famicom);
    expect(gameShellOf(null), GameShell.plain);
  });

  testWidgets('chaque coque et chaque icône existe, à ses proportions', (tester) async {
    await tester.runAsync(() async {
      for (final shell in GameShell.all) {
        final data = await rootBundle.load(shell.asset);
        final image = await decodeImageFromList(data.buffer.asUint8List());
        expect(image.width / image.height, closeTo(shell.ratio, 0.02), reason: shell.name);
        // Déjà percée : le milieu de la fenêtre laisse voir la jaquette.
        final pixels = (await image.toByteData())!;
        final x = (shell.window.center.dx * image.width).floor();
        final y = (shell.window.center.dy * image.height).floor();
        expect(pixels.getUint8((y * image.width + x) * 4 + 3), lessThan(40), reason: shell.name);
      }
      for (final c in vjodConsoles) {
        await rootBundle.load(c.icon);
        expect(GameShell.all, contains(c.shell));
      }
    });
  });

  test('cinq jeux de front sur la télé, jamais plus hauts que la place', () {
    final fit = GameShelfFit.of(960, side: 48);
    expect((960 - 96) / fit.pitch, closeTo(5, 0.001));
    for (final shell in [...GameShell.all, GameShell.plain]) {
      final size = fit.sizeOf(shell);
      expect(size.width, lessThan(fit.pitch));
      expect(size.height, lessThanOrEqualTo(fit.maxHeight + 0.001));
      expect(size.width / size.height, closeTo(shell.ratio, 0.001));
    }
  });

  testWidgets('choisir un jeu ne recharge pas sa jaquette', (tester) async {
    _Cover.loads = 0;
    for (final shell in [GameShell.snesPalSfc, GameShell.plain]) {
      for (final lit in [false, true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                key: ValueKey(shell.name),
                width: 140,
                height: 100,
                child: GameCartridge(shell: shell, label: const _Cover(), lit: lit),
              ),
            ),
          ),
        );
      }
    }
    expect(_Cover.loads, 2, reason: 'une fois par jeu');
  });

  testWidgets('une console qui arrive avant la choisie ne lui prend pas la sélection', (tester) async {
    Future<void> show(List<String> keys) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VjodConsoleBar(
            consoles: [for (final c in vjodConsoles) if (keys.contains(c.key)) c],
            selected: null,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await show(['snes', 'psx']);
    final node = Focus.of(tester.element(find.text('PlayStation')))..requestFocus();
    await tester.pumpAndSettle();
    await show(['snes', 'nes', 'psx']);
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    expect(Focus.of(tester.element(find.text('PlayStation'))), node);
  });

  test('« Reprendre » lit la bibliothèque et le jeu dans l\'adresse', () {
    expect(recentGameIds('/game/romm/12'), (libraryId: 'romm', gameId: '12'));
    expect(recentGameIds('/game/a%20b/local%3A1'), (libraryId: 'a b', gameId: 'local:1'));
    for (final bad in ['', '/game/romm', '/game//1', '/film/romm/1', '/game/a/b/c', '::%']) {
      expect(recentGameIds(bad), isNull, reason: bad);
    }
  });
}

/// Une jaquette qui compte ses chargements.
class _Cover extends StatefulWidget {
  const _Cover();
  static int loads = 0;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  @override
  void initState() {
    super.initState();
    _Cover.loads++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
