import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/game_requests/game_request_models.dart';
import 'package:moonfin/ui/widgets/games/vjod_request_shelves.dart';

CatalogGame _g(String title, int id) => CatalogGame(
      igdbId: id,
      title: title,
      summary: '',
      platforms: const [],
      genres: const [],
      screenshots: const [],
    );

void main() {
  test('titres comparés sans ponctuation ni (USA)', () {
    expect(vjodRequestKey('Golden Sun (Europe)'), vjodRequestKey('golden sun'));
    expect(vjodRequestKey('Pokémon: Rubis'), isNot(''));
  });

  test('la console SeerrNG d\'une rangée', () {
    const systems = [
      GameSystem(slug: 'gba', name: 'Game Boy Advance', group: 'retro'),
      GameSystem(slug: 'snes', name: 'Super Nintendo', group: 'retro'),
    ];
    expect(vjodRequestSystemFor(systems, id: 'gba', title: 'GBA')?.slug, 'gba');
    expect(vjodRequestSystemFor(systems, id: '42', title: 'Game Boy Advance')?.slug, 'gba');
    expect(vjodRequestSystemFor(systems, id: '7', title: 'Dreamcast'), isNull);
  });

  test('on ne propose ni un jeu qu\'on a, ni deux fois le même', () {
    final list = vjodRequestable(
      [_g('Golden Sun', 1), _g('Metroid Fusion', 2), _g('Metroid Fusion', 3), _g('Advance Wars', 4)],
      {vjodRequestKey('Golden Sun (USA)')},
    );
    expect([for (final g in list) g.igdbId], [2, 4]);
  });
}
