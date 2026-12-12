import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// VJOD : les messages du lecteur de jeux sont en français. Ce test relit les
/// sources pour qu'aucun ancien message anglais ne revienne.
void main() {
  const files = [
    'lib/ui/screens/playback/native_game_player_screen.dart',
    'lib/ui/screens/playback/game_emulator_screen.dart',
  ];
  const english = [
    "'Could not",
    "'This system is not supported",
    'not supported by this core.',
    "'Leave anyway'",
    "'Keep editing'",
    "_OverlayAction('Exit'",
    "_OverlayAction('Resume'",
    "'Save & exit', null",
    "'Controller settings'",
    "'Connect a Bluetooth",
    "'Exit this game?",
    "'Game not found.'",
    "'Downloading...'",
    "'Starting...'",
  ];

  for (final path in files) {
    test('aucun ancien message anglais dans $path', () {
      final source = File(path).readAsStringSync();
      for (final phrase in english) {
        expect(source.contains(phrase), isFalse, reason: phrase);
      }
    });
  }

  test('le menu du lecteur parle français', () {
    final source = File(files.first).readAsStringSync();
    for (final phrase in [
      "_OverlayAction('Reprendre'",
      "_OverlayAction('Quitter'",
      "'Aucune manette connectée : tu joues avec la télécommande.'",
    ]) {
      expect(source.contains(phrase), isTrue, reason: phrase);
    }
  });
}
