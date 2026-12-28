// Des sous-titres pour un film ou un épisode IPTV qui n'en a pas : Ma TV les
// cherche au moment où on les demande (français, russe, anglais) et les rend
// en SRT. VJOD les affiche lui-même par-dessus l'image
// (vjod_subtitle_layer.dart) : pareil sur ExoPlayer, mpv, le Mac et le
// navigateur, sans rouvrir la vidéo.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../util/vjod_log.dart';
import 'iptv_progress.dart';
import 'ma_tv.dart';

/// Les langues proposées, dans l'ordre du menu.
const iptvSubtitleLanguages = [('fr', 'Français'), ('ru', 'Russe'), ('en', 'Anglais')];

String iptvSubtitleLanguageName(String code) =>
    iptvSubtitleLanguages.where((l) => l.$1 == code).map((l) => l.$2).firstOrNull ?? code;

class SubtitleCue {
  final Duration start;
  final Duration end;
  final String text;
  const SubtitleCue(this.start, this.end, this.text);
}

/// Les répliques d'un sous-titre, dans l'ordre.
class SubtitleCues {
  SubtitleCues(Iterable<SubtitleCue> cues) : all = [...cues]..sort((a, b) => a.start.compareTo(b.start));

  final List<SubtitleCue> all;

  static final _times = RegExp(r'(\d+):(\d+):(\d+)[,.](\d{3})\s*-->\s*(\d+):(\d+):(\d+)[,.](\d{3})');

  /// Le SRT que rend Ma TV : blocs séparés par une ligne vide.
  static SubtitleCues parse(String srt) {
    Duration at(RegExpMatch m, int i) => Duration(
      hours: int.parse(m[i]!),
      minutes: int.parse(m[i + 1]!),
      seconds: int.parse(m[i + 2]!),
      milliseconds: int.parse(m[i + 3]!),
    );
    final out = <SubtitleCue>[];
    for (final block in srt.replaceAll('\r\n', '\n').split(RegExp(r'\n[ \t]*\n'))) {
      final lines = block.split('\n');
      final i = lines.indexWhere(_times.hasMatch);
      if (i < 0) continue;
      final m = _times.firstMatch(lines[i])!;
      final text = lines.skip(i + 1).join('\n').trim();
      if (text.isNotEmpty) out.add(SubtitleCue(at(m, 1), at(m, 5), text));
    }
    return SubtitleCues(out);
  }

  /// Le rang de la réplique qui passe à [position], sinon de la dernière d'avant.
  int indexAt(Duration position) {
    final next = all.indexWhere((c) => c.start > position);
    return next < 0 ? all.length - 1 : (next == 0 ? 0 : next - 1);
  }

  /// Ce qui s'affiche à [position] ; vide entre deux répliques. Deux
  /// répliques en même temps (deux personnes) se suivent sur deux lignes.
  String textAt(Duration position) {
    var lo = 0, hi = all.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (all[mid].start <= position) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final now = <String>[];
    for (var i = lo - 1; i >= 0 && i >= lo - 4; i--) {
      if (all[i].end > position) now.insert(0, all[i].text);
    }
    return now.join('\n');
  }
}

/// Un sous-titre téléchargé par Ma TV.
class IptvSubtitle {
  final String lang;

  /// Son rang chez Ma TV, et s'il y en a d'autres après lui.
  final int pick;
  final bool more;
  final SubtitleCues cues;
  const IptvSubtitle({required this.lang, required this.pick, required this.more, required this.cues});
}

/// Pourquoi il n'y a pas de sous-titre, en une phrase à afficher.
class IptvSubtitleProblem implements Exception {
  final String message;
  const IptvSubtitleProblem(this.message);
  @override
  String toString() => message;
}

class IptvSubtitles {
  IptvSubtitles({http.Client? httpClient, MaTvClient? maTv}) : _http = httpClient, _maTv = maTv ?? MaTvClient();

  final http.Client? _http;
  final MaTvClient _maTv;

  /// Ma TV interroge plusieurs sites, puis télécharge : ça peut être long.
  static const _timeout = Duration(seconds: 60);

  Map<String, String> _query(IptvWatch watch, String lang) => {
    'kind': watch.isSeries ? 'series' : 'movie',
    'id': watch.id,
    'lang': lang,
    if (watch.tmdb.isNotEmpty) 'tmdb': watch.tmdb,
    if (watch.name.isNotEmpty) 'name': watch.name,
    if (watch.isSeries) ...{'season': '${watch.season}', 'episode': '${watch.episode}'},
  };

  /// Le menu Sous-titres s'ouvre : Ma TV cherche déjà, sans rien télécharger.
  /// Sans réponse ni message : une Ma TV pas à jour ne connaît pas cet appel,
  /// et une panne se dira quand un sous-titre sera demandé.
  Future<void> warm(IptvWatch watch, String lang) async {
    final url = _maTv.server?.endpoint('/tv/api/vod/subs_warm', _query(watch, lang));
    if (url == null) return;
    try {
      await (_http?.get(url) ?? http.get(url)).timeout(const Duration(seconds: 10));
    } catch (e) {
      vjodLogError('IPTV : recherche de sous-titres en avance', e.runtimeType);
    }
  }

  /// Le sous-titre n° [pick] de ce qu'on regarde. [duration], quand elle est
  /// connue, écarte ceux d'un montage plus long.
  Future<IptvSubtitle> fetch(IptvWatch watch, String lang, {int pick = 0, Duration duration = Duration.zero}) async {
    final server = _maTv.server;
    if (server == null) throw const IptvSubtitleProblem('Ma TV n\'est pas réglée sur cet appareil.');
    final url = server.endpoint('/tv/api/vod/subs', {
      ..._query(watch, lang),
      if (pick > 0) 'pick': '$pick',
      if (duration > Duration.zero) 'dur': '${duration.inSeconds}',
    });
    Object? j;
    try {
      final r = await (_http?.get(url) ?? http.get(url)).timeout(_timeout);
      if (r.statusCode == 404) {
        throw const IptvSubtitleProblem('Ma TV doit être mise à jour pour télécharger des sous-titres.');
      }
      if (r.statusCode == 200) j = jsonDecode(utf8.decode(r.bodyBytes));
    } on IptvSubtitleProblem {
      rethrow;
    } catch (e) {
      vjodLogError('IPTV : sous-titres', e.runtimeType);
    }
    if (j is! Map) throw const IptvSubtitleProblem('Ma TV n\'a pas répondu. Réessaie dans un moment.');
    final error = j['error'];
    if (error is String && error.isNotEmpty) throw IptvSubtitleProblem(error);
    final cues = SubtitleCues.parse('${j['srt'] ?? ''}');
    if (cues.all.isEmpty) throw const IptvSubtitleProblem('Ce sous-titre est vide.');
    final got = j['pick'];
    return IptvSubtitle(lang: lang, pick: got is int ? got : pick, more: j['more'] == true, cues: cues);
  }
}
