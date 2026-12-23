import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_log.dart';

void main() {
  group('les secrets IPTV ne vont pas dans les journaux', () {
    test('la clé Ma TV', () {
      expect(
        redactIptvSecrets('GET /tv/api/vod/tmdb?kind=movie&k=CleFictiveDeTest_0123ab&ids=1'),
        'GET /tv/api/vod/tmdb?kind=movie&k=[REDACTED]&ids=1',
      );
    });

    test('le compte du fournisseur dans son API', () {
      expect(
        redactIptvSecrets('player_api.php?username=jean&password=secret123&action=get_vod_streams'),
        'player_api.php?username=[REDACTED]&password=[REDACTED]&action=get_vod_streams',
      );
    });

    test('le compte dans le chemin des films, séries et chaînes', () {
      expect(redactIptvSecrets('http://x/movie/jean/secret123/42.mkv'), 'http://x/movie/[REDACTED]/[REDACTED]/42.mkv');
      expect(redactIptvSecrets('/series/jean/secret123/7.mp4'), '/series/[REDACTED]/[REDACTED]/7.mp4');
      expect(redactIptvSecrets('/tv/xc/live/vjod/MACLE/12.ts'), '/tv/xc/live/[REDACTED]/[REDACTED]/12.ts');
    });

    test('le jeton Jellyfin de la personne', () {
      expect(redactIptvSecrets('http://x/Videos/1/stream?static=true&api_key=abc123'),
          'http://x/Videos/1/stream?static=true&api_key=[REDACTED]');
      expect(redactIptvSecrets('http://x/master.m3u8?ApiKey=abc123&a=1'), 'http://x/master.m3u8?ApiKey=[REDACTED]&a=1');
    });

    test('la clé Ma TV dans le chemin des services relayés', () {
      expect(
        redactIptvSecrets('https://x/tv/api/svc/CleFictiveDeTest_0123ab/seerr/api/v1/request?take=20'),
        'https://x/tv/api/svc/[REDACTED]/seerr/api/v1/request?take=20',
      );
      expect(redactIptvSecrets('uri = https://x/tv/api/svc/Cle%2BFictive'), 'uri = https://x/tv/api/svc/[REDACTED]');
    });

    test('une erreur notée par VJOD', () {
      final lines = <String?>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => lines.add(message);
      try {
        vjodLogError('Essai', 'GET http://x/movie/jean/secret123/42.mkv?k=CleFictive : 500');
      } finally {
        debugPrint = original;
      }
      expect(lines, ['[VJOD] Essai: GET http://x/movie/[REDACTED]/[REDACTED]/42.mkv?k=[REDACTED] : 500']);
    });

    test('le reste ne bouge pas', () {
      const text = 'Media3: buffer target 32MB, /api/v1/movie/550?language=fr';
      expect(redactIptvSecrets(text), text);
    });
  });
}
