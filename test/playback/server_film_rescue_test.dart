import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/playback/server_film_rescue.dart';

XtreamTitle _copy(String tag, {XtreamKind kind = XtreamKind.movie}) => XtreamTitle(
  kind: kind,
  id: 'id-$tag',
  name: 'Coco',
  tag: tag,
  poster: '',
  extension: 'mkv',
  searchKey: 'coco',
);

void main() {
  setUp(ServerFilmRescue.resetForTest);

  group('Relais Ma TV : un film du serveur bloqué 20 s passe sur Ma TV', () {
    test('rien ne bouge pendant 20 s au démarrage : relais', () {
      final watch = StuckWatch();
      final t0 = DateTime(2026, 12, 20, 10);
      for (var s = 0; s < 20; s += 2) {
        expect(
          watch.observe(t0.add(Duration(seconds: s)), Duration.zero, waiting: true),
          isFalse,
          reason: '$s s',
        );
      }
      expect(watch.observe(t0.add(const Duration(seconds: 20)), Duration.zero, waiting: true), isTrue);
    });

    test('un film qui démarre en 15 s n\'est jamais relayé', () {
      final watch = StuckWatch();
      final t0 = DateTime(2026, 12, 20, 10);
      for (var s = 0; s <= 14; s += 2) {
        watch.observe(t0.add(Duration(seconds: s)), Duration.zero, waiting: true);
      }
      // L'image arrive, la lecture avance : plus rien à relayer.
      for (var s = 16; s <= 60; s += 2) {
        final pos = Duration(seconds: s - 16);
        expect(watch.observe(t0.add(Duration(seconds: s)), pos, waiting: false), isFalse);
      }
    });

    test('une pause voulue, même longue, ne déclenche rien', () {
      final watch = StuckWatch();
      final t0 = DateTime(2026, 12, 20, 10);
      for (var s = 0; s <= 300; s += 2) {
        expect(
          watch.observe(t0.add(Duration(seconds: s)), const Duration(minutes: 30), waiting: false),
          isFalse,
        );
      }
    });

    test('bloqué en pleine lecture : relais au bout de 20 s, pas avant', () {
      final watch = StuckWatch();
      final t0 = DateTime(2026, 12, 20, 10);
      // Lecture normale jusqu'à 40:00.
      for (var s = 0; s <= 10; s += 2) {
        watch.observe(
          t0.add(Duration(seconds: s)),
          const Duration(minutes: 40) + Duration(seconds: s),
          waiting: false,
        );
      }
      const frozen = Duration(minutes: 40, seconds: 10);
      expect(watch.observe(t0.add(const Duration(seconds: 12)), frozen, waiting: true), isFalse);
      expect(watch.observe(t0.add(const Duration(seconds: 30)), frozen, waiting: true), isFalse);
      expect(watch.observe(t0.add(const Duration(seconds: 32)), frozen, waiting: true), isTrue);
    });

    test('un chargement où la lecture avance quand même ne déclenche rien', () {
      final watch = StuckWatch();
      final t0 = DateTime(2026, 12, 20, 10);
      for (var s = 0; s <= 60; s += 2) {
        expect(
          watch.observe(t0.add(Duration(seconds: s)), Duration(seconds: s), waiting: true),
          isFalse,
        );
      }
    });

    test('le relais n\'est demandé que pour le film armé, une seule fois', () {
      expect(ServerFilmRescue.isArmed('coco'), isFalse);
      ServerFilmRescue.request('coco', Duration.zero);
      expect(ServerFilmRescue.take('coco'), isNull);

      ServerFilmRescue.arm('coco');
      expect(ServerFilmRescue.isArmed('coco'), isTrue);
      expect(ServerFilmRescue.isArmed('autre'), isFalse);
      ServerFilmRescue.request('coco', const Duration(minutes: 12));
      expect(ServerFilmRescue.isArmed('coco'), isFalse, reason: 'déjà demandé');
      expect(ServerFilmRescue.take('coco'), const Duration(minutes: 12));
      // Désarmé ensuite.
      expect(ServerFilmRescue.take('coco'), isNull);
      expect(ServerFilmRescue.isArmed('coco'), isFalse);
    });

    test('lecteur fermé sans souci : pas de Ma TV, et le relais est désarmé', () {
      ServerFilmRescue.arm('coco');
      expect(ServerFilmRescue.take('coco'), isNull);
      expect(ServerFilmRescue.isArmed('coco'), isFalse);
    });

    test('la copie choisie est dans une langue du profil, le français sinon', () {
      final copies = [_copy('AR'), _copy('EN'), _copy('FR'), _copy('ES')];
      expect(ServerFilmRescue.copyFor(copies, const [])?.tag, 'FR');
      expect(ServerFilmRescue.copyFor(copies, const ['EN', 'FR'])?.tag, 'EN');
      expect(ServerFilmRescue.copyFor(copies, const ['VF'])?.tag, 'FR');
      // Pas de copie dans la langue : pas de relais (pas de film en arabe à la place).
      expect(ServerFilmRescue.copyFor([_copy('AR'), _copy('ES')], const []), isNull);
      // Une série n'est jamais un relais de film.
      expect(ServerFilmRescue.copyFor([_copy('FR', kind: XtreamKind.series)], const []), isNull);
    });
  });
}
