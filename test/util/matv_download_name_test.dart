import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/matv_download_name.dart';

void main() {
  group('maTvUrlExtension', () {
    test('extrait une extension normale', () {
      expect(maTvUrlExtension('http://box/movie/u/p/42.mkv'), 'mkv');
      expect(maTvUrlExtension('http://box/movie/u/p/42.mp4'), 'mp4');
      expect(maTvUrlExtension('http://box/movie/u/p/42.TS'), 'ts');
    });

    test('rend vide quand il n\'y a pas d\'extension', () {
      expect(maTvUrlExtension('http://box/live/u/p/7'), '');
      expect(maTvUrlExtension('http://box/movie/u/p/42.'), '');
    });

    test('un point dans le domaine ne compte pas comme extension', () {
      expect(maTvUrlExtension('http://my.box.tv/movie/u/p/42'), '');
      expect(maTvUrlExtension('http://my.box.tv/movie/u/p/42.mkv'), 'mkv');
    });

    test('rejette une fausse extension trop longue', () {
      expect(maTvUrlExtension('http://box/movie/u/p/42.verylong'), '');
    });

    test('ignore la query et garde la vraie extension', () {
      expect(maTvUrlExtension('http://box/movie/u/p/42.mkv?q=720&src=2'), 'mkv');
    });
  });

  group('maTvDownloadName', () {
    test('combine le titre et l\'extension de l\'URL', () {
      expect(
        maTvDownloadName('Denver, le dernier dinosaure', 'http://box/movie/u/p/42.mkv'),
        'Denver, le dernier dinosaure.mkv',
      );
    });

    test('retombe sur le segment d\'URL quand le titre est vide', () {
      expect(maTvDownloadName('', 'http://box/movie/u/p/42.mp4'), '42.mp4');
    });

    test('nettoie les caractères interdits dans un nom de fichier', () {
      expect(maTvDownloadName('A/B:C*?"<>|D', 'http://box/movie/u/p/1.mkv'), 'A B C D.mkv');
    });

    test('sans extension, rend juste le nom', () {
      expect(maTvDownloadName('Film', 'http://box/movie/u/p/7'), 'Film');
    });

    test('un titre vide et une URL sans nom donnent un repli', () {
      expect(maTvDownloadName('', 'http://box/'), 'video');
    });
  });
}
