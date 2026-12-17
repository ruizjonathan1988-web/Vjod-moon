// VJOD 5.33 : « Direct » réunit la TV et le Replay.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/direct_hub.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';

MaTvProgram _p(String t, DateTime s, DateTime e) => MaTvProgram(
      title: t,
      start: s,
      end: e,
      subtitle: '',
      description: '',
      image: '',
      category: '',
      episode: '',
    );

MaTvChannel _c(String id, {MaTvProgram? now, MaTvProgram? next}) => MaTvChannel(
      id: id,
      number: int.tryParse(id) ?? 0,
      name: 'Chaîne $id',
      logo: '',
      theme: '',
      country: 'fr',
      quality: '',
      replayDays: 0,
      now: now,
      next: next,
    );

void main() {
  final now = DateTime(2026, 12, 15, 21, 30);
  final on = _p('Le film', DateTime(2026, 12, 15, 21), DateTime(2026, 12, 15, 23));
  final later = _p('La suite', DateTime(2026, 12, 15, 23), DateTime(2026, 12, 16, 0, 30));
  final soon = _p('Le journal', DateTime(2026, 12, 15, 22), DateTime(2026, 12, 15, 22, 30));

  test('En ce moment : seulement ce qui passe, chaque chaîne une fois', () {
    final row = directNowRow([
      _c('1', now: on),
      _c('2'),
      _c('1', now: on),
      _c('3', now: _p('Fini', DateTime(2026, 12, 15, 19), DateTime(2026, 12, 15, 20))),
    ], now);
    expect(row.map((c) => c.id), ['1']);
  });

  test('Juste après : le plus proche d’abord', () {
    final row = directNextRow([_c('1', next: later), _c('2', next: soon), _c('3')], now);
    expect(row.map((c) => c.id), ['2', '1']);
  });

  test('Progression et temps restant', () {
    expect(directProgress(on, now), closeTo(0.25, 0.001));
    expect(directRemaining(on, now), 'reste 1 h 30');
    expect(directRemaining(soon, DateTime(2026, 12, 15, 22, 20)), 'reste 10 min');
  });

  test('Thèmes : favoris et récentes d’abord, sans les listes montrées ailleurs', () {
    const server = [
      MaTvCategory(id: 'all', label: 'Toutes les chaînes', kind: 'all', count: 1),
      MaTvCategory(id: 'gen', label: 'Généraliste', kind: 'theme', count: 1),
      MaTvCategory(id: 'replay', label: 'Avec replay', kind: 'replay', count: 1),
      MaTvCategory(id: 'info', label: 'Info', kind: 'theme', count: 1),
    ];
    final themes = directThemes(server, hasFavorites: true, hasRecent: false);
    expect(themes.map((c) => c.id), ['fav', 'gen', 'info']);
  });

  test('Filtres', () {
    expect(directShowsNow(DirectFilter.catchUp), isFalse);
    expect(directShowsCatchUp(DirectFilter.catchUp), isTrue);
    expect(directShowsChannels(DirectFilter.all), isTrue);
    expect(directShowsChannels(DirectFilter.now), isFalse);
  });

  test('Films et Séries : le replay se range au bon endroit', () {
    expect(directIsFilm('Cinéma'), isTrue);
    expect(directIsFilm('Téléfilm'), isTrue);
    expect(directIsFilm('Séries & fictions'), isFalse);
    expect(directIsSeries('Séries & fictions'), isTrue);
    expect(directIsSeries('Feuilleton'), isTrue);
    expect(directIsFilm('Documentaires'), isFalse);
    expect(directIsSeries('Documentaires'), isFalse);
  });

  test('VJOD 5.54 : la dernière chaîne regardée passe en tête', () {
    final row = [_c('a'), _c('b'), _c('c')];
    expect(directLastFirst(row, 'c').map((c) => c.id), ['c', 'a', 'b']);
    expect(directLastFirst(row, 'a').map((c) => c.id), ['a', 'b', 'c']);
    expect(directLastFirst(row, 'z').map((c) => c.id), ['a', 'b', 'c']);
    expect(directLastFirst(row, '').map((c) => c.id), ['a', 'b', 'c']);
  });
}
