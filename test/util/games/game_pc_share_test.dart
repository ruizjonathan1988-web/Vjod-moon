// Les PC de jeu des amis passent par Ma TV : seuls les profils qui peuvent
// ajouter un PC le font, les autres reçoivent ceux où un ami les a ajoutés.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc.dart';
import 'package:moonfin/util/games/game_pc_share.dart';

void main() {
  test('juan, ava88 et phil peuvent ajouter un PC, pas les autres', () {
    expect(gamePcOwnerFor('juan'), isTrue);
    expect(gamePcOwnerFor('Juan '), isTrue);
    expect(gamePcOwnerFor('AVA88'), isTrue);
    expect(gamePcOwnerFor('Phil'), isTrue);
    expect(gamePcOwnerFor('mamie'), isFalse);
    expect(gamePcOwnerFor(''), isFalse);
    expect(gamePcOwnerFor(null), isFalse);
  });

  test('la réponse de Ma TV : seulement « pcs », jamais les anciens secrets', () {
    final pcs = parseGamePcShare({
      'pcs': [
        {
          'id': 'pc-phil',
          'nom': 'PC de Phil',
          'adresse': '100.64.1.9',
          'moonlight': 'PC-PHIL',
          'jeux': ['Hades', 'Playnite plein écran'],
          'profils': ['phil', 'jon'],
          'at': 7,
          'password': 'secret',
          'freeboxToken': 'jeton',
        },
        {'id': 'sans-adresse'},
        'illisible',
      ],
      'pc': {'password': 'secret'},
    });
    expect(pcs.map((p) => p.id), ['pc-phil']);
    expect(pcs.single.games.map((g) => g.name), ['Hades', 'Playnite plein écran']);
    expect(pcs.single.profiles, ['phil', 'jon']);
    expect(pcs.single.encode(), isNot(contains('secret')));
    expect(pcs.single.encode(), isNot(contains('jeton')));
    expect(parseGamePcShare(null), isEmpty);
    expect(parseGamePcShare({'pc': {}}), isEmpty);
  });

  test('fusion : Ma TV fait foi pour ce profil, les autres PC restent', () {
    const mine = GamePcConfig(id: 'a', address: '100.64.0.1', profiles: ['jon']);
    const gone = GamePcConfig(id: 'b', address: '100.64.0.2', profiles: ['jon']);
    const other = GamePcConfig(id: 'c', address: '100.64.0.3', profiles: ['mamie']);
    final updated = mine.copyWith(name: 'PC de Phil');
    const added = GamePcConfig(id: 'd', address: '100.64.0.4', profiles: ['jon', 'phil']);
    final next = mergeGamePcShare([mine, gone, other], [updated, added], 'jon');
    expect(next.map((p) => p.id), ['c', 'a', 'd']);
    expect(next.firstWhere((p) => p.id == 'a').label, 'PC de Phil');
    // Ma TV ne voit plus rien pour jon : ses PC disparaissent, pas celui de mamie.
    expect(mergeGamePcShare([mine, other], const [], 'jon').map((p) => p.id), ['c']);
  });
}
