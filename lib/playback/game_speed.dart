// Petites box : saut d'images automatique et mesure de vitesse des jeux.
//
// Pendant une partie, VJOD relève toutes les 15 secondes combien d'images
// l'émulateur a calculées, sautées ou rendues en retard. Après une minute de
// vrai jeu (sans pause, sans avance rapide, sans partie à deux), il en tire un
// verdict pour la console sur cet appareil : « Jouable », « Limite » ou
// « Trop lourd ». Le verdict s'affiche ensuite sur la console et sur la fiche
// de ses jeux, et c'est lui qui dira, plus tard, quand proposer de jouer
// depuis le PC.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../preference/user_preferences.dart';
import '../util/game_cores.dart';

/// Ce que l'appareil donne sur une console.
enum GameSpeedVerdict { playable, limit, tooHeavy }

/// Le mot gardé dans les préférences pour chaque verdict.
const Map<GameSpeedVerdict, String> _verdictCodes = {
  GameSpeedVerdict.playable: 'ok',
  GameSpeedVerdict.limit: 'limite',
  GameSpeedVerdict.tooHeavy: 'lourd',
};

/// Le libellé montré à l'écran.
String gameSpeedLabel(GameSpeedVerdict verdict) => switch (verdict) {
  GameSpeedVerdict.playable => 'Jouable sur cet appareil',
  GameSpeedVerdict.limit => 'Limite sur cet appareil',
  GameSpeedVerdict.tooHeavy => 'Trop lourd pour cet appareil',
};

/// Le libellé court, pour les tuiles des consoles.
String gameSpeedShortLabel(GameSpeedVerdict verdict) => switch (verdict) {
  GameSpeedVerdict.playable => 'Jouable',
  GameSpeedVerdict.limit => 'Limite',
  GameSpeedVerdict.tooHeavy => 'Trop lourd',
};

/// Les compteurs de l'émulateur à un instant donné (cumulés depuis le
/// chargement du jeu).
class GameSpeedSample {
  const GameSpeedSample({
    required this.frames,
    required this.skipped,
    required this.late,
    required this.fps,
  });

  final int frames;
  final int skipped;
  final int late;
  final double fps;

  static GameSpeedSample? fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return null;
    final frames = map['frames'];
    final fps = map['fps'];
    if (frames is! num || fps is! num || fps <= 0) return null;
    return GameSpeedSample(
      frames: frames.toInt(),
      skipped: (map['skipped'] as num?)?.toInt() ?? 0,
      late: (map['late'] as num?)?.toInt() ?? 0,
      fps: fps.toDouble(),
    );
  }
}

/// Le temps de vrai jeu qu'il faut avant de juger.
const Duration gameSpeedMinimumPlay = Duration(seconds: 60);

/// Le verdict après [seconds] de jeu pendant lesquelles l'émulateur a calculé
/// [frames] images (dont [skipped] non affichées, [late] en retard), pour un
/// jeu prévu à [fps] images par seconde. Null tant qu'on a trop peu joué.
/// Pur, testé.
GameSpeedVerdict? gameSpeedVerdict({
  required double seconds,
  required int frames,
  required int skipped,
  required int late,
  required double fps,
}) {
  if (seconds < gameSpeedMinimumPlay.inSeconds || fps <= 0 || frames <= 0) {
    return null;
  }
  // La vitesse du jeu : 1 = vitesse normale, 0,8 = le jeu tourne au ralenti.
  final speed = frames / (seconds * fps);
  final skipRatio = skipped / frames;
  final lateRatio = late / frames;
  if (speed < 0.9 || skipRatio > 0.3) return GameSpeedVerdict.tooHeavy;
  if (speed < 0.97 || skipRatio > 0.05 || lateRatio > 0.2) {
    return GameSpeedVerdict.limit;
  }
  return GameSpeedVerdict.playable;
}

/// Le nombre maximal d'images sautées d'affilée selon l'appareil : beaucoup
/// sur une petite box, un peu ailleurs pour lisser un à-coup.
int autoFrameskipFor(GameDeviceTier tier) => switch (tier) {
  GameDeviceTier.light => 3,
  GameDeviceTier.normal => 2,
  GameDeviceTier.strong => 1,
};

/// Additionne les compteurs des seuls moments de vrai jeu. [read] lit les
/// compteurs de l'émulateur ; [clock] donne l'heure (remplaçable en test).
class GameSpeedMeter {
  GameSpeedMeter({
    required Future<GameSpeedSample?> Function() read,
    DateTime Function()? clock,
  }) : _read = read,
       _clock = clock ?? DateTime.now;

  final Future<GameSpeedSample?> Function() _read;
  final DateTime Function() _clock;

  GameSpeedSample? _last;
  DateTime? _lastAt;
  bool _lastActive = false;
  bool _interrupted = false;

  double _seconds = 0;
  int _frames = 0;
  int _skipped = 0;
  int _late = 0;
  double _fps = 0;

  /// Le temps de vrai jeu compté jusqu'ici.
  double get seconds => _seconds;

  /// La partie vient de s'arrêter un moment (menu, accueil…). Même finie avant
  /// le prochain relevé, cette pause ne doit pas passer pour un jeu lent :
  /// l'intervalle en cours est ignoré.
  void interrupt() => _interrupted = true;

  /// Relève les compteurs. [active] dit si la partie a tourné normalement
  /// depuis le dernier relevé (pas en pause, pas d'avance rapide, pas à
  /// deux, appli au premier plan) : sinon l'intervalle est ignoré.
  Future<void> tick({required bool active}) async {
    final sample = await _read();
    final now = _clock();
    final last = _last;
    final lastAt = _lastAt;
    if (sample != null &&
        last != null &&
        lastAt != null &&
        active &&
        _lastActive &&
        !_interrupted &&
        sample.frames >= last.frames) {
      _seconds += now.difference(lastAt).inMilliseconds / 1000.0;
      _frames += sample.frames - last.frames;
      _skipped += (sample.skipped - last.skipped).clamp(0, 1 << 30);
      _late += (sample.late - last.late).clamp(0, 1 << 30);
      _fps = sample.fps;
    }
    _last = sample;
    _lastAt = now;
    _lastActive = active;
    _interrupted = false;
  }

  /// Le verdict, ou null tant qu'on a trop peu joué.
  GameSpeedVerdict? get verdict => gameSpeedVerdict(
    seconds: _seconds,
    frames: _frames,
    skipped: _skipped,
    late: _late,
    fps: _fps,
  );
}

/// Lit « n64=lourd|psp=ok ». Pur, testé.
Map<String, GameSpeedVerdict> decodeGameSpeeds(String raw) {
  final byCode = {for (final e in _verdictCodes.entries) e.value: e.key};
  return {
    for (final part in raw.split('|'))
      if (part.contains('=') && byCode.containsKey(part.substring(part.indexOf('=') + 1)))
        part.substring(0, part.indexOf('=')): byCode[part.substring(part.indexOf('=') + 1)]!,
  };
}

/// Écrit « n64=lourd|psp=ok ». Pur, testé.
String encodeGameSpeeds(Map<String, GameSpeedVerdict> speeds) => [
  for (final e in speeds.entries) '${e.key}=${_verdictCodes[e.value]}',
].join('|');

/// Le verdict à montrer pour la console [core] : celui mesuré sur cet
/// appareil s'il existe, sinon une estimation sur une petite box (la
/// GameCube n'y tourne pas, les autres consoles lourdes sont limites).
/// Null quand il n'y a rien d'utile à dire. Pur, testé.
GameSpeedVerdict? gameSpeedFor(
  String core, {
  required Map<String, GameSpeedVerdict> measured,
  required GameDeviceTier tier,
}) {
  final known = measured[core];
  if (known != null) return known;
  if (tier != GameDeviceTier.light) return null;
  if (core == 'gamecube') return GameSpeedVerdict.tooHeavy;
  return heavyNativeCore(core) ? GameSpeedVerdict.limit : null;
}

/// Les verdicts gardés sur l'appareil (les préférences de VJOD ne suivent
/// pas le compte : une box et un téléphone ont chacun les leurs).
abstract final class GameSpeeds {
  static UserPreferences? get _prefs =>
      GetIt.instance.isRegistered<UserPreferences>() ? GetIt.instance<UserPreferences>() : null;

  static Map<String, GameSpeedVerdict> get measured =>
      decodeGameSpeeds(_prefs?.get(UserPreferences.vjodGameSpeeds) ?? '');

  /// Le verdict à montrer pour [core] sur cet appareil.
  static GameSpeedVerdict? forCore(String core) {
    try {
      return gameSpeedFor(core, measured: measured, tier: currentGameDeviceTier);
    } catch (_) {
      return null;
    }
  }

  static Future<void> record(String core, GameSpeedVerdict verdict) async {
    final p = _prefs;
    if (p == null || core.isEmpty) return;
    await p.set(UserPreferences.vjodGameSpeeds, encodeGameSpeeds({...measured, core: verdict}));
  }
}

/// Les appels à l'hôte des jeux (Android seulement ; ailleurs, sans effet).
class GameSpeedChannel {
  GameSpeedChannel({MethodChannel? channel})
    : _control = channel ?? const MethodChannel('moonfin/native_game_control');

  final MethodChannel _control;

  Future<void> setAutoFrameskip(int max) async {
    try {
      await _control.invokeMethod<void>('setAutoFrameskip', {'max': max});
    } catch (_) {}
  }

  Future<GameSpeedSample?> read() async {
    try {
      return GameSpeedSample.fromMap(
        await _control.invokeMethod<Map<dynamic, dynamic>>('speedStats'),
      );
    } catch (_) {
      return null;
    }
  }
}
