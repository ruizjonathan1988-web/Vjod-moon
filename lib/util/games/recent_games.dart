import 'dart:convert';

import 'package:get_it/get_it.dart';

import '../../preference/user_preferences.dart';
import 'romm.dart';

/// Un jeu lancé récemment : de quoi revenir à sa fiche d'un appui.
class RecentGame {
  const RecentGame({required this.route, required this.title, this.system = '', this.at});

  final String route;
  final String title;
  final String system;

  /// Quand il a été lancé (VJOD 5.50, pour la rangée Reprendre de l'Accueil).
  final DateTime? at;

  Map<String, String> toJson() => {
    'route': route,
    'title': title,
    'system': system,
    if (at != null) 'at': at!.toUtc().toIso8601String(),
  };

  static RecentGame? fromJson(Object? json) {
    if (json is! Map) return null;
    final route = '${json['route'] ?? ''}';
    final title = '${json['title'] ?? ''}';
    if (route.isEmpty || title.isEmpty) return null;
    return RecentGame(
      route: route,
      title: title,
      system: shownGameSystem('${json['system'] ?? ''}'),
      at: DateTime.tryParse('${json['at'] ?? ''}'),
    );
  }
}

/// Combien « Reprendre une partie » en garde.
const recentGamesKept = 8;

/// [list] lu depuis le texte enregistré ; un texte abîmé donne une liste vide.
List<RecentGame> decodeRecentGames(String raw) {
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [for (final e in list) ?RecentGame.fromJson(e)];
  } catch (_) {
    return const [];
  }
}

/// [game] en tête, sans doublon de fiche, [recentGamesKept] au plus.
List<RecentGame> pushRecentGame(List<RecentGame> list, RecentGame game) => [
  game,
  for (final g in list) if (g.route != game.route) g,
].take(recentGamesKept).toList();

UserPreferences? get _prefs =>
    GetIt.instance.isRegistered<UserPreferences>() ? GetIt.instance<UserPreferences>() : null;

List<RecentGame> readRecentGames() {
  final p = _prefs;
  return p == null ? const [] : decodeRecentGames(p.get(UserPreferences.vjodRecentGames));
}

Future<void> rememberGame(RecentGame game) async {
  final p = _prefs;
  if (p == null) return;
  final dated = game.at != null
      ? game
      : RecentGame(route: game.route, title: game.title, system: game.system, at: DateTime.now());
  final next = pushRecentGame(readRecentGames(), dated);
  await p.set(UserPreferences.vjodRecentGames, jsonEncode([for (final g in next) g.toJson()]));
}

/// VJOD 5.50 : les parties à reprendre depuis l'Accueil, mêlées aux films et
/// séries : lancées depuis moins de [within], [max] au plus. Pur, testé.
List<RecentGame> recentGamesForHome(List<RecentGame> list, DateTime now,
        {Duration within = const Duration(days: 7), int max = 3}) =>
    [
      for (final g in list)
        if (g.at != null && now.difference(g.at!) <= within) g,
    ].take(max).toList();
