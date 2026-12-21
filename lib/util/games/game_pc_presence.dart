import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../data/services/vjod/tv_sources.dart';
import 'game_pc.dart';
import 'game_pc_share.dart';

/// VJOD 5.61 : le pote est-il devant son PC ? Sunshine ne le dit pas (le PC
/// reste souvent allumé). Un petit détecteur chez lui (tâche planifiée
/// Windows servie par Ma TV 3.129) envoie chaque minute à Ma TV le jeu
/// ouvert et le temps sans clavier ni souris. VJOD le lit avant de se
/// connecter et prévient, sans bloquer.
///
/// La logique pure est testée dans
/// `test/util/games/game_pc_presence_test.dart`.

/// Au-delà, l'état reçu est trop vieux : le PC est éteint, en veille, ou le
/// détecteur ne tourne plus.
const gamePcPresenceStale = Duration(minutes: 3);

/// Clavier ou souris touchés depuis moins que ça : le pote est sur son PC.
const gamePcPresenceRecent = Duration(minutes: 5);

/// Une appli en plein écran compte comme « utilisé » tant que le clavier ou
/// la souris ont bougé depuis moins que ça (un film se regarde sans toucher).
const gamePcPresenceFullscreen = Duration(minutes: 30);

/// Le dernier état envoyé par le PC du pote.
class GamePcPresence {
  /// Jeu Steam en cours, ou vide.
  final String game;

  /// Appli au premier plan en plein écran, ou vide.
  final String fullscreen;

  /// Secondes sans clavier ni souris au moment de l'envoi (-1 : inconnu).
  final int idle;

  /// Session Windows verrouillée : personne devant.
  final bool locked;

  /// Secondes depuis que Ma TV a reçu cet état.
  final int age;

  const GamePcPresence({
    this.game = '',
    this.fullscreen = '',
    this.idle = -1,
    this.locked = false,
    this.age = 0,
  });

  /// [json] est le champ « etat » de Ma TV. Vide ou illisible : null (aucun
  /// détecteur n'a encore rien envoyé).
  static GamePcPresence? fromJson(Object? json) {
    if (json is! Map || json.isEmpty || json['age'] is! num) return null;
    String text(String key) => (json[key] ?? '').toString().trim();
    return GamePcPresence(
      game: text('jeu'),
      fullscreen: text('plein_ecran'),
      idle: (json['inactif'] as num?)?.toInt() ?? -1,
      locked: json['verrou'] == true,
      age: (json['age'] as num).toInt(),
    );
  }

  bool get fresh => age <= gamePcPresenceStale.inSeconds;

  /// Secondes sans clavier ni souris à l'instant (-1 : inconnu).
  int get idleNow => idle < 0 ? -1 : idle + age;
}

String _minutes(int seconds) {
  final m = (seconds / 60).round();
  if (m < 60) return '$m min';
  final h = m ~/ 60;
  final rest = m % 60;
  return rest == 0 ? '$h h' : '$h h ${rest.toString().padLeft(2, '0')}';
}

/// L'avertissement à montrer avant de se connecter, ou null si personne ne
/// semble devant le PC. [busy] : Sunshine diffuse déjà (Moonlight posera
/// lui-même la question, et le jeu vu est alors celui du joueur à distance).
String? gamePcPresenceWarning(GamePcPresence? p, {bool busy = false}) {
  if (p == null || busy || !p.fresh || p.locked) return null;
  if (p.game.isNotEmpty) return 'Ton pote joue à ${p.game} en ce moment.';
  final idle = p.idleNow;
  if (idle < 0) return null;
  if (p.fullscreen.isNotEmpty && idle < gamePcPresenceFullscreen.inSeconds) {
    return 'Ton pote a ${p.fullscreen} ouvert en plein écran.';
  }
  if (idle < gamePcPresenceRecent.inSeconds) {
    return idle < 60
        ? 'Ton pote utilise son PC en ce moment.'
        : 'Ton pote a utilisé son PC il y a ${_minutes(idle)}.';
  }
  return null;
}

/// La ligne « Sur place » de l'écran PC de jeu.
String gamePcPresenceLine(GamePcPresence? p, {bool busy = false}) {
  if (p == null) return 'Sur place : pas de détecteur sur le PC du pote.';
  if (!p.fresh) {
    return 'Sur place : pas de nouvelles depuis ${_minutes(p.age)} '
        '(PC éteint ou en veille).';
  }
  if (busy) return 'Sur place : le PC diffuse déjà un jeu à distance.';
  final warning = gamePcPresenceWarning(p);
  if (warning != null) return 'Sur place : $warning';
  if (p.locked) return 'Sur place : personne (session verrouillée).';
  final idle = p.idleNow;
  if (idle < 0) return 'Sur place : personne, semble-t-il.';
  return 'Sur place : personne depuis ${_minutes(idle)}.';
}

/// L'adresse où le détecteur envoie l'état : [base] est l'adresse de Ma TV.
String gamePcDetectorUrl(String base, String token) {
  var url = base.trim();
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return '$url/tv/api/pc_ami/etat?j=${Uri.encodeQueryComponent(token)}';
}

/// La ligne à coller dans PowerShell sur le PC du pote. Ma TV sert le
/// script ; [retirer] donne la ligne qui l'enlève.
String gamePcDetectorCommand(String detectorUrl, {bool retirer = false}) =>
    '${retirer ? r'$retirer=1; ' : ''}'
    "\$u='$detectorUrl'; irm (\$u.Replace('/etat?','/script?')) | iex";

/// Le message à envoyer au pote pour qu'il pose le détecteur.
String gamePcDetectorMessage(String detectorUrl) =>
    'Pour que VJOD me prévienne quand tu es sur ton PC (et que je ne te '
    'coupe pas en pleine partie), il y a un petit détecteur à poser une '
    'seule fois, sans rien installer :\n'
    '1. Touche Windows, tape PowerShell, puis Entrée.\n'
    '2. Colle cette ligne, puis Entrée :\n\n'
    '${gamePcDetectorCommand(detectorUrl)}\n\n'
    'Il envoie seulement, chaque minute : le jeu Steam ouvert, l’appli en '
    'plein écran, et depuis combien de temps clavier et souris n’ont pas '
    'bougé. Ni image, ni frappe, ni fichier, et aucun port ouvert.\n'
    'Pour l’enlever, même chose avec cette ligne :\n\n'
    '${gamePcDetectorCommand(detectorUrl, retirer: true)}';

/// Parle à Ma TV : lit l'état, donne ou change le jeton du détecteur.
/// Réservé aux profils qui ont droit au PC du pote.
class GamePcPresenceClient {
  static TvSourcesServer? _server() {
    try {
      return TvSourcesClient().server;
    } catch (_) {
      return null;
    }
  }

  /// Le dernier état, ou null (pas de détecteur, Ma TV muette, ou plus de
  /// 4 secondes : on ne fait jamais attendre le joueur).
  static Future<GamePcPresence?> fetch({
    String pcId = gamePcLegacyId,
    http.Client? client,
  }) async {
    if (!gamePcAllowed) return null;
    final server = _server();
    if (server == null) return null;
    final c = client ?? http.Client();
    try {
      final res = await c
          .get(server.endpoint('/tv/api/pc_ami/etat', {'pc': pcId}))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      return GamePcPresence.fromJson(body is Map ? body['etat'] : null);
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }

  /// L'adresse à donner au détecteur du PC [pcId], jeton compris (un jeton
  /// par PC : il ne sert qu'à envoyer l'état de ce PC-là). [renew] : change
  /// le jeton, ce qui coupe l'ancien détecteur. Null si Ma TV ne répond pas
  /// (il faut Ma TV 3.129, et 3.131 pour plusieurs PC).
  static Future<String?> detectorUrl({
    String pcId = gamePcLegacyId,
    bool renew = false,
    http.Client? client,
  }) async {
    if (!gamePcAllowed) return null;
    final server = _server();
    if (server == null) return null;
    final uri = server.endpoint('/tv/api/pc_ami/jeton', {'pc': pcId});
    final c = client ?? http.Client();
    try {
      final res = await (renew ? c.post(uri) : c.get(uri))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      final token = body is Map ? body['jeton']?.toString() ?? '' : '';
      if (token.isEmpty) return null;
      return gamePcDetectorUrl(server.url, token);
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }
}
