// VJOD 5.48 : les jeux ouverts dans un émulateur installé restent sur
// l'appareil, pour démarrer tout de suite la fois suivante. Une limite de
// place (Réglages › Émulateurs, 20 Go par défaut) fait partir les jeux
// joués il y a le plus longtemps.
import 'dart:io';

import 'package:get_it/get_it.dart';

import '../../preference/user_preferences.dart';
import '../game_storage.dart';

/// Le fichier dont la date dit quand le jeu a servi pour la dernière fois.
const String gameLastUsedFile = '.dernier';

Future<void> markGameUsed(Directory dir) async {
  try {
    await File('${dir.path}/$gameLastUsedFile').writeAsString(DateTime.now().toIso8601String());
  } on FileSystemException {
    // Seul l'ordre du ménage en dépend.
  }
}

Future<DateTime> _lastUsed(Directory dir) async {
  try {
    final f = File('${dir.path}/$gameLastUsedFile');
    if (await f.exists()) return await f.lastModified();
    return (await dir.stat()).modified;
  } on FileSystemException {
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

/// Un jeu gardé : sa taille et sa dernière partie.
typedef KeptGame = ({String path, int bytes, DateTime lastUsed});

/// Les jeux à effacer, les plus anciens d'abord, pour que le total tienne
/// sous [limitBytes] avec [reserveBytes] de marge. [keepPath] n'est jamais
/// choisi (le jeu qu'on lance).
List<String> gamesToTrim(
  List<KeptGame> games, {
  required int limitBytes,
  int reserveBytes = 0,
  String? keepPath,
}) {
  var total = games.fold<int>(0, (s, g) => s + g.bytes);
  final oldestFirst = [...games]..sort((a, b) => a.lastUsed.compareTo(b.lastUsed));
  final out = <String>[];
  for (final g in oldestFirst) {
    if (total + reserveBytes <= limitBytes) break;
    if (g.path == keepPath) continue;
    out.add(g.path);
    total -= g.bytes;
  }
  return out;
}

int get keptGamesLimitBytes {
  final gb = GetIt.instance.isRegistered<UserPreferences>()
      ? GetIt.instance<UserPreferences>().get(UserPreferences.vjodGameKeepGb)
      : 20;
  return (gb <= 0 ? 20 : gb) * 1024 * 1024 * 1024;
}

/// Fait de la place avant un téléchargement : efface les jeux gardés les
/// plus anciens au-delà de la limite.
Future<void> trimKeptGames({Directory? keep, int reserveBytes = 0}) async {
  try {
    final cached = await GameStorage.list();
    final games = <KeptGame>[
      for (final g in cached) (path: g.directory.path, bytes: g.bytes, lastUsed: await _lastUsed(g.directory)),
    ];
    final paths = gamesToTrim(games,
        limitBytes: keptGamesLimitBytes, reserveBytes: reserveBytes, keepPath: keep?.path);
    for (final g in cached) {
      if (paths.contains(g.directory.path)) await GameStorage.delete(g);
    }
  } on FileSystemException {
    // Le téléchargement dira s'il manque vraiment de la place.
  }
}
