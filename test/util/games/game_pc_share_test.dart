// Les PC de jeu des amis passent par Ma TV : seuls les profils qui peuvent
// ajouter un PC le font, les autres reçoivent ceux où un ami les a ajoutés.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/util/games/game_pc.dart';
import 'package:moonfin/util/games/game_pc_service.dart';
import 'package:moonfin/util/games/game_pc_share.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Preferences extends Fake implements SeerrPreferences {
  String maTv = '{"url":"https://matv.exemple","key":"cle"}';

  @override
  String get vjodTvSourcesJson => maTv;

  @override
  String get vjodTvPersonalJson => '';
}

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

  group('Ma TV ne reçoit pas le changement', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    const pc = GamePcConfig(
      id: 'pc-a',
      name: 'PC de Max',
      address: '100.64.0.1',
      profiles: ['phil'],
      at: 1000,
    );

    late _Preferences reglages;
    late List<Map<String, Object?>> chezMaTv;
    late int envois;
    late bool coupee;
    String? refus;

    http.Client maTv() => MockClient((req) async {
      if (coupee) throw http.ClientException('coupée');
      http.Response rendre(Object body, int status) =>
          http.Response.bytes(utf8.encode(jsonEncode(body)), status);
      if (req.method == 'POST') {
        envois++;
        if (refus != null) return rendre({'error': refus}, 403);
        final d = jsonDecode(req.body) as Map<String, dynamic>;
        final poste = d['poste'] as Map<String, dynamic>?;
        chezMaTv.removeWhere((p) => p['id'] == (poste?['id'] ?? d['retirer']));
        if (poste != null) chezMaTv.add(poste);
      }
      return rendre({'pcs': chezMaTv}, 200);
    });

    Future<List<String>> ici() async => [
      for (final p in await GamePcStore.loadVisible()) '${p.id} ${p.name}',
    ];

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      reglages = _Preferences();
      chezMaTv = [];
      envois = 0;
      coupee = false;
      refus = null;
      GetIt.instance.registerSingleton<SeerrPreferences>(reglages);
      GetIt.instance.registerSingleton<UserRepository>(
        UserRepository()..setCurrentUser(
          PrivateUser(
            id: '1',
            name: 'Phil',
            serverId: 's',
            accessToken: '',
            lastUsed: DateTime(2026),
          ),
        ),
      );
    });

    tearDown(() => GetIt.instance.reset());

    test('réglé pendant une coupure : gardé ici, envoyé ensuite', () async {
      coupee = true;
      await GamePcStore.save(pc);
      expect(
        await GamePcShare.push(pc, client: maTv()),
        contains('gardé ici'),
      );
      await GamePcShare.pull(client: maTv());
      expect(await ici(), ['pc-a PC de Max']);

      coupee = false;
      await GamePcShare.pull(client: maTv());
      expect(await ici(), ['pc-a PC de Max']);
      expect(chezMaTv.single['id'], 'pc-a');

      // Reçu : un ami qui le retire le fait bien disparaître ici.
      chezMaTv.clear();
      await GamePcShare.pull(client: maTv());
      expect(await ici(), isEmpty);
      expect(envois, 1);
    });

    test('retiré pendant une coupure : il ne revient pas', () async {
      chezMaTv.add(pc.toJson());
      await GamePcShare.pull(client: maTv());
      coupee = true;
      await GamePcStore.remove('pc-a');
      expect(
        await GamePcShare.remove('pc-a', client: maTv()),
        contains('retiré ici'),
      );
      coupee = false;
      await GamePcShare.pull(client: maTv());
      expect(await ici(), isEmpty);
      expect(chezMaTv, isEmpty);
    });

    test('changé depuis sur un autre appareil : le plus récent l\'emporte',
        () async {
      coupee = true;
      await GamePcStore.save(pc);
      await GamePcShare.push(pc, client: maTv());
      coupee = false;
      chezMaTv.add(pc.copyWith(name: 'PC de Maxime', at: 2000).toJson());
      await GamePcShare.pull(client: maTv());
      expect(await ici(), ['pc-a PC de Maxime']);
      expect(envois, 0);
    });

    test('refusé : la raison de Ma TV, rien de perdu, pas de renvoi sans fin',
        () async {
      refus = 'réglage trop gros';
      await GamePcStore.save(pc);
      expect(
        await GamePcShare.push(pc, client: maTv()),
        contains('réglage trop gros'),
      );
      await GamePcShare.pull(client: maTv());
      await GamePcShare.pull(client: maTv());
      expect(await ici(), ['pc-a PC de Max']);
      expect(envois, 1);
    });

    test('sans Ma TV : rien à dire, et rien n\'est perdu quand elle arrive',
        () async {
      reglages.maTv = '';
      await GamePcStore.save(pc);
      expect(await GamePcShare.push(pc, client: maTv()), isNull);
      reglages.maTv = '{"url":"https://matv.exemple","key":"cle"}';
      await GamePcShare.pull(client: maTv());
      expect(await ici(), ['pc-a PC de Max']);
      expect(chezMaTv, hasLength(1));
    });

    test('reçu du premier coup : aucun message', () async {
      await GamePcStore.save(pc);
      expect(await GamePcShare.push(pc, client: maTv()), isNull);
      expect(chezMaTv.single['nom'], 'PC de Max');
    });
  });
}
