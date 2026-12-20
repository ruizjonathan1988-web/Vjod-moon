// Plusieurs PC d'amis (Juan, Phil…), chacun avec ses profils autorisés, et
// la reprise de l'ancien réglage d'un seul PC.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc.dart';

void main() {
  const juan = GamePcConfig(
    id: gamePcLegacyId,
    address: '100.64.0.1',
    profiles: ['juan', 'ava88'],
  );
  const phil = GamePcConfig(
    id: 'pc-phil',
    name: 'PC de Phil',
    address: '100.64.0.2',
    profiles: ['phil', 'ava88'],
  );

  test('chaque profil ne voit que les PC où il est autorisé', () {
    final pcs = [juan, phil];
    expect(visibleGamePcs(pcs, 'AVA88').map((p) => p.id), [gamePcLegacyId, 'pc-phil']);
    expect(visibleGamePcs(pcs, 'phil').map((p) => p.id), ['pc-phil']);
    expect(visibleGamePcs(pcs, 'juan').map((p) => p.id), [gamePcLegacyId]);
    expect(visibleGamePcs(pcs, 'mamie'), isEmpty);
    expect(visibleGamePcs(pcs, ''), isEmpty);
  });

  test('liste : aller-retour, PC sans adresse ou en double écartés', () {
    final back = decodeGamePcList(encodeGamePcList([juan, phil]));
    expect(back.map((p) => p.id), [gamePcLegacyId, 'pc-phil']);
    expect(back.last.profiles, ['phil', 'ava88']);
    expect(
      parseGamePcList([
        phil.toJson(),
        phil.toJson(),
        {'id': 'x'},
        {'adresse': '100.64.0.9'},
      ]).map((p) => p.id),
      ['pc-phil'],
    );
    expect(decodeGamePcList('{cassé'), isEmpty);
    expect(decodeGamePcList(null), isEmpty);
  });

  test('ajouter, remplacer, retirer', () {
    var pcs = upsertGamePc([juan], phil);
    expect(pcs.map((p) => p.id), [gamePcLegacyId, 'pc-phil']);
    pcs = upsertGamePc(pcs, phil.copyWith(name: 'Le PC de Phil'));
    expect(pcs.length, 2);
    expect(pcs.last.label, 'Le PC de Phil');
    expect(removeGamePc(pcs, gamePcLegacyId).map((p) => p.id), ['pc-phil']);
  });

  test('l\'ancien PC devient « pc-ami » de juan et ava88, sans secret', () {
    final old = migrateLegacyGamePc(
        '{"address":"100.64.0.1","pcName":"PC-JUAN","sunshineUser":"juan",'
        '"games":[{"name":"Hades","index":3}]}');
    expect(old!.id, gamePcLegacyId);
    expect(old.profiles, gamePcLegacyProfiles);
    expect(old.pcName, 'PC-JUAN');
    expect(old.games.single.name, 'Hades');
    expect(old.encode(), isNot(contains('sunshineUser')));
    expect(migrateLegacyGamePc(null), isNull);
    expect(migrateLegacyGamePc('{"address":""}'), isNull);
  });

  test('profils tapés : celui qui règle reste en tête, sans doublon', () {
    expect(parseGamePcProfiles('Juan, ava88;  jon juan', owner: 'Phil'),
        ['phil', 'juan', 'ava88', 'jon']);
    expect(parseGamePcProfiles('', owner: 'phil'), ['phil']);
    expect(parseGamePcProfiles(' , '), isEmpty);
  });

  test('identifiant neuf', () {
    final id = gamePcNewId(DateTime.fromMillisecondsSinceEpoch(1700000000000));
    expect(id, startsWith('pc-'));
    expect(id, isNot(gamePcLegacyId));
  });
}
