// VJOD 5.56 : SeerrNG et Sportarr passent par Ma TV (3.126) quand rien
// n'est réglé à la main : la clé Ma TV est dans l'adresse du relais.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';

void main() {
  test('adresse du relais de Ma TV', () {
    const s = TvSourcesServer(url: 'https://maison.exemple/iptv-checker', key: 'a b');
    expect(maTvRelayUrl(s, 'seerrng'), 'https://maison.exemple/iptv-checker/tv/api/svc/a%20b/seerrng');
    expect(maTvRelayUrl(s, 'sportarr'), 'https://maison.exemple/iptv-checker/tv/api/svc/a%20b/sportarr');
  });
}
