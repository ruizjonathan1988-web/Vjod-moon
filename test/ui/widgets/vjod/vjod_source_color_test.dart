// La fiche dit d'où vient le titre : vert sur le serveur, violet « Merci
// l'IPTV », rouge « À demander ».
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_source_color.dart';

void main() {
  test('serveur, puis IPTV, puis à demander', () {
    expect(vjodHeroSourceOf(onServer: true, onIptv: true), VjodHeroSource.server);
    expect(vjodHeroSourceOf(onServer: false, onIptv: true), VjodHeroSource.iptv);
    expect(vjodHeroSourceOf(onServer: false, onIptv: false), VjodHeroSource.toRequest);
    expect(VjodHeroSource.iptv.label, 'Merci l\'IPTV');
    expect(VjodHeroSource.iptv.color, vjodIptvColor);
    expect(VjodHeroSource.server.color, isNot(VjodHeroSource.iptv.color));
    expect(VjodHeroSource.toRequest.color, isNot(VjodHeroSource.iptv.color));
  });
}
