import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';

void main() {
  test('what is playing travels through the player route and back', () {
    const w = IptvWatch(
      kind: 'series',
      id: '7',
      name: 'Lupin',
      tmdb: '96677',
      poster: 'https://img/p.jpg',
      ep: '3-9001',
      ext: 'mkv',
      season: 1,
      episode: 2,
      epName: 'Chapitre 2',
    );
    final back = IptvWatch.fromQuery({'url': 'x', ...w.toQuery()})!;
    expect(back.isSeries, isTrue);
    expect(back.id, '7');
    expect(back.ep, '3-9001');
    expect(back.season, 1);
    expect(back.episode, 2);
    expect(back.tmdb, '96677');
    expect(IptvWatch.fromQuery({'url': 'x'}), isNull, reason: 'a playback that keeps nothing');
  });

  test('la place d’un enregistrement : un numéro que Ma TV accepte, et retrouvé au retour', () {
    final w = IptvWatch.recordingAt('https://x.fr/iptv/tv/rec/0a1b2c3d4e5f.ts?k=1', name: 'Capital')!;
    // La règle de Ma TV (`_ident` dans vod.py) ; hors d'elle, rien n'est gardé.
    expect(w.id, matches(RegExp(r'^[a-z]{2,8}-[0-9a-f]{6,16}$')));
    final back = IptvWatch.fromQuery({'url': 'x', ...w.toQuery()})!;
    expect(back.isRecording, isTrue);
    expect(IptvWatch.recordingOf(back.kind, back.id), '0a1b2c3d4e5f');
    expect(back.name, 'Capital');
    expect(IptvWatch.recordingAt('https://x.fr/tv/replay/tf1.ts?start=1'), isNull);
    expect(const IptvWatch(kind: 'replay', id: 'ftv-0123456789').isRecording, isFalse);
  });

  test('a saved place reads from Ma TV', () {
    final p = IptvProgress.fromJson({
      'kind': 'movie',
      'id': 42,
      'name': 'Dune',
      'tmdb': '438631',
      'pos': 2700,
      'dur': 9000,
      'done': false,
      'at': 1793289000.5,
      'ext': 'mkv',
    })!;
    expect(p.id, '42');
    expect(p.position, const Duration(minutes: 45));
    expect(p.fraction, closeTo(0.3, 0.001));
    expect(p.resumable, isTrue);
    expect(p.ext, 'mkv');
    final done = IptvProgress.fromJson({'kind': 'movie', 'id': 1, 'pos': 30, 'dur': 9000})!;
    expect(done.resumable, isFalse, reason: 'less than a minute in');
    expect(IptvProgress.fromJson('nope'), isNull);
  });
}
