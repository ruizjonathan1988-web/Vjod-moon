// VJOD 5.75 : les pubs des enregistrements de Ma TV. La seedbox les repère
// une fois l'enregistrement fini ; le lecteur saute celles dont elle est sûre
// et propose de passer les autres.
import 'package:shared_preferences/shared_preferences.dart';

class MaTvAdBreak {
  final Duration start;
  final Duration end;

  /// Assez nette pour être sautée toute seule.
  final bool sure;

  const MaTvAdBreak(this.start, this.end, {this.sure = false});

  Duration get length => end - start;

  static MaTvAdBreak? fromJson(Object? j) {
    if (j is! Map) return null;
    final s = j['s'], e = j['e'];
    if (s is! num || e is! num || s < 0 || e <= s) return null;
    Duration at(num v) => Duration(milliseconds: (v * 1000).round());
    return MaTvAdBreak(at(s), at(e), sure: j['sure'] == true);
  }

  static List<MaTvAdBreak> listFrom(Object? j) => [
    if (j is List)
      for (final e in j)
        if (fromJson(e) case final x?) x,
  ];
}

/// Ce que le lecteur fait des coupures : chacune n'est sautée qu'une fois, pour
/// que « Revoir » ou un retour en arrière la laissent passer.
class MaTvAdSkipper {
  MaTvAdSkipper(this.breaks, {this.auto = true});

  final List<MaTvAdBreak> breaks;
  final bool auto;
  final Set<MaTvAdBreak> _seen = {};

  /// Trop près de la fin, sauter ne sert plus à rien.
  static const _tail = Duration(seconds: 3);

  /// La coupure en cours à [pos], ou null.
  MaTvAdBreak? at(Duration pos) =>
      breaks.where((b) => pos >= b.start && pos < b.end - _tail).firstOrNull;

  /// La coupure à sauter maintenant, ou null ; elle ne le sera plus ensuite.
  MaTvAdBreak? take(Duration pos) {
    final b = at(pos);
    if (!auto || b == null || !b.sure || !_seen.add(b)) return null;
    return b;
  }
}

/// « 45 s », « 4 min ».
String adBreakLength(Duration d) => d.inSeconds < 90 ? '${d.inSeconds} s' : '${(d.inSeconds / 60).round()} min';

/// Le numéro de l'enregistrement lu à [url] (`/tv/rec/<n°>.ts`), ou null.
String? recordingIdOfUrl(String url) =>
    RegExp(r'/tv/rec/([a-z0-9]+)\.ts$').firstMatch(Uri.tryParse(url)?.path ?? '')?.group(1);

/// « Sauter les pubs tout seul », sur cet appareil (oui au départ).
class MaTvAdSkipSetting {
  const MaTvAdSkipSetting._();

  static const _key = 'vjod_rec_skip_ads';

  static Future<bool> get() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_key) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> set(bool on) async => (await SharedPreferences.getInstance()).setBool(_key, on);
}
