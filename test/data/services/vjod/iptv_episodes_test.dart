// Les épisodes d'une série Ma TV s'affichent dans la fiche comme ceux du
// serveur : titres nettoyés, saisons, « vu » et « où j'en suis ».
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/iptv_episodes.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

const _series = XtreamTitle(
  kind: XtreamKind.series,
  id: '77',
  name: 'The Tonight Show Starring Jimmy Fallon',
  tag: 'EN',
  poster: 'p.jpg',
  extension: '',
  searchKey: 'tonight',
  tmdbId: '59941',
);

XtreamEpisode _ep(int s, int n, {String image = ''}) => XtreamEpisode(
      id: 'e$s$n',
      season: s,
      number: n,
      title: 'The Tonight Show Starring Jimmy Fallon - S0${s}E0$n - Invité $n',
      extension: 'mp4',
      image: image,
    );

final _info = XtreamSeriesInfo(plot: '', cover: '', seasons: {
  1: [_ep(1, 1, image: 'img.jpg'), _ep(1, 2), _ep(1, 3)],
  7: [_ep(7, 1)],
});

IptvProgress _at(int s, int n, {bool done = false}) => IptvProgress(
      kind: 'series',
      id: '77',
      name: '',
      tmdb: '',
      poster: '',
      position: const Duration(minutes: 10),
      duration: const Duration(minutes: 40),
      done: done,
      at: DateTime(2026),
      ep: 'e$s$n',
      season: s,
      episode: n,
    );

void main() {
  group('cleanEpisodeTitle', () {
    test('retire le nom de la série et S01E01', () {
      expect(
        cleanEpisodeTitle('The Tonight Show Starring Jimmy Fallon - S01E01 - Will Smith, U2',
            series: 'The Tonight Show Starring Jimmy Fallon', number: 1),
        'Will Smith, U2',
      );
    });
    test('le nom de la série n\'est retiré que devant un séparateur', () {
      expect(cleanEpisodeTitle('Dune Messiah', series: 'Dune', number: 1), 'Dune Messiah');
    });
    test('un titre déjà propre ne bouge pas', () {
      expect(cleanEpisodeTitle('Le lotus jaune', series: 'Les Simpson', number: 2), 'Le lotus jaune');
    });
    test('rien après le nettoyage : « Épisode n »', () {
      expect(cleanEpisodeTitle('Les Simpson - S01E04', series: 'Les Simpson', number: 4), 'Épisode 4');
      expect(cleanEpisodeTitle('Episode 5', number: 5), 'Épisode 5');
      // Étiquette de langue et nom de série dans une autre langue.
      expect(
        cleanEpisodeTitle('EN| Law & Order - S25E01 - Day of Reckoning', series: 'New York Police Judiciaire', number: 1),
        'Day of Reckoning',
      );
      expect(cleanEpisodeTitle('FR - Law & Order - S25E02', series: 'New York Police Judiciaire', number: 2), 'Épisode 2');
    });
  });

  group('iptvEpisodeItems', () {
    test('toutes les saisons, dans l\'ordre, comme des épisodes', () {
      final items = iptvEpisodeItems(_info, series: _series, backdrop: 'fond.jpg');
      expect(items.map((e) => '${e.parentIndexNumber}x${e.indexNumber}'), ['1x1', '1x2', '1x3', '7x1']);
      expect(items.every((e) => e.serverId == iptvEpisodeServer && e.type == 'Episode'), isTrue);
      expect(items.first.name, 'Invité 1');
      expect(items.first.rawData['VjodImage'], 'img.jpg');
      expect(items[1].rawData['VjodImage'], 'fond.jpg', reason: 'sans image : celle de la série');
      expect((items.first.rawData['VjodIptv'] as Map)['series'], '77');
    });

    test('avant l\'épisode en cours : vus ; l\'épisode en cours garde sa place', () {
      final items = iptvEpisodeItems(_info, series: _series, progress: _at(1, 2));
      expect(items[0].isPlayed, isTrue);
      expect(items[1].isPlayed, isFalse);
      expect(items[1].playedPercentage, closeTo(25, 0.01));
      expect(items[1].runtime, const Duration(minutes: 40));
      expect(items[2].isPlayed, isFalse);
      expect(iptvNextEpisode(items)!.id, items[1].id);
    });

    test('épisode fini : on passe au suivant', () {
      final items = iptvEpisodeItems(_info, series: _series, progress: _at(1, 3, done: true));
      expect(items[2].isPlayed, isTrue);
      expect(iptvNextEpisode(items)!.parentIndexNumber, 7);
    });

    test('jamais regardée : le premier épisode', () {
      final items = iptvEpisodeItems(_info, series: _series);
      expect(iptvNextEpisode(items)!.id, items.first.id);
      expect(iptvNextEpisode(const []), isNull);
    });
  });
}
