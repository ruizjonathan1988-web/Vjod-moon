import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/external_emulators.dart';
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
}
