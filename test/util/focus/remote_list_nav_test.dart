// VJOD 5.33 : la télécommande dans les listes de Ma TV.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_guide.dart';
import 'package:moonfin/util/focus/remote_list_nav.dart';

void main() {
  group('un appui fait le tour de la liste', () {
    test('Bas sur la dernière ligne revient à la première', () {
      expect(remoteListStep(9, 1, 10, held: false), 0);
    });
    test('Haut sur la première ligne va à la dernière', () {
      expect(remoteListStep(0, -1, 10, held: false), 9);
    });
    test('au milieu, une ligne de plus ou de moins', () {
      expect(remoteListStep(4, 1, 10, held: false), 5);
      expect(remoteListStep(4, -1, 10, held: false), 3);
    });
  });

  group('une touche gardée enfoncée s’arrête au bout', () {
    test('Bas tenu sur la dernière ligne y reste', () {
      expect(remoteListStep(9, 1, 10, held: true), 9);
    });
    test('Haut tenu sur la première ligne y reste', () {
      expect(remoteListStep(0, -1, 10, held: true), 0);
    });
    test('avant le bout, la touche tenue continue de descendre', () {
      expect(remoteListStep(3, 1, 10, held: true), 4);
    });
  });

  group('les pages', () {
    test('une page ne fait pas le tour : elle s’arrête au bout', () {
      expect(remoteListStep(5, remoteListPage, 10, held: false), 9);
      expect(remoteListStep(3, -remoteListPage, 10, held: false), 0);
    });
    test('CH+ descend d’une page, CH− remonte', () {
      expect(remoteListDelta(LogicalKeyboardKey.channelUp), remoteListPage);
      expect(remoteListDelta(LogicalKeyboardKey.channelDown), -remoteListPage);
    });
    test('Avance et Retour rapide paginent toujours', () {
      expect(remoteListDelta(LogicalKeyboardKey.mediaFastForward), remoteListPage);
      expect(remoteListDelta(LogicalKeyboardKey.mediaRewind), -remoteListPage);
    });
    test('Haut et Bas bougent d’une ligne, les autres touches de rien', () {
      expect(remoteListDelta(LogicalKeyboardKey.arrowDown), 1);
      expect(remoteListDelta(LogicalKeyboardKey.arrowUp), -1);
      expect(remoteListDelta(LogicalKeyboardKey.arrowLeft), 0);
      expect(remoteListDelta(LogicalKeyboardKey.select), 0);
    });
  });

  group('cas limites', () {
    test('liste vide ou d’une seule ligne', () {
      expect(remoteListStep(0, 1, 0, held: false), 0);
      expect(remoteListStep(0, 1, 1, held: false), 0);
      expect(remoteListStep(0, -1, 1, held: true), 0);
    });
    test('un index hors de la liste est ramené dedans', () {
      expect(remoteListStep(25, -1, 10, held: true), 8);
    });
  });

  group('évènements clavier', () {
    const down = PhysicalKeyboardKey.arrowDown;
    test('un appui sur Bas en bas de liste fait le tour', () {
      const e = KeyDownEvent(physicalKey: down, logicalKey: LogicalKeyboardKey.arrowDown, timeStamp: Duration.zero);
      expect(remoteListMove(e, 9, 10), 0);
    });
    test('Bas répété (touche tenue) s’arrête au bout', () {
      const e = KeyRepeatEvent(physicalKey: down, logicalKey: LogicalKeyboardKey.arrowDown, timeStamp: Duration.zero);
      expect(remoteListMove(e, 9, 10), 9);
    });
    test('une touche qui ne bouge pas la liste donne null', () {
      const e = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowLeft,
        logicalKey: LogicalKeyboardKey.arrowLeft,
        timeStamp: Duration.zero,
      );
      expect(remoteListMove(e, 3, 10), isNull);
    });
  });

  group('Retour dans le guide', () {
    final now = DateTime(2026, 12, 14, 21, 10);
    test('sur la demi-heure en cours, Retour ferme le guide', () {
      expect(guideAwayFromNow(DateTime(2026, 12, 14, 21, 25), now), isFalse);
      expect(guideAwayFromNow(now, now), isFalse);
    });
    test('plus tard ou plus tôt dans la soirée, Retour ramène d’abord à maintenant', () {
      expect(guideAwayFromNow(DateTime(2026, 12, 14, 22, 0), now), isTrue);
      expect(guideAwayFromNow(DateTime(2026, 12, 14, 20, 50), now), isTrue);
    });
  });
}
