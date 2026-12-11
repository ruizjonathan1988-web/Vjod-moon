/// Plafond de qualité appris par appareil (IPTV : chaînes et films).
///
/// Une box branchée sur une télé 4K annonce 2160 à Ma TV. Si elle saccade
/// sur la 4K mais lit bien le 1080p, VJOD s'en souvient : après
/// [LearnedCeiling.stallsToCap] saccades sur une source 4K en
/// [LearnedCeiling.window], sans lecture 4K fluide entre-temps, le plafond
/// « Auto » de cet appareil passe à 1080p. Il s'efface seul au bout de
/// [LearnedCeiling.forgetAfter] (nouvelle box, nouveau firmware) ou quand
/// l'utilisateur choisit lui-même 4K. Un choix manuel gagne toujours.
library;

import 'dart:convert';

import 'package:get_it/get_it.dart';

import '../../../preference/seerr_preferences.dart';
import 'xtream_catalog.dart';

/// La règle, sans stockage : un état immuable qu'on fait avancer.
class LearnedCeiling {
  const LearnedCeiling({this.stalls = const [], this.cappedAt});

  /// Les saccades comptées sur une source 4K, la plus ancienne d'abord.
  final List<DateTime> stalls;

  /// Quand le plafond appris est passé à 1080p (null : pas de plafond appris).
  final DateTime? cappedAt;

  /// Une source de cette hauteur ou plus compte comme de la 4K.
  static const uhd = 2000;

  /// Le plafond appris.
  static const capTo = 1080;

  /// Saccades en 4K qui font passer l'appareil en 1080p.
  static const stallsToCap = 3;

  /// La fenêtre glissante où elles doivent tomber.
  static const window = Duration(days: 7);

  /// Au bout de ce délai, le plafond appris s'efface.
  static const forgetAfter = Duration(days: 30);

  /// Les saccades plus rapprochées que ça ne comptent qu'une fois : une
  /// chaîne qui saccade enchaîne les alertes en une minute, ce n'est qu'une
  /// mauvaise soirée, pas trois.
  static const sameOccasion = Duration(hours: 1);

  /// Le plafond appris à [now], null quand il n'y en a pas (ou plus).
  int? ceiling(DateTime now) {
    final at = cappedAt;
    if (at == null || now.difference(at) >= forgetAfter) return null;
    return capTo;
  }

  /// Une saccade ou un blocage sur une source de [height] lignes. Ne compte
  /// que pour une source 4K dont la hauteur est connue.
  LearnedCeiling stalled(int? height, DateTime now) {
    if (height == null || height < uhd) return this;
    if (ceiling(now) != null) return this;
    final recent = [
      for (final t in stalls)
        if (now.difference(t) < window) t,
    ];
    if (recent.isNotEmpty && now.difference(recent.last) < sameOccasion) {
      return LearnedCeiling(stalls: recent);
    }
    recent.add(now);
    if (recent.length >= stallsToCap) return LearnedCeiling(cappedAt: now);
    return LearnedCeiling(stalls: recent);
  }

  /// Une lecture fluide d'une source de [height] lignes : en 4K, elle remet
  /// le compteur à zéro (le plafond déjà appris reste jusqu'à son terme).
  LearnedCeiling smooth(int? height, DateTime now) {
    if (height == null || height < uhd || stalls.isEmpty) return this;
    return LearnedCeiling(cappedAt: ceiling(now) == null ? null : cappedAt);
  }

  String encode() => jsonEncode({
        's': [for (final t in stalls) t.millisecondsSinceEpoch],
        if (cappedAt != null) 'c': cappedAt!.millisecondsSinceEpoch,
      });

  static LearnedCeiling decode(String raw) {
    if (raw.isEmpty) return const LearnedCeiling();
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const LearnedCeiling();
      final s = j['s'];
      final c = j['c'];
      return LearnedCeiling(
        stalls: [
          if (s is List)
            for (final v in s)
              if (v is num) DateTime.fromMillisecondsSinceEpoch(v.toInt()),
        ],
        cappedAt: c is num ? DateTime.fromMillisecondsSinceEpoch(c.toInt()) : null,
      );
    } catch (_) {
      return const LearnedCeiling();
    }
  }
}

/// Le plafond appris de cet appareil, gardé dans les préférences (pour tout
/// l'appareil, comme le choix de qualité Ma TV).
class MaTvCeiling {
  static String _memory = '';

  static SeerrPreferences? get _prefs {
    final getIt = GetIt.instance;
    return getIt.isRegistered<SeerrPreferences>() ? getIt<SeerrPreferences>() : null;
  }

  static LearnedCeiling get state => LearnedCeiling.decode(_prefs?.maTvCeiling ?? _memory);

  static Future<void> _save(LearnedCeiling c) async {
    final raw = c.stalls.isEmpty && c.cappedAt == null ? '' : c.encode();
    _memory = raw;
    final p = _prefs;
    if (p != null) await p.setMaTvCeiling(raw);
  }

  /// 1080 quand la 4K a saccadé sur cet appareil, sinon null.
  static int? learned({DateTime? now}) => state.ceiling(now ?? DateTime.now());

  /// Une saccade ou un blocage sur une source de [height] lignes (null :
  /// hauteur inconnue, rien n'est compté).
  static Future<void> stalled(int? height, {DateTime? now}) async {
    if (height == null || height < LearnedCeiling.uhd) return;
    final before = state;
    final after = before.stalled(height, now ?? DateTime.now());
    if (identical(after, before)) return;
    await _save(after);
  }

  /// Une lecture fluide d'une source de [height] lignes.
  static Future<void> smooth(int? height, {DateTime? now}) async {
    if (height == null || height < LearnedCeiling.uhd) return;
    final before = state;
    final after = before.smooth(height, now ?? DateTime.now());
    if (identical(after, before)) return;
    await _save(after);
  }

  /// Oublie tout (l'utilisateur a choisi lui-même la 4K).
  static Future<void> forget() => _save(const LearnedCeiling());

  /// Pour les tests.
  static void resetForTest() => _memory = '';
}

/// Rend une hauteur lue par un lecteur utilisable : null quand elle n'est pas
/// connue (0 ou négative).
int? knownHeight(int? h) => h != null && h > 0 ? h : null;

/// La hauteur d'un film en lecture : celle que voit le lecteur ([seen]),
/// sinon la qualité demandée dans son adresse (`?q=4K`) ; null si inconnue.
int? filmHeight(int? seen, String url) {
  final h = knownHeight(seen);
  if (h != null) return h;
  final q = Uri.tryParse(url)?.queryParameters['q'] ?? '';
  return knownHeight(qualityHeight(q));
}
