import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/web_iptv.dart';

void main() {
  group('catalogue sur le web', () {
    test('Ma TV en HTTPS est permis', () {
      expect(webMayUseCatalog(isMaTv: true, portal: 'https://seedbox.example.com/checker/tv/xc'), isTrue);
    });

    test('Ma TV en HTTP ne l\'est pas (contenu mixte)', () {
      expect(webMayUseCatalog(isMaTv: true, portal: 'http://seedbox.example.com/tv/xc'), isFalse);
    });

    test('un fournisseur Xtream direct ne l\'est jamais, même en HTTPS', () {
      expect(webMayUseCatalog(isMaTv: false, portal: 'https://fournisseur.example.com'), isFalse);
      expect(webMayUseCatalog(isMaTv: false, portal: 'http://kimora3.clndf.com'), isFalse);
    });

    test('adresse vide ou cassée', () {
      expect(webMayUseCatalog(isMaTv: true, portal: ''), isFalse);
      expect(webMayUseCatalog(isMaTv: true, portal: 'https://'), isFalse);
    });
  });

  group('formats lus par le navigateur', () {
    test('MKV et MP4 sont essayés', () {
      expect(webUnplayableReason('mkv'), isNull);
      expect(webUnplayableReason('mp4'), isNull);
      expect(webUnplayableReason('MP4'), isNull);
    });

    test('AVI, TS… sont refusés avec un message en français', () {
      final reason = webUnplayableReason('avi');
      expect(reason, contains('.avi'));
      expect(reason, contains('navigateur'));
      expect(webUnplayableReason('.ts'), isNotNull);
    });

    test('extension lue dans l\'adresse de lecture', () {
      expect(extensionOfUrl('https://h/tv/xc/movie/vjod/k/123.mkv?q=1080&src=2'), 'mkv');
      expect(extensionOfUrl('https://h/tv/xc/series/vjod/k/9001.AVI'), 'avi');
      expect(extensionOfUrl('https://h/tv/xc/movie/vjod/k/123'), '');
    });
  });

  group('film lu sans son par le navigateur (AC3, E-AC3, DTS)', () {
    Duration half(int n) => Duration(milliseconds: 500 * n);
    // Un contrôle toutes les demi-secondes, le numéro de celui qui le dit.
    int? toldAt(WebSilenceWatch w, List<(Duration, int?)> checks) {
      for (var i = 0; i < checks.length; i++) {
        if (w.check(checks[i].$1, checks[i].$2)) return i;
      }
      return null;
    }

    test('l\'image avance et aucun son n\'est décodé : dit en deux secondes, une fois', () {
      final w = WebSilenceWatch()..reset();
      expect(toldAt(w, [for (var i = 1; i <= 8; i++) (half(i), 0)]), 3);
      expect(toldAt(w, [for (var i = 9; i <= 20; i++) (half(i), 0)]), isNull);
      w.reset();
      expect(toldAt(w, [for (var i = 1; i <= 8; i++) (half(i), 0)]), 3);
    });

    test('du son décodé, même un peu en retard : rien', () {
      final w = WebSilenceWatch()..reset();
      expect(toldAt(w, [(half(1), 0), (half(2), 0), for (var i = 3; i <= 20; i++) (half(i), 900 * i)]), isNull);
    });

    test('à l\'arrêt (pause, attente, reprise pas encore partie) : rien', () {
      final start = const Duration(minutes: 20);
      final w = WebSilenceWatch()..reset(start);
      expect(toldAt(w, [for (var i = 0; i < 20; i++) (start, 0)]), isNull);
      expect(toldAt(w, [for (var i = 1; i <= 4; i++) (start + half(i), 0)]), 3);
    });

    test('le navigateur ne le dit pas : rien', () {
      final w = WebSilenceWatch()..reset();
      expect(toldAt(w, [for (var i = 1; i <= 20; i++) (half(i), null)]), isNull);
    });
  });

  group('raison affichée quand le catalogue manque sur le web', () {
    test('Ma TV en HTTPS : rien à dire', () {
      expect(webCatalogBlockedReason('https://seedbox.example.com/checker'), isNull);
      expect(webCatalogShouldWarn('https://seedbox.example.com/checker'), isFalse);
    });

    test('Ma TV en HTTP : message clair et avertissement sur l\'accueil', () {
      expect(webCatalogBlockedReason('http://seedbox.example.com/checker'), webCatalogHttpMessage);
      expect(webCatalogHttpMessage, contains('http://'));
      expect(webCatalogShouldWarn('http://seedbox.example.com/checker'), isTrue);
    });

    test('Ma TV inconnue : expliqué dans les réglages, pas d\'avertissement', () {
      expect(webCatalogBlockedReason(null), contains('VJOD – TV'));
      expect(webCatalogBlockedReason(''), isNotNull);
      expect(webCatalogShouldWarn(null), isFalse);
    });
  });
}
