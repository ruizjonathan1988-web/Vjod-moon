import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/iptv_mpv_cache.dart';

void main() {
  group('IPTV sur mpv : une réserve qui tient dans la mémoire de l\'appareil', () {
    const gib = 1 << 30;

    test('une télé à 2 Go : 48 Mo devant, 8 Mo derrière (au lieu de 150 + 50)', () {
      expect(iptvMpvCacheFor(isTv: true, totalMem: 2 * gib), const [
        ('demuxer-max-bytes', '48MiB'),
        ('demuxer-max-back-bytes', '8MiB'),
      ]);
    });

    test('une télé, même à mémoire inconnue ou grande : réserve réduite', () {
      expect(iptvMpvCacheSmall(isTv: true, totalMem: null), isTrue);
      expect(iptvMpvCacheSmall(isTv: true, totalMem: 8 * gib), isTrue);
    });

    test('un téléphone à moins de 4 Go : réduite ; au-delà (Fold) : celle de mpv', () {
      expect(iptvMpvCacheSmall(isTv: false, totalMem: 3 * gib), isTrue);
      expect(iptvMpvCacheSmall(isTv: false, totalMem: 12 * gib), isFalse);
      expect(iptvMpvCacheFor(isTv: false, totalMem: 12 * gib), isEmpty);
    });

    test('mémoire inconnue hors télé : réserve habituelle', () {
      expect(iptvMpvCacheSmall(isTv: false, totalMem: null), isFalse);
      expect(iptvMpvCacheSmall(isTv: false, totalMem: -1), isFalse);
    });
  });
}
