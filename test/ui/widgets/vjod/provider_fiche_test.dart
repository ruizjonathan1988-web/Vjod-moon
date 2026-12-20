// Un film ou une série de Ma TV s'ouvre sur la même fiche que les titres du
// serveur, sauf quand elle ne peut pas s'ouvrir : on lance alors le titre
// comme avant.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/provider_play.dart';

void main() {
  test('un film avec identifiant TMDB ouvre sa fiche de film', () {
    final r = providerFicheRoute(series: false, tmdbId: '603', title: 'Matrix', fichesReady: true);
    expect(r, isNotNull);
    final uri = Uri.parse(r!);
    expect(uri.path, '/seerr/media/603');
    expect(uri.queryParameters['mediaType'], 'movie');
    expect(uri.queryParameters['title'], 'Matrix');
  });

  test('une série ouvre sa fiche de série', () {
    final r = providerFicheRoute(series: true, tmdbId: ' 1399 ', fichesReady: true);
    expect(Uri.parse(r!).path, '/seerr/media/1399');
    expect(Uri.parse(r).queryParameters['mediaType'], 'tv');
  });

  test('sans identifiant TMDB valable, pas de fiche', () {
    for (final id in [null, '', '0', 'abc', '-3']) {
      expect(providerFicheRoute(series: false, tmdbId: id, fichesReady: true), isNull, reason: '$id');
    }
  });

  test('fiches indisponibles : lancement direct', () {
    expect(providerFicheRoute(series: false, tmdbId: '603', fichesReady: false), isNull);
  });

  test('mode simple : lancement d\'un appui, comme avant', () {
    expect(providerFicheRoute(series: false, tmdbId: '603', fichesReady: true, simple: true), isNull);
  });
}
