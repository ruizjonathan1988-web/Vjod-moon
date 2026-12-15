// VJOD 5.40 : chaque programme de la télé et du replay va dans le bon onglet
// (Films, Séries, Sport). Cas pris sur le vrai replay du 15/12/2026.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/direct_hub.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/ma_tv_replay.dart';

ReplayItem r(String chan, String show, String genre, int min,
        {String cat = '', int season = 0, int episode = 0, String image = ''}) =>
    ReplayItem(
      id: '$chan-$show',
      kind: 'x',
      chan: chan,
      show: show,
      genre: genre,
      cat: cat,
      duration: Duration(minutes: min),
      season: season,
      episode: episode,
      image: image,
    );

MaTvProgram p(String category, int min, {String episode = ''}) => MaTvProgram(
      title: 't',
      start: DateTime(2026, 12, 15, 21),
      end: DateTime(2026, 12, 15, 21).add(Duration(minutes: min)),
      subtitle: '',
      description: '',
      image: '',
      category: category,
      episode: episode,
    );

void main() {
  test('les matchs de RMC Sport ne sont plus des films', () {
    expect(directReplayKind(r('rmcsport1', 'MMA - PFL', 'Cinéma', 180)), DirectKind.sport);
    expect(directReplayKind(r('rmcsport1', 'Judo : Grand Chelem à Tokyo', 'Cinéma', 150)), DirectKind.sport);
  });
  test('un vrai film reste un film', () {
    expect(directReplayKind(r('france-2', 'Frères', 'Cinéma', 102, cat: 'Cinéma')), DirectKind.film);
    expect(directReplayKind(r('france-4', 'Fumer fait tousser', 'Cinéma', 74, cat: 'Cinéma')), DirectKind.film);
  });
  test('les téléfilms vont dans Films, pas dans Séries', () {
    expect(directReplayKind(r('tf1', 'Un ex-fiancé en cadeau', 'Séries & fictions', 90, cat: 'Telefilms')), DirectKind.film);
    expect(directReplayKind(r('france-3', 'Harmonie de Noël', 'Séries & fictions', 91, cat: 'séries & fictions')), DirectKind.film);
  });
  test('les séries restent des séries', () {
    expect(directReplayKind(r('france-2', 'Marianne', 'Séries & fictions', 51, cat: 'séries & fictions', season: 2)), DirectKind.series);
    expect(directReplayKind(r('france-3', 'Les enquêtes de Vera', 'Séries & fictions', 90, cat: 'séries & fictions', season: 14)), DirectKind.series);
    expect(directReplayKind(r('tmc', 'Mentalist', 'Séries & fictions', 50, cat: 'Series')), DirectKind.series);
    expect(directReplayKind(r('tf1', 'New York police judiciaire', 'Séries & fictions', 45, cat: 'Série')), DirectKind.series);
  });
  test('VJOD 5.42 : les longues émissions d’info ou de l’IPTV ne sont pas des films', () {
    expect(directReplayKind(r('rmc', 'Les grandes gueules', 'Cinéma', 180)), DirectKind.other);
    expect(directReplayKind(r('lci', 'LCI Live', 'Cinéma', 120)), DirectKind.other);
    expect(directReplayKind(r('cnews', 'L’heure des pros', 'Cinéma', 90)), DirectKind.other);
    expect(
      directReplayKind(const ReplayItem(id: 'x', kind: 'iptv', chan: 'tf1', show: 'Quotidien', genre: 'Cinéma', duration: Duration(minutes: 100))),
      DirectKind.other,
    );
    expect(directReplayKind(r('france-2', 'Frères', 'Cinéma', 102)), DirectKind.film);
  });
  test('le reste ne va ni dans Films ni dans Séries', () {
    expect(directReplayKind(r('arte', 'Le dessous des cartes', 'Documentaires', 12)), DirectKind.other);
  });
  test('le direct : sport, film, série d’après le guide et la chaîne', () {
    expect(directLiveKind(p('Film', 100), 'LCP'), DirectKind.film);
    expect(directLiveKind(p('Téléfilm', 90), 'TF1'), DirectKind.film);
    expect(directLiveKind(p('Série', 50), 'TMC'), DirectKind.series);
    expect(directLiveKind(p('Film', 120), 'RMC Sport 1'), DirectKind.sport);
    expect(directLiveKind(p('Sport', 120), 'France 2'), DirectKind.sport);
    expect(directLiveKind(p('Fiction', 90), 'France 3'), DirectKind.film);
    expect(directLiveKind(p('Fiction', 52, episode: 'S2E3'), 'France 2'), DirectKind.series);
  });

  test('VJOD 5.43 : les magazines et concerts ne sont pas des séries', () {
    expect(directReplayKind(r('france-5', 'C à vous', 'Séries & fictions', 60, episode: 72)), DirectKind.other);
    expect(directReplayKind(r('france-5', 'C ce soir', 'Séries & fictions', 55, episode: 12)), DirectKind.other);
    expect(directReplayKind(r('france-5', 'Échappées belles', 'Séries & fictions', 90, season: 18)), DirectKind.other);
    expect(directReplayKind(r('france-5', 'Terres de glace', 'Documentaires', 52, cat: 'Documentaires', episode: 3)), DirectKind.other);
    expect(directReplayKind(r('france-2', 'Concert de Noël', 'Arts & spectacles', 95, cat: 'Concerts', episode: 1)), DirectKind.other);
    // Une vraie série reste une série.
    expect(directReplayKind(r('france-2', 'Un si grand soleil', 'Séries & fictions', 26, episode: 1300)), DirectKind.series);
    expect(directReplayKind(r('france-2', 'Marianne', 'Séries & fictions', 51, cat: 'séries & fictions', season: 2)), DirectKind.series);
  });
  test('VJOD 5.43 : Sport « À revoir » ne garde que les matchs avec une image', () {
    expect(directReplayIsMatch(r('rmcsport1', 'MMA - PFL', 'Cinéma', 180, image: 'x')), isTrue);
    expect(directReplayIsMatch(r('rmcsport1', 'MMA - PFL', 'Cinéma', 180)), isFalse);
    expect(directReplayIsMatch(r('france-24', 'Chronique sports', 'Sport', 5, cat: 'Sport', image: 'x')), isFalse);
    expect(directReplayIsMatch(r('beinsports1', 'Ça se passe sur beIN', 'Sport', 30, cat: 'Sport', image: 'x')), isFalse);
  });
}
