import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/arena/arena.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/playback/game_netplay.dart';

const _server = TvSourcesServer(url: 'https://ma.tv/x', key: 'cle');

Map<String, Object?> _match(String id, {String etat = 'pret', String? j1 = 'Jon', String? j2 = 'Juan', Object? plus}) => {
  'id': id,
  'tour': int.parse(id.split('-').first),
  'nom': 'Finale',
  'etat': etat,
  'j1': j1,
  'j2': j2,
  ...?(plus as Map<String, Object?>?),
};

Map<String, Object?> _cup({List<Object?> matchs = const [], String etat = 'encours', List<Object?> journal = const []}) => {
  'id': 'ab12',
  'titre': 'Tournoi Sonic',
  'jeu': {'titre': 'Sonic 2', 'systeme': 'segaMD', 'route': '/game-player/romm/7?core=segaMD&name=Sonic+2'},
  'formule': 'elim',
  'par': 'Jon',
  'etat': etat,
  'joueurs': ['Jon', 'Juan'],
  'matchs': matchs,
  'journal': journal,
};

void main() {
  test('un tournoi se lit, matchs rangés par tour ; un champ abîmé ne casse rien', () {
    final cup = ArenaCup.fromJson(_cup(matchs: [_match('2-1', etat: 'attente', j1: null, j2: null), _match('1-1'), _match('1-2'), 'x', null]))!;
    expect(cup.rounds.map((r) => r.length), [2, 1]);
    expect(cup.rounds.last.single.state, ArenaMatchState.waiting);
    expect(cup.isOwner(' jon '), isTrue);
    expect(ArenaCup.fromJson({'id': 'ab', 'etat': 'annule'}), isNull);
    expect(ArenaCup.fromJson('rien'), isNull);
  });

  group('la partie d’un match', () {
    const ref = ArenaMatchRef('ab12', '1-2');

    test('repart de zéro, avec le match dans l’adresse', () {
      final uri = Uri.parse(ref.playRoute('/game-player/romm/7?core=segaMD&name=Sonic+2&npCode=1111&backend=emulatorjs'));
      expect(uri.path, '/game-player/romm/7');
      expect(uri.queryParameters, {'core': 'segaMD', 'name': 'Sonic 2', 'fresh': '1', 'arena': 'ab12~1-2'});
      expect(ArenaMatchRef.fromQuery(uri.queryParameters), ref);
    });

    test('en ligne : créer et rejoindre se relisent', () {
      final host = Uri.parse(ref.playRoute('/game-player/romm/7?core=snes', netplay: const NetplaySetup.hostViaMaTv().toQuery()));
      expect(NetplaySetup.fromQuery(host.queryParameters), const NetplaySetup.hostViaMaTv());
      final join = Uri.parse(ref.playRoute('/game-player/romm/7?core=snes', netplay: const NetplaySetup.joinViaMaTv('4827').toQuery()));
      expect(NetplaySetup.fromQuery(join.queryParameters), const NetplaySetup.joinViaMaTv('4827'));
      expect(ArenaMatchRef.fromQuery(join.queryParameters), ref);
    });

    test('jamais autre chose qu’un écran de jeu', () {
      for (final route in ['', '/admin/users', 'https://ailleurs.fr/game-player/x', '/game-playerx']) {
        expect(ref.playRoute(route), '', reason: route);
      }
      expect(ArenaMatchRef.fromQuery({'arena': '../x~1-1'}), isNull);
    });
  });

  group('ce qu’on peut faire d’un match', () {
    List<ArenaAction> actions(Map<String, Object?> match, String me, {bool play = true, bool online = true, DateTime? now}) {
      final cup = ArenaCup.fromJson(_cup(matchs: [match]))!;
      return arenaActions(cup, cup.matches.single, me, canPlay: play, canOnline: online, now: now);
    }

    test('joueur, créateur, simple curieux', () {
      expect(actions(_match('1-1'), 'Juan'), [ArenaAction.playOnline, ArenaAction.playHere, ArenaAction.result]);
      expect(actions(_match('1-1', j1: 'Phil'), 'Jon'), [ArenaAction.playHere, ArenaAction.result]);
      expect(actions(_match('1-1'), 'Phil'), isEmpty);
      expect(actions(_match('1-1', etat: 'encours', plus: {'direct': true}), 'Phil'), [ArenaAction.watch]);
    });

    test('la partie ouverte chez l’autre se rejoint, elle ne s’ouvre pas deux fois', () {
      final m = _match('1-1', etat: 'encours', plus: {'enligne': true, 'salon': '4827', 'hote': 'Jon'});
      expect(actions(m, 'Juan'), [ArenaAction.join, ArenaAction.result]);
      expect(actions(m, 'Jon'), [ArenaAction.playOnline, ArenaAction.playHere, ArenaAction.result]);
    });

    test('pendant que l’autre ouvre la partie, on attend son code', () {
      final m = _match('1-1', etat: 'encours', plus: {'enligne': true, 'salon': '', 'hote': 'Jon', 'debut': 5000});
      DateTime after(int seconds) => DateTime.fromMillisecondsSinceEpoch((5000 + seconds) * 1000);
      expect(actions(m, 'Juan', now: after(40)), [ArenaAction.result]);
      // L'hôte, lui, peut rouvrir ; et deux minutes sans code, il a renoncé.
      const all = [ArenaAction.playOnline, ArenaAction.playHere, ArenaAction.result];
      expect(actions(m, 'Jon', now: after(40)), all);
      expect(actions(m, 'Juan', now: after(120)), all);
    });

    test('sur un appareil qui ne joue pas (web) : dire le résultat seulement', () {
      expect(actions(_match('1-1'), 'Juan', play: false, online: false), [ArenaAction.result]);
      expect(actions(_match('1-1', etat: 'fini'), 'Juan', play: false, online: false), [ArenaAction.fix]);
      expect(actions(_match('1-1', etat: 'attente', j2: null), 'Jon'), isEmpty);
    });
  });

  test('Pop ne relit pas le passé, puis dit chaque phrase une fois', () {
    ArenaCup at(int n) => ArenaCup.fromJson(_cup(journal: [for (var i = 1; i <= n; i++) {'n': i, 'texte': 'p$i'}]))!;
    final pop = ArenaCommentary();
    expect(pop.fresh(at(3)), isEmpty);
    expect(pop.fresh(at(5)).map((l) => l.text), ['p4', 'p5']);
    expect(pop.fresh(at(5)), isEmpty);
  });

  test('les noms, comme Ma TV les garde', () {
    expect(arenaName('  Jean   Michel '), 'Jean Michel');
    expect(arenaName('x' * 40).length, arenaNameMax);
    expect(arenaSameName('JON', 'jon'), isTrue);
    expect(arenaSameName('', ''), isFalse);
  });

  group('Ma TV', () {
    ArenaApi api(http.Response Function(http.Request r) answer) =>
        ArenaApi(server: _server, client: MockClient((r) async => answer(r)));
    http.Response json(Object body, [int code = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), code);

    test('un geste porte la clé, l’appareil et qui le fait', () async {
      late http.Request seen;
      final reply = await api((r) {
        seen = r;
        return json(_cup());
      }).act('Jon', 'ab12', 'resultat', {'match': '1-1', 'gagnant': 'Jon'});
      expect(reply.value!.title, 'Tournoi Sonic');
      expect(seen.url.path, '/x/tv/api/arena/agir');
      expect(seen.url.queryParameters, {'app': ArenaApi.device, 'k': 'cle'});
      expect(jsonDecode(seen.body), {'match': '1-1', 'gagnant': 'Jon', 'qui': 'Jon', 'id': 'ab12', 'action': 'resultat'});
    });

    test('un refus se dit avec les mots de Ma TV, une vieille Ma TV aussi', () async {
      final no = await api((_) => json({'error': 'le tournoi est complet'}, 409)).act('Jon', 'ab12', 'inscrire');
      expect(no.value, isNull);
      expect(no.error, 'Le tournoi est complet.');
      expect((await api((_) => json({'error': 'not found'}, 404)).home()).error, contains('3.136'));
      expect((await api((_) => throw http.ClientException('coupé')).home()).error, 'Ma TV ne répond pas.');
    });

    test('le code d’un match en ligne insiste, sans remettre un vieux code', () async {
      const ref = ArenaMatchRef('ab12', '1-1');
      var asked = 0;
      final late = api((_) {
        if (asked++ < 2) throw http.ClientException('coupé');
        return json(_cup());
      });
      expect(await late.shareRoom('Jon', ref, '4827', pause: Duration.zero), '');
      expect(asked, 3);

      asked = 0;
      final cut = api((_) {
        asked++;
        throw http.ClientException('coupé');
      });
      expect(await cut.shareRoom('Jon', ref, '4827', pause: Duration.zero), contains('4827'));
      expect(asked, 4);
      asked = 0;
      expect(await cut.shareRoom('Jon', ref, '4827', wanted: () => asked < 1, pause: Duration.zero), '');
      expect(asked, 1);
    });

    test('le match ouvert par l’autre entre-temps : l’hôte le sait', () async {
      final taken = _cup(matchs: [_match('1-1', etat: 'encours', plus: {'enligne': true, 'hote': 'Juan'})]);
      final said = await api(
        (r) => r.url.path.endsWith('/agir') ? json({'error': 'ce match n’est pas ouvert par toi'}, 409) : json(taken),
      ).shareRoom('Jon', const ArenaMatchRef('ab12', '1-1'), '4827', pause: Duration.zero);
      expect(said, startsWith('Juan a déjà ouvert ce match'));
    });

    test('les images : envoyer, regarder, savoir s’arrêter', () async {
      const ref = ArenaMatchRef('ab12', '1-1');
      final jpeg = Uint8List.fromList([255, 216, 255]);
      expect(await api((_) => json({'spectateurs': 2})).sendFrame(ref, jpeg), (watchers: 2, stop: false));
      expect(await api((_) => json({'error': 'fini'}, 410)).sendFrame(ref, jpeg), (watchers: null, stop: true));
      expect(await api((_) => json({}, 502)).sendFrame(ref, jpeg), (watchers: null, stop: false));
      final got = await api((_) => http.Response.bytes(jpeg, 200, headers: {'x-arena-n': '9'})).nextFrame(ref, 8);
      expect(got.frame!.n, 9);
      expect((await api((_) => http.Response.bytes([], 200, headers: {'x-arena-n': '9'})).nextFrame(ref, 9)).frame, isNull);
      expect((await api((_) => json({}, 404)).nextFrame(ref, 9)).over, isTrue);
    });
  });
}
