// VJOD 5.48 : les jeux ouverts dans un émulateur installé restent sur
// l'appareil, pour démarrer tout de suite la fois suivante. Une limite de
// place (Réglages › Émulateurs, 20 Go par défaut) fait partir les jeux
// joués il y a le plus longtemps.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

import '../../platform/device_storage.dart';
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

/// Ce que les jeux gardés laissent toujours libre : les jaquettes, les
/// réglages et les sauvegardes doivent pouvoir s'écrire. Sur une box de 8 ou
/// 16 Go, c'est cette marge qui compte, pas la limite des réglages.
const int keptGamesFreeMarginBytes = 500 * 1024 * 1024;

/// En dessous, un téléchargement ne tient plus.
const int _smallestFreeBytes = 50 * 1024 * 1024;

/// Fait de la place avant un téléchargement : efface les jeux gardés les
/// plus anciens au-delà de la limite, ou quand l'appareil est presque plein.
Future<void> trimKeptGames({Directory? keep, int reserveBytes = 0}) async {
  try {
    final cached = await GameStorage.list();
    final games = <KeptGame>[
      for (final g in cached) (path: g.directory.path, bytes: g.bytes, lastUsed: await _lastUsed(g.directory)),
    ];
    var limitBytes = keptGamesLimitBytes;
    final free = await DeviceStorage.instance.freeBytes((await GameStorage.romsRoot()).path);
    if (free != null) {
      final kept = games.fold<int>(0, (s, g) => s + g.bytes);
      limitBytes = math.min(limitBytes, kept + free - keptGamesFreeMarginBytes);
    }
    final paths = gamesToTrim(games,
        limitBytes: limitBytes, reserveBytes: reserveBytes, keepPath: keep?.path);
    for (final g in cached) {
      if (paths.contains(g.directory.path)) await GameStorage.delete(g);
    }
  } catch (e) {
    // Le téléchargement dira s'il manque vraiment de la place.
    debugPrint('[Jeux gardés] Ménage impossible : $e');
  }
}

/// Fait de la place pour un jeu de [bytes] rangé dans [dir], quand
/// l'appareil est juste. Rend les octets qui manquent encore : 0 quand le jeu
/// tient, ou que l'appareil ne dit pas sa place libre.
Future<int> makeRoomForGame(Directory dir, int bytes) async {
  if (bytes <= 0) return 0;
  var free = await DeviceStorage.instance.freeBytes(dir.path);
  if (free == null) return 0;
  if (free < bytes + keptGamesFreeMarginBytes) {
    await trimKeptGames(keep: dir, reserveBytes: bytes);
    free = await DeviceStorage.instance.freeBytes(dir.path) ?? free;
  }
  return math.max(0, bytes + _smallestFreeBytes - free);
}

/// L'appareil est plein : un échec vient de là, pas de la connexion.
Future<bool> deviceIsFull(Directory dir) async {
  final free = await DeviceStorage.instance.freeBytes(dir.path);
  return free != null && free < _smallestFreeBytes;
}

const String deviceFullMessage =
    'Il n\'y a plus de place sur cet appareil. Libère de la place, puis réessaie.';

/// « Il manque 1,2 Go… »
String gameRoomMessage(int missingBytes) {
  const mb = 1024 * 1024;
  final amount = missingBytes >= 1024 * mb
      ? '${(missingBytes / (1024 * mb)).toStringAsFixed(1).replaceFirst('.', ',')} Go'
      : '${(missingBytes / mb).ceil()} Mo';
  return 'Il manque $amount sur cet appareil pour ce jeu. Libère de la place, puis réessaie.';
}
