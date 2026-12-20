import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/iptv_versions.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

XtreamTitle _copy(String id, String tag, {List<String> qualities = const []}) => XtreamTitle(
      kind: XtreamKind.movie,
      id: id,
      name: 'Dune (2021)',
      tag: tag,
      poster: '',
      extension: 'mkv',
      searchKey: 'dune 2021',
      tmdbId: '438631',
      qualities: qualities,
    );

void main() {
  group('Versions dans le lecteur Ma TV', () {
    final fr = _copy('1', 'FR', qualities: ['4K', '1080p']);
    final fr2 = _copy('2', 'VF');
    final en = _copy('3', 'EN');
    final ru = _copy('4', 'RU');

    test('une ligne par fichier quand Ma TV les donne, sinon par qualité, langues du profil d\'abord', () {
      final v = iptvVersions(
        [ru, en, fr],
        {
          '3': [
            const MaTvVodSource(source: 7, provider: 'a.example', quality: '1080p', height: 1080, langs: ['en']),
          ],
        },
        preferred: ['FR', 'EN'],
      );
      expect(v.map((e) => e.label).toList(), [
        'Français · 4K',
        'Français · 1080p',
        'Anglais · 1080p (vérifiée) · VO anglaise',
        'Russe · qualité non indiquée',
      ]);
      expect(v[2].source, 7);
      expect(v[2].details, contains('a.example'));
    });

    test('la version qui joue est reconnue', () {
      final v = iptvVersions([fr], const {});
      expect(v[1].isPlaying(copyId: '1', quality: '1080p'), isTrue);
      expect(v[0].isPlaying(copyId: '1', quality: '1080p'), isFalse);
      expect(v[1].isPlaying(copyId: '2', quality: '1080p'), isFalse);
      const f = IptvVersion(copy: XtreamTitle(kind: XtreamKind.movie, id: '1', name: '', tag: '', poster: '', extension: '', searchKey: ''), source: 5, label: '');
      expect(f.isPlaying(copyId: '1', source: 5), isTrue);
      expect(f.isPlaying(copyId: '1', source: 6), isFalse);
      expect(f.isPlaying(copyId: '1'), isFalse);
    });

    test('bascule : même langue d\'abord, puis les langues du profil, jamais une autre', () {
      final copies = [fr, en, ru, fr2];
      expect(nextVersionToTry(copies, currentId: '1', preferred: ['FR', 'EN'])?.id, '2');
      expect(nextVersionToTry(copies, currentId: '1', tried: {'2'}, preferred: ['FR', 'EN'])?.id, '3');
      expect(nextVersionToTry(copies, currentId: '1', tried: {'2', '3'}, preferred: ['FR', 'EN']), isNull);
      // Sans langues choisies : seulement la même langue.
      expect(nextVersionToTry(copies, currentId: '3'), isNull);
      expect(iptvMaxAutoVersions, greaterThan(0));
    });

    test('le même épisode dans une autre copie de la série', () {
      const info = XtreamSeriesInfo(plot: '', cover: '', seasons: {
        2: [
          XtreamEpisode(id: 'a', season: 2, number: 1, title: '', extension: 'mkv'),
          XtreamEpisode(id: 'b', season: 2, number: 3, title: '', extension: 'mkv'),
        ],
      });
      expect(sameEpisode(info, season: 2, number: 3)?.id, 'b');
      expect(sameEpisode(info, season: 1, number: 3), isNull);
      expect(sameEpisode(info, season: 0, number: 0), isNull);
    });
  });
}
