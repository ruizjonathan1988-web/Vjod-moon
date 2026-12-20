// Le lecteur des films Ma TV : vitesse, cadrage, infos, comme le lecteur du
// serveur.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/vjod/vod_engine.dart';
import 'package:moonfin/util/vjod_player_extras.dart';

void main() {
  test('vitesses : normale au milieu, écrites à la française', () {
    expect(vjodSpeeds, contains(1.0));
    expect(speedLabel(1), 'Normale');
    expect(speedLabel(1.25), '×1,25');
    expect(speedLabel(1.5), '×1,5');
    expect(speedLabel(2), '×2');
    expect(speedLabel(0.75), '×0,75');
  });

  test('cadrage : Adapter, Remplir, Étirer, puis on revient', () {
    expect(VodZoom.fit.next, VodZoom.fill);
    expect(VodZoom.fill.next, VodZoom.stretch);
    expect(VodZoom.stretch.next, VodZoom.fit);
    expect(VodZoom.fill.fit, BoxFit.cover);
    expect(VodZoom.fill.wire, 'zoomToFill');
  });

  test('qualité d\'image d\'après la hauteur', () {
    expect(pictureLabel(2160), '4K');
    expect(pictureLabel(1080), '1080p');
    expect(pictureLabel(720), '720p');
    expect(pictureLabel(480), '480p');
    expect(pictureLabel(null), 'inconnue');
  });

  test('heure de fin selon la vitesse', () {
    final now = DateTime(2026, 12, 20, 21, 0);
    expect(endsAtLabel(Duration.zero, const Duration(hours: 2), now), '23:00');
    expect(endsAtLabel(Duration.zero, const Duration(hours: 2), now, speed: 2), '22:00');
    expect(endsAtLabel(const Duration(hours: 2), const Duration(hours: 2), now), isNull);
    expect(endsAtLabel(Duration.zero, Duration.zero, now), isNull);
  });

  test('infos : les lignes utiles, sans les vides', () {
    final lines = playerInfoLines(
      title: 'Dune',
      engine: 'ExoPlayer',
      height: 1080,
      audio: 'Français',
      subtitles: '',
      position: const Duration(minutes: 30),
      duration: const Duration(hours: 2),
      speed: 1,
      now: DateTime(2026, 12, 20, 21, 0),
    );
    final m = {for (final (k, v) in lines) k: v};
    expect(m['Titre'], 'Dune');
    expect(m['Image'], '1080p');
    expect(m['Sous-titres'], 'Désactivés');
    expect(m['Position'], '30:00 / 2:00:00');
    expect(m['Fin prévue'], 'à 22:30');
    expect(m['Vitesse'], 'Normale');
    expect(m['Lecteur'], 'ExoPlayer');
  });
}
