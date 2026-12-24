/// VJOD 5.89 : VJOD Arena, les tournois entre potes sur les jeux rétro.
///
/// Ma TV (3.136) garde les tournois pour tout le monde : inscrits, tableau,
/// résultats, palmarès, phrases de Pop, et la dernière image de chaque match
/// en cours. Ici : la lecture de ce que Ma TV répond, et les gestes.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../tv_sources.dart';

/// Ma TV coupe les noms à cette longueur (arena.py, NOM_MAX).
const int arenaNameMax = 24;

/// Le nom tel que Ma TV le garde : espaces resserrés, 24 signes au plus.
String arenaName(String name) {
  final clean = name.trim().split(RegExp(r'\s+')).join(' ');
  return clean.length <= arenaNameMax ? clean : clean.substring(0, arenaNameMax).trim();
}

/// Deux noms désignent la même personne (majuscules sans importance).
bool arenaSameName(String? a, String? b) {
  final x = arenaName(a ?? '').toLowerCase();
  return x.isNotEmpty && x == arenaName(b ?? '').toLowerCase();
}

String _text(Object? v) => v?.toString() ?? '';
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
List<T> _list<T extends Object>(Object? v, T? Function(Object? e) read) =>
    v is List ? [for (final e in v) ?read(e)] : const [];

/// Le jeu d'un tournoi. [route] : l'écran de jeu à ouvrir, le même chez tous
/// (jeux de RomM et du serveur).
@immutable
class ArenaGame {
  const ArenaGame({required this.title, required this.core, required this.route});

  final String title;

  /// La console, au nom d'EmulatorJS (`game.core`).
  final String core;
  final String route;

  static ArenaGame fromJson(Object? json) {
    final j = json is Map ? json : const {};
    return ArenaGame(title: _text(j['titre']), core: _text(j['systeme']), route: _text(j['route']));
  }

  Map<String, String> toJson() => {'titre': title, 'systeme': core, 'route': route};
}

enum ArenaPhase { signUp, playing, finished }

ArenaPhase _phase(Object? v) => switch (v) {
  'encours' => ArenaPhase.playing,
  'fini' => ArenaPhase.finished,
  _ => ArenaPhase.signUp,
};

enum ArenaMatchState { waiting, bye, ready, playing, done }

@immutable
class ArenaMatch {
  const ArenaMatch({
    required this.id,
    required this.round,
    required this.roundName,
    required this.state,
    this.a,
    this.b,
    this.winner,
    this.room = '',
    this.online = false,
    this.host = '',
    this.live = false,
    this.startedAt,
  });

  final String id;
  final int round;
  final String roundName;
  final ArenaMatchState state;
  final String? a;
  final String? b;
  final String? winner;

  /// Match en ligne : le code de la partie à rejoindre ('' si fermée).
  final String room;
  final bool online;

  /// Qui a lancé le match.
  final String host;

  /// Des images arrivent : il passe sur la chaîne Arena.
  final bool live;

  /// L'heure du premier lancement.
  final DateTime? startedAt;

  bool has(String name) => arenaSameName(a, name) || arenaSameName(b, name);

  /// L'autre joueur, que l'hôte attend.
  bool awaits(String name) => has(name) && !arenaSameName(host, name);

  /// L'hôte a choisi « en ligne », mais son jeu se télécharge encore : son code
  /// arrive. Passé deux minutes, il a renoncé (le même délai que Ma TV).
  bool openingAt(DateTime now) {
    final at = startedAt;
    return state == ArenaMatchState.playing &&
        online &&
        room.isEmpty &&
        at != null &&
        now.difference(at).abs() < const Duration(minutes: 2);
  }

  static ArenaMatch? fromJson(Object? json) {
    if (json is! Map || _text(json['id']).isEmpty) return null;
    return ArenaMatch(
      id: _text(json['id']),
      round: _int(json['tour']),
      roundName: _text(json['nom']),
      state: switch (json['etat']) {
        'exempt' => ArenaMatchState.bye,
        'pret' => ArenaMatchState.ready,
        'encours' => ArenaMatchState.playing,
        'fini' => ArenaMatchState.done,
        _ => ArenaMatchState.waiting,
      },
      a: json['j1'] as String?,
      b: json['j2'] as String?,
      winner: json['gagnant'] as String?,
      room: _text(json['salon']),
      online: json['enligne'] == true,
      host: _text(json['hote']),
      live: json['direct'] == true,
      startedAt: switch (_int(json['debut'])) {
        > 0 && final seconds => DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
        _ => null,
      },
    );
  }
}

/// Une phrase de Pop.
@immutable
class ArenaLine {
  const ArenaLine({required this.n, required this.text, this.match = ''});

  final int n;
  final String text;
  final String match;

  static ArenaLine? fromJson(Object? json) => json is Map && _text(json['texte']).isNotEmpty
      ? ArenaLine(n: _int(json['n']), text: _text(json['texte']), match: _text(json['match']))
      : null;
}

/// Une ligne du classement (poule) ou du palmarès.
@immutable
class ArenaRank {
  const ArenaRank({required this.name, this.crowns = 0, this.cups = 0, this.won = 0, this.played = 0});

  final String name;
  final int crowns;
  final int cups;
  final int won;
  final int played;

  static ArenaRank? fromJson(Object? json) => json is Map && _text(json['nom']).isNotEmpty
      ? ArenaRank(
          name: _text(json['nom']),
          crowns: _int(json['couronnes']),
          cups: _int(json['tournois']),
          won: _int(json['gagnes']),
          played: _int(json['joues']),
        )
      : null;
}

@immutable
class ArenaCup {
  const ArenaCup({
    required this.id,
    required this.title,
    required this.game,
    required this.pool,
    required this.owner,
    required this.phase,
    this.champion,
    this.players = const [],
    this.live = false,
    this.matches = const [],
    this.standings = const [],
    this.lines = const [],
  });

  final String id;
  final String title;
  final ArenaGame game;

  /// Vrai : tout le monde se rencontre. Faux : élimination directe.
  final bool pool;
  final String owner;
  final ArenaPhase phase;
  final String? champion;
  final List<String> players;
  final bool live;

  /// Vides dans la liste de l'accueil ; remplis par la page du tournoi.
  final List<ArenaMatch> matches;
  final List<ArenaRank> standings;
  final List<ArenaLine> lines;

  int get minPlayers => pool ? 3 : 2;
  int get maxPlayers => pool ? 8 : 16;
  bool get isFull => players.length >= maxPlayers;
  bool isOwner(String me) => arenaSameName(owner, me);
  bool isPlayer(String name) => players.any((p) => arenaSameName(p, name));

  ArenaMatch? match(String id) => matches.where((m) => m.id == id).firstOrNull;

  /// Les matchs par tour, dans l'ordre du tableau.
  List<List<ArenaMatch>> get rounds {
    final out = <int, List<ArenaMatch>>{};
    for (final m in matches) {
      (out[m.round] ??= []).add(m);
    }
    return [for (final k in out.keys.toList()..sort()) out[k]!];
  }

  static ArenaCup? fromJson(Object? json) {
    if (json is! Map || _text(json['id']).isEmpty || json['etat'] == 'annule') return null;
    return ArenaCup(
      id: _text(json['id']),
      title: _text(json['titre']),
      game: ArenaGame.fromJson(json['jeu']),
      pool: json['formule'] == 'poule',
      owner: _text(json['par']),
      phase: _phase(json['etat']),
      champion: json['champion'] as String?,
      players: _list(json['joueurs'], (e) => e is String ? e : null),
      live: json['direct'] == true,
      matches: _list(json['matchs'], ArenaMatch.fromJson),
      standings: _list(json['classement'], ArenaRank.fromJson),
      lines: _list(json['journal'], ArenaLine.fromJson),
    );
  }
}

/// Un match qui passe en ce moment sur la chaîne Arena.
@immutable
class ArenaLive {
  const ArenaLive({
    required this.cup,
    required this.match,
    required this.title,
    required this.game,
    required this.roundName,
    required this.a,
    required this.b,
  });

  final String cup;
  final String match;
  final String title;
  final String game;
  final String roundName;
  final String a;
  final String b;

  static ArenaLive? fromJson(Object? json) => json is Map && _text(json['match']).isNotEmpty
      ? ArenaLive(
          cup: _text(json['tournoi']),
          match: _text(json['match']),
          title: _text(json['titre']),
          game: ArenaGame.fromJson(json['jeu']).title,
          roundName: _text(json['nom']),
          a: _text(json['j1']),
          b: _text(json['j2']),
        )
      : null;
}

@immutable
class ArenaHome {
  const ArenaHome({this.cups = const [], this.honours = const [], this.lives = const []});

  final List<ArenaCup> cups;
  final List<ArenaRank> honours;
  final List<ArenaLive> lives;

  static ArenaHome fromJson(Map<dynamic, dynamic> j) => ArenaHome(
    cups: _list(j['tournois'], ArenaCup.fromJson),
    honours: _list(j['palmares'], ArenaRank.fromJson),
    lives: _list(j['directs'], ArenaLive.fromJson),
  );
}

/// Le match qu'un écran de jeu est en train de jouer, dans son adresse
/// (`arena=tournoi~match`).
@immutable
class ArenaMatchRef {
  const ArenaMatchRef(this.cup, this.match);

  final String cup;
  final String match;

  static const param = 'arena';

  static ArenaMatchRef? fromQuery(Map<String, String> query) {
    final m = RegExp(r'^([0-9a-f]{1,20})~(\d+-\d+)$').firstMatch(query[param] ?? '');
    return m == null ? null : ArenaMatchRef(m.group(1)!, m.group(2)!);
  }

  /// [route] (un écran de jeu) pour jouer ce match : la partie part de zéro,
  /// sans la sauvegarde de personne. '' si ce n'est pas un écran de jeu.
  String playRoute(String route, {Map<String, String> netplay = const {}}) {
    final uri = Uri.tryParse(route);
    if (uri == null || uri.hasScheme || !uri.path.startsWith('/game-player/')) return '';
    final query = Map<String, String>.of(uri.queryParameters)
      ..removeWhere((k, _) => k.startsWith('np') || k == 'backend')
      ..addAll(netplay)
      ..['fresh'] = '1'
      ..[param] = '$cup~$match';
    return uri.replace(queryParameters: query).toString();
  }

  @override
  bool operator ==(Object other) => other is ArenaMatchRef && other.cup == cup && other.match == match;

  @override
  int get hashCode => Object.hash(cup, match);
}

/// Ce qu'on peut faire d'un match, dans l'ordre de la fiche.
enum ArenaAction { join, playOnline, playHere, watch, result, fix }

/// [canPlay] : ce jeu se joue sur cet appareil ; [canOnline] : en ligne aussi.
List<ArenaAction> arenaActions(
  ArenaCup cup,
  ArenaMatch match,
  String me, {
  required bool canPlay,
  required bool canOnline,
  DateTime? now,
}) {
  final mine = match.has(me);
  final referee = mine || cup.isOwner(me) || arenaSameName(match.host, me);
  final iHost = arenaSameName(match.host, me);
  final open = match.state == ArenaMatchState.ready || match.state == ArenaMatchState.playing;
  // La partie est déjà ouverte chez l'autre : on la rejoint, on n'en ouvre pas une 2e.
  final elsewhere = match.state == ArenaMatchState.playing && match.online && match.room.isNotEmpty && !iHost;
  // Ni pendant qu'il l'ouvre : chacun attendrait l'autre dans la sienne.
  final free = open && !elsewhere && (iHost || !match.openingAt(now ?? DateTime.now()));
  final hasGame = cup.game.route.isNotEmpty;
  return [
    if (open && elsewhere && mine && canOnline && hasGame) ArenaAction.join,
    if (free && mine && canOnline && hasGame) ArenaAction.playOnline,
    if (free && referee && canPlay && hasGame) ArenaAction.playHere,
    if (match.live) ArenaAction.watch,
    if (open && referee) ArenaAction.result,
    if (match.state == ArenaMatchState.done && referee) ArenaAction.fix,
  ];
}

/// Les phrases de Pop pas encore dites. À l'ouverture d'un écran, rien : on
/// ne relit pas tout le tournoi à voix haute.
class ArenaCommentary {
  int? _last;
  String _cup = '';

  List<ArenaLine> fresh(ArenaCup cup) {
    final top = cup.lines.fold(0, (n, l) => max(n, l.n));
    final last = _cup == cup.id ? _last : null;
    _cup = cup.id;
    _last = top;
    if (last == null) return const [];
    return [for (final l in cup.lines) if (l.n > last) l];
  }
}

/// Une réponse de Ma TV : [value], ou [error] à montrer.
typedef ArenaReply<T> = ({T? value, String error});

/// Une image de la chaîne Arena.
typedef ArenaFrame = ({int n, Uint8List bytes});

class ArenaApi {
  ArenaApi({TvSourcesServer? server, http.Client? client}) : _server = server, _client = client ?? http.Client();

  final TvSourcesServer? _server;
  final http.Client _client;

  /// Cet appareil, tant que VJOD est ouvert : seul celui qui a lancé un match
  /// peut en envoyer les images.
  static final String device = List.generate(
    12,
    (_) => Random.secure().nextInt(16).toRadixString(16),
  ).join();

  static const _tooOld = 'Il faut Ma TV 3.136 sur le serveur pour jouer dans l’Arena.';
  static const _silent = 'Ma TV ne répond pas.';

  TvSourcesServer? get server {
    if (_server != null) return _server;
    try {
      return TvSourcesClient().server;
    } catch (_) {
      return null;
    }
  }

  bool get available => server != null;

  void close() => _client.close();

  Uri _uri(TvSourcesServer s, String what, [Map<String, String> query = const {}]) =>
      s.endpoint('/tv/api/arena$what', {...query, 'app': device});

  Future<ArenaReply<T>> _json<T extends Object>(
    String what,
    T? Function(Map<dynamic, dynamic> json) read, {
    Map<String, String> query = const {},
    Map<String, Object?>? body,
  }) async {
    final s = server;
    if (s == null) return (value: null, error: 'Ma TV n’est pas reliée à cet appareil.');
    try {
      final uri = _uri(s, what, query);
      final res = await (body == null
              ? _client.get(uri)
              : _client.post(uri, headers: const {'Content-Type': 'application/json'}, body: jsonEncode(body)))
          .timeout(const Duration(seconds: 10));
      Object? json;
      try {
        json = jsonDecode(utf8.decode(res.bodyBytes));
      } catch (_) {
        json = null;
      }
      if (res.statusCode == 200 && json is Map) {
        final value = read(json);
        return (value: value, error: value == null ? _silent : '');
      }
      final said = json is Map ? _text(json['error']) : '';
      // Une Ma TV d'avant la 3.136 ne connaît pas l'adresse.
      if (res.statusCode == 404 && (said.isEmpty || said == 'not found')) return (value: null, error: _tooOld);
      if (said.isEmpty || res.statusCode >= 500) return (value: null, error: _silent);
      return (value: null, error: '${said[0].toUpperCase()}${said.substring(1)}.');
    } catch (_) {
      return (value: null, error: _silent);
    }
  }

  Future<ArenaReply<ArenaHome>> home() => _json('', ArenaHome.fromJson);

  Future<ArenaReply<ArenaCup>> cup(String id) => _json('/tournoi', ArenaCup.fromJson, query: {'id': id});

  Future<ArenaReply<ArenaCup>> create({
    required String me,
    required ArenaGame game,
    required bool pool,
    List<String> players = const [],
  }) => _json('/creer', ArenaCup.fromJson, body: {
    'qui': me,
    'jeu': game.toJson(),
    'formule': pool ? 'poule' : 'elim',
    'joueurs': players,
  });

  Future<ArenaReply<ArenaCup>> act(String me, String cup, String action, [Map<String, Object?> more = const {}]) =>
      _json('/agir', ArenaCup.fromJson, body: {...more, 'qui': me, 'id': cup, 'action': action});

  /// Donne à l'adversaire le code d'un match en ligne ('' : plus de place), en
  /// insistant si Ma TV ne répond pas : sans lui, il attendrait pour rien.
  /// [wanted] : ce code est toujours le bon. Rend ce qu'il faut dire à l'hôte,
  /// '' si tout va bien.
  Future<String> shareRoom(
    String me,
    ArenaMatchRef ref,
    String code, {
    bool Function()? wanted,
    Duration pause = const Duration(seconds: 3),
  }) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      if (attempt > 0) await Future<void>.delayed(pause);
      if (!(wanted?.call() ?? true)) return '';
      final reply = await act(me, ref.cup, 'salon', {'match': ref.match, 'salon': code});
      if (reply.value != null) return '';
      if (reply.error == _silent) continue;
      final match = (await cup(ref.cup)).value?.match(ref.match);
      if (match == null || match.state != ArenaMatchState.playing || !match.awaits(me)) return '';
      return '${match.host} a déjà ouvert ce match : quitte la partie, puis rejoins-le depuis le tableau.';
    }
    return code.isEmpty ? '' : 'Ma TV ne répond pas : donne le code $code à ton adversaire.';
  }

  /// Retire le tournoi : '' si c'est fait, sinon pourquoi.
  Future<String> delete(String me, String cup) async =>
      (await _json<Object>('/agir', (j) => j, body: {'qui': me, 'id': cup, 'action': 'annuler'})).error;

  /// Envoie une image du match. [watchers] : combien de personnes regardent ;
  /// [stop] : inutile d'insister (match fini, ou lancé ailleurs).
  Future<({int? watchers, bool stop})> sendFrame(ArenaMatchRef ref, Uint8List jpeg) async {
    final s = server;
    if (s == null) return (watchers: null, stop: true);
    try {
      final res = await _client
          .post(
            _uri(s, '/image', {'id': ref.cup, 'match': ref.match}),
            headers: const {'Content-Type': 'image/jpeg'},
            body: jpeg,
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        return (watchers: json is Map ? _int(json['spectateurs']) : 0, stop: false);
      }
      return (watchers: null, stop: const {401, 403, 404, 410}.contains(res.statusCode));
    } catch (_) {
      return (watchers: null, stop: false);
    }
  }

  /// L'image suivante du match (Ma TV la retient jusqu'à ce qu'elle change).
  /// [over] : le match ne passe plus. Sans image ni [over] : rien de neuf.
  Future<({ArenaFrame? frame, bool over})> nextFrame(ArenaMatchRef ref, int after) async {
    final s = server;
    if (s == null) return (frame: null, over: true);
    try {
      final res = await _client
          .get(_uri(s, '/image', {'id': ref.cup, 'match': ref.match, 'apres': '$after'}))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 404) return (frame: null, over: true);
      final n = int.tryParse(res.headers['x-arena-n'] ?? '');
      if (res.statusCode != 200 || res.bodyBytes.isEmpty || n == null) return (frame: null, over: false);
      return (frame: (n: n, bytes: res.bodyBytes), over: false);
    } catch (_) {
      return (frame: null, over: false);
    }
  }
}
