import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/game_cores.dart';
import 'package:moonfin/util/games/emulator_install.dart';
import 'package:moonfin/util/games/external_emulators.dart';
import 'package:moonfin/util/games/game_ready.dart';
import 'package:moonfin/util/games/game_keep.dart';

void main() {
  group('Émulateurs installés (VJOD 5.48)', () {
    test('choix par console : lus et écrits, « auto » n\'est pas stocké', () {
      final raw = encodeExternalChoices({'gamecube': 'dolphin', 'psp': externalChoiceAuto, 'nds': externalChoiceBuiltIn});
      expect(raw, 'gamecube=dolphin|nds=vjod');
      expect(decodeExternalChoices(raw), {'gamecube': 'dolphin', 'nds': 'vjod'});
      expect(decodeExternalChoices(''), isEmpty);
    });

    test('automatique : l\'émulateur installé, sinon VJOD', () {
      expect(pickExternalEmulator('gamecube', externalChoiceAuto, const {})?.emulator, isNull);
      final dolphin = pickExternalEmulator('gamecube', externalChoiceAuto, const {'org.dolphinemu.handheld'});
      expect(dolphin?.emulator.name, 'Dolphin');
      expect(dolphin?.package, 'org.dolphinemu.handheld');
      expect(pickExternalEmulator('nds', 'auto', const {'me.magnum.melonds'})?.emulator.id, 'melonds');
      expect(pickExternalEmulator('psp', 'auto', const {'org.ppsspp.ppsspp'})?.emulator.id, 'ppsspp');
      expect(pickExternalEmulator('dc', 'auto', const {'com.flycast.emulator'})?.emulator.id, 'flycast');
    });

    test('« Toujours dans VJOD » l\'emporte, et les petites consoles restent dans VJOD', () {
      expect(pickExternalEmulator('gamecube', externalChoiceBuiltIn, const {'org.dolphinemu.dolphinemu'}), isNull);
      expect(pickExternalEmulator('snes', externalChoiceAuto, const {'org.dolphinemu.dolphinemu'}), isNull);
      expect(pickExternalEmulator('gba', externalChoiceAuto, const {'com.retroarch'}), isNull);
    });

    test('un jeu fait de plusieurs fichiers ne s\'ouvre pas ailleurs', () {
      expect(externalCanOpen('/x/jeu.iso'), isTrue);
      expect(externalCanOpen('/x/jeu.chd'), isTrue);
      expect(externalCanOpen('/x/jeu.nds'), isTrue);
      expect(externalCanOpen('/x/jeu.CUE'), isFalse);
      expect(externalCanOpen('/x/jeu.gdi'), isFalse);
      expect(externalCanOpen('/x/jeu.m3u'), isFalse);
    });
  });

  group('Jeux gardés sur l\'appareil', () {
    final t0 = DateTime(2026, 12, 1);
    const gb = 1024 * 1024 * 1024;
    final games = <KeptGame>[
      (path: 'a', bytes: 4 * gb, lastUsed: t0),
      (path: 'b', bytes: 3 * gb, lastUsed: t0.add(const Duration(days: 2))),
      (path: 'c', bytes: 2 * gb, lastUsed: t0.add(const Duration(days: 1))),
    ];

    test('sous la limite : rien ne part', () {
      expect(gamesToTrim(games, limitBytes: 10 * gb), isEmpty);
    });

    test('au-delà : les plus anciens partent d\'abord, jamais le jeu lancé', () {
      expect(gamesToTrim(games, limitBytes: 6 * gb), ['a']);
      expect(gamesToTrim(games, limitBytes: 3 * gb), ['a', 'c']);
      expect(gamesToTrim(games, limitBytes: 3 * gb, keepPath: 'a'), ['c', 'b']);
      expect(gamesToTrim(games, limitBytes: 9 * gb, reserveBytes: 2 * gb), ['a']);
    });
  });

  group('Presque invisible (VJOD 5.49)', () {
    test('sur un appareil puissant, DS et PSP restent dans VJOD ; GameCube et Dreamcast partent', () {
      const all = {'me.magnum.melonds', 'org.ppsspp.ppsspp', 'org.dolphinemu.dolphinemu', 'com.flycast.emulator'};
      expect(pickExternalEmulator('nds', 'auto', all, strongDevice: true), isNull);
      expect(pickExternalEmulator('psp', 'auto', all, strongDevice: true), isNull);
      expect(pickExternalEmulator('gamecube', 'auto', all, strongDevice: true)?.emulator.id, 'dolphin');
      expect(pickExternalEmulator('dc', 'auto', all, strongDevice: true)?.emulator.id, 'flycast');
      // Choisi à la main : respecté même sur un appareil puissant.
      expect(pickExternalEmulator('nds', 'melonds', all, strongDevice: true)?.emulator.id, 'melonds');
      expect(pickExternalEmulator('psp', 'auto', all)?.emulator.id, 'ppsspp');
    });

    test('appareil puissant : 8 cœurs, 6 Go, pas une TV, pas en marche allégée', () {
      const gb = 1024 * 1024 * 1024;
      expect(strongGameDevice(light: false, isTv: false, cpus: 8, totalMem: 12 * gb), isTrue);
      expect(strongGameDevice(light: false, isTv: false, cpus: 8, totalMem: 5.6 * gb), isTrue);
      expect(strongGameDevice(light: false, isTv: false, cpus: 8, totalMem: 4 * gb), isFalse);
      expect(strongGameDevice(light: false, isTv: true, cpus: 8, totalMem: 12 * gb), isFalse);
      expect(strongGameDevice(light: true, isTv: false, cpus: 8, totalMem: 12 * gb), isFalse);
      expect(strongGameDevice(light: false, isTv: false, cpus: 4, totalMem: 12 * gb), isFalse);
      expect(strongGameDevice(light: false, isTv: false, cpus: 8, totalMem: null), isFalse);
    });

    test('préréglages : image plus fine si puissant, sans écraser un choix', () {
      final strong = withCoreOptionDefaults('ppsspp', null, tier: GameDeviceTier.strong)!;
      expect(strong['ppsspp_internal_resolution'], '960x544');
      final chosen = withCoreOptionDefaults('ppsspp', {'ppsspp_internal_resolution': '1440x816'},
          tier: GameDeviceTier.strong)!;
      expect(chosen['ppsspp_internal_resolution'], '1440x816');
      expect(withCoreOptionDefaults('ppsspp', null, tier: GameDeviceTier.normal), isNull);
    });

    test('préréglages : un petit appareil garde la résolution d\'origine', () {
      final light = withCoreOptionDefaults('flycast', {'reicast_internal_resolution': '1280x960'},
          tier: GameDeviceTier.light)!;
      expect(light['reicast_internal_resolution'], '640x480');
      expect(withCoreOptionDefaults('melonds', null, tier: GameDeviceTier.normal)!['melonds_threaded_renderer'], 'enabled');
      expect(withCoreOptionDefaults('snes9x', null, tier: GameDeviceTier.light), isNull);
    });

    test('chaque préréglage vise un cœur du catalogue', () {
      final ids = gameCoreCatalog.map((c) => c.coreId).toSet();
      for (final id in [...strongCoreOptionDefaults.keys, ...lightCoreOptionOverrides.keys, ...vjodCoreOptionDefaults.keys]) {
        expect(ids, contains(id));
      }
    });

    test('préchargement : la fiche d\'un jeu récent se relit depuis sa route', () {
      expect(gameIdsFromRoute('/game/lib1/jeu%2042'), ('lib1', 'jeu 42'));
      expect(gameIdsFromRoute('/game/lib1/42?server=9'), ('lib1', '42'));
      expect(gameIdsFromRoute('/films/1'), isNull);
      expect(gameIdsFromRoute('/game/lib1'), isNull);
    });
  });

  group('Proposer un émulateur une seule fois', () {
    test('proposé quand VJOD ne suffit pas et qu\'il manque', () {
      bool ask(String core, {String choice = 'auto', Set<String> installed = const {}, bool strong = false, Set<String> asked = const {}}) =>
          shouldSuggestEmulator(core, choice: choice, installed: installed, strongDevice: strong, alreadyAsked: asked);
      expect(ask('gamecube'), isTrue);
      expect(ask('gamecube', strong: true), isTrue);
      expect(ask('nds', strong: true), isFalse); // VJOD suffit
      expect(ask('psp'), isTrue);
      expect(ask('gamecube', installed: {'org.dolphinemu.dolphinemu'}), isFalse); // déjà là
      expect(ask('gamecube', asked: {'gamecube'}), isFalse); // déjà demandé
      expect(ask('gamecube', choice: 'vjod'), isFalse); // choisi à la main
      expect(ask('snes'), isFalse); // petite console
    });
  });

  group('Installer l\'émulateur depuis VJOD (5.50)', () {
    test('le bon APK d\'une version GitHub', () {
      expect(pickGithubApk(['app-gitHub-prod-release.apk', '2.0.1.zip'], prefer: 'gitHub'), 'app-gitHub-prod-release.apk');
      expect(pickGithubApk(['flycast-2.7.apk', 'flycast-2.7.appx', 'flycast-win64-2.7.zip']), 'flycast-2.7.apk');
      expect(pickGithubApk(['x-x86_64.apk', 'x-arm64.apk']), 'x-arm64.apk');
      expect(pickGithubApk(['source.zip']), isNull);
    });

    test('le lien d\'APK sur la page officielle', () {
      final ppsspp = emulatorApkSources['ppsspp']!;
      expect(
        findApkLink('<a href="/files/2_0/ppsspp.apk">Télécharger</a>', ppsspp.pattern!, Uri.parse(ppsspp.page!)),
        Uri.parse('https://www.ppsspp.org/files/2_0/ppsspp.apk'),
      );
      final dolphin = emulatorApkSources['dolphin']!;
      expect(
        findApkLink('<a href="https://dl.dolphin-emu.org/releases/2609b/dolphin-2609b.apk">', dolphin.pattern!, Uri.parse(dolphin.page!)),
        Uri.parse('https://dl.dolphin-emu.org/releases/2609b/dolphin-2609b.apk'),
      );
      expect(findApkLink('<p>rien</p>', dolphin.pattern!, Uri.parse(dolphin.page!)), isNull);
    });

    // Le panneau des réglages a son propre navigateur : sa page se fermait, et
    // « Téléchargement… » restait affiché pour toujours.
    testWidgets('installer depuis les réglages ferme la fenêtre, pas la page', (tester) async {
      const canal = MethodChannel('org.moonfin.vjod/emulators');
      final messager = tester.binding.defaultBinaryMessenger;
      messager.setMockMethodCallHandler(canal, (_) async => false);
      addTearDown(() => messager.setMockMethodCallHandler(canal, null));
      await tester.pumpWidget(MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => installEmulatorWithProgress(
                  context,
                  externalEmulatorsByCore['gamecube']!.first,
                ),
                child: const Text('Installer'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Installer'));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(find.text('Installer'), findsOneWidget);
      expect(find.text('Installation de Dolphin'), findsNothing);
      // Ni téléchargement, ni Play Store pour prendre le relais : c'est dit.
      expect(find.text(EmulatorInstall.failed.message('Dolphin')!), findsOneWidget);
    });

    test('autorisation refusée : ce n\'est pas une réussite', () {
      expect(EmulatorInstall.handedOver.message('Dolphin'), isNull);
      expect(
        EmulatorInstall.notAllowed.message('Dolphin'),
        startsWith('Sans l\'autorisation, Dolphin n\'est pas installé.'),
      );
    });

    test('chaque émulateur proposé a sa source officielle', () {
      for (final list in externalEmulatorsByCore.values) {
        for (final e in list) {
          expect(emulatorApkSources.containsKey(e.id), isTrue, reason: e.id);
        }
      }
    });
  });
}
