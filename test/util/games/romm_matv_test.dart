// VJOD 5.57 : RomM passe par Ma TV (3.127), qui garde le jeton RomM sur la
// seedbox : rien à taper sur l'appareil.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/util/games/romm.dart';

void main() {
  test('RomM par le relais de Ma TV', () {
    const s = TvSourcesServer(url: 'https://maison.exemple/iptv-checker', key: 'cle');
    final base = maTvRelayUrl(s, 'romm');
    expect(
      rommApiUri(base, '/platforms').toString(),
      'https://maison.exemple/iptv-checker/tv/api/svc/cle/romm/api/platforms',
    );
    expect(
      rommCoverUrl(base, '/assets/romm/resources/roms/1/cover/small.png'),
      'https://maison.exemple/iptv-checker/tv/api/svc/cle/romm/assets/romm/resources/roms/1/cover/small.png',
    );
    // Le jeton de remplacement passe pour un vrai : Ma TV met le bon.
    expect(isRommToken(rommMaTvToken), isTrue);
  });
}
