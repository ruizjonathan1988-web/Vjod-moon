// « Ton année VJOD » : le récap de l'année, d'après le module Playback
// Reporting de Jellyfin (comme « Le mois à la maison », mais sur l'année,
// lecture par lecture, pour raconter l'année de chacun). Jellyfin ne répond
// qu'à un administrateur.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'watch_month.dart';

/// Une lecture : qui, quoi, combien de temps, quand.
class YearPlay {
  final String who;
  final String type;
  final String name;
  final double hours;
  final DateTime at;

  /// L'élément Jellyfin (épisode ou film), pour l'image et le générique.
  final String itemId;

  const YearPlay(this.who, this.type, this.name, this.hours, this.at, {this.itemId = ''});

  bool get isEpisode => type == 'Episode';
  bool get isMovie => type == 'Movie';
}

/// Le profil de spectateur, d'après l'heure où l'on regarde le plus.
enum YearPersona {
  earlyBird('Lève-tôt', 'Tu lances tes épisodes avant tout le monde.'),
  afternoon('Pro de l’après-midi', 'Le canapé, c’est entre midi et le goûter.'),
  evening('Roi de la soirée', 'Le prime time, c’est toi.'),
  nightOwl('Couche-tard', 'Quand la maison dort, toi tu regardes.');

  final String title;
  final String line;
  const YearPersona(this.title, this.line);

  static YearPersona ofHour(int h) {
    if (h >= 5 && h < 12) return earlyBird;
    if (h >= 12 && h < 18) return afternoon;
    if (h >= 18 && h < 23) return evening;
    return nightOwl;
  }
}

class VjodYear {
  final int year;

  /// Profil raconté, ou null pour toute la maison.
  final String? who;
  final double totalHours;
  final int films;
  final int episodes;

  /// Jours où quelque chose a été regardé.
  final int activeDays;
  final List<(String, double)> topSeries;
  final List<(String, double)> topFilms;

  /// Heures par mois, de janvier (0) à décembre (11).
  final List<double> months;

  /// Heures par jour de la semaine, du lundi (0) au dimanche (6).
  final List<double> weekdays;
  final YearPersona? persona;

  /// Le plus gros jour : date et heures.
  final (DateTime, double)? biggestDay;

  /// Le marathon : série, nombre d'épisodes dans la même journée, date.
  final (String, int, DateTime)? binge;

  /// Le premier titre de l'année.
  final String? first;

  /// Toute la maison : profil → heures, le plus d'abord.
  final List<(String, double)> people;

  /// Série ou film → un élément Jellyfin à son nom (épisode ou film), pour
  /// son image et son générique.
  final Map<String, String> itemIds;

  const VjodYear({
    required this.year,
    this.who,
    this.totalHours = 0,
    this.films = 0,
    this.episodes = 0,
    this.activeDays = 0,
    this.topSeries = const [],
    this.topFilms = const [],
    this.months = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.weekdays = const [0, 0, 0, 0, 0, 0, 0],
    this.persona,
    this.biggestDay,
    this.binge,
    this.first,
    this.people = const [],
    this.itemIds = const {},
  });

  bool get isEmpty => totalHours <= 0;

  /// Pour l'instant, Jon seul (profil ava88) voit « Ton année VJOD ».
  static const testers = {'ava88'};
  static bool allowedFor(String? name) => testers.contains(name?.trim().toLowerCase());

  /// Rang du profil raconté dans la maison (1 = celui qui a le plus
  /// regardé), 0 si on raconte toute la maison ou s'il n'y figure pas.
  int get rank {
    if (who == null) return 0;
    final i = people.indexWhere((p) => p.$1 == who);
    return i < 0 ? 0 : i + 1;
  }

  /// Le mois le plus regardé (0 = janvier), -1 si rien.
  int get bestMonth => _argMax(months);

  /// Le jour de la semaine préféré (0 = lundi), -1 si rien.
  int get bestWeekday => _argMax(weekdays);

  static int _argMax(List<double> v) {
    var best = -1;
    var max = 0.0;
    for (var i = 0; i < v.length; i++) {
      if (v[i] > max) {
        max = v[i];
        best = i;
      }
    }
    return best;
  }

  static const monthNames = [
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];
  static const weekdayNames = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

  /// « 14 mars ».
  static String day(DateTime d) => '${d.day == 1 ? '1er' : d.day} ${monthNames[d.month - 1]}';

  /// L'année racontée : l'année en cours, sauf début janvier où l'on
  /// raconte encore celle qui vient de finir.
  static int yearFor(DateTime now) => now.month == 1 && now.day <= 15 ? now.year - 1 : now.year;

  static String query(int year) =>
      "SELECT UserId, ItemType, ItemName, PlayDuration, DateCreated, ItemId FROM PlaybackActivity "
      "WHERE DateCreated >= '$year-01-01' AND DateCreated < '${year + 1}-01-01' ORDER BY DateCreated";

  /// « 2026-03-14 21:33:12.1234567 » (heure locale du serveur).
  static DateTime? parseDate(Object? v) {
    var s = '${v ?? ''}'.trim();
    if (s.length < 10) return null;
    if (s.length > 19) s = s.substring(0, 19);
    return DateTime.tryParse(s.replaceFirst(' ', 'T'));
  }

  /// « 2026-03-14T22:00:00.0000000Z » (Jellyfin, en UTC) → heure locale.
  static DateTime? parseUtc(Object? v) {
    final s = '${v ?? ''}'.trim().replaceFirstMapped(RegExp(r'(\.\d{6})\d+'), (m) => m.group(1)!);
    return DateTime.tryParse(s)?.toLocal();
  }

  /// Lignes du module : [qui, type, nom, secondes, date, id de l'élément].
  static List<YearPlay> playsOf(List<List<Object?>> rows) {
    final out = <YearPlay>[];
    for (final r in rows) {
      if (r.length < 5) continue;
      final h = (double.tryParse('${r[3]}') ?? 0) / 3600;
      final at = parseDate(r[4]);
      if (h <= 0 || at == null) continue;
      out.add(YearPlay('${r[0] ?? ''}'.trim(), '${r[1] ?? ''}', '${r[2] ?? ''}'.trim(), h, at,
          itemId: r.length > 5 ? '${r[5] ?? ''}'.trim() : ''));
    }
    return out;
  }

  /// Remet les lectures à l'échelle d'un vrai visionnage. Playback Reporting
  /// note chaque ouverture du lecteur : un film relancé dix fois, laissé en
  /// pause ou repris par Ma TV s'additionne bien au-delà de sa durée. Ici :
  /// les essais de moins de 2 minutes ne comptent pas, et un même profil ne
  /// compte pas plus que la durée de l'élément ([runtimes], en heures, par id)
  /// pour un même élément le même jour.
  static List<YearPlay> tidy(List<YearPlay> plays, Map<String, double> runtimes) {
    final sorted = [...plays]..sort((a, b) => a.at.compareTo(b.at));
    final used = <String, double>{};
    final out = <YearPlay>[];
    for (final p in sorted) {
      if (p.hours < 2 / 60) continue;
      var h = p.hours;
      final cap = p.itemId.isEmpty ? null : runtimes[p.itemId];
      if (cap != null && cap > 0) {
        final key = '${p.who}|${p.itemId}|${p.at.year}-${p.at.month}-${p.at.day}';
        final left = cap - (used[key] ?? 0);
        if (left <= 1 / 60) continue;
        if (h > left) h = left;
        used[key] = (used[key] ?? 0) + h;
      }
      out.add(h == p.hours ? p : YearPlay(p.who, p.type, p.name, h, p.at, itemId: p.itemId));
    }
    return out;
  }

  /// La durée (en heures) de chaque élément, demandée à Jellyfin par paquets.
  static Future<Map<String, double>> runtimes({
    required String baseUrl,
    required String token,
    required Iterable<String> ids,
    http.Client? client,
  }) async {
    final list = ids.where((i) => i.isNotEmpty).toSet().toList();
    final out = <String, double>{};
    for (var i = 0; i < list.length; i += 100) {
      try {
        final uri = Uri.parse('$baseUrl/Items').replace(queryParameters: {
          'Ids': list.skip(i).take(100).join(','),
          'EnableImages': 'false',
          'EnableUserData': 'false',
        });
        final headers = WatchMonth.auth(token);
        final r = await (client?.get(uri, headers: headers) ?? http.get(uri, headers: headers))
            .timeout(const Duration(seconds: 15));
        if (r.statusCode != 200) continue;
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        for (final it in (j is Map ? (j['Items'] as List? ?? const []) : const [])) {
          if (it is! Map) continue;
          final ticks = (it['RunTimeTicks'] as num?)?.toDouble() ?? 0;
          if (ticks > 0) out['${it['Id'] ?? ''}'] = ticks / 1e7 / 3600;
        }
      } catch (_) {}
    }
    return out;
  }

  /// Les lectures brutes du module, remises à l'échelle avec [tidy].
  static Future<List<YearPlay>> tidyFromServer(
    List<List<Object?>> rows, {
    required String baseUrl,
    required String token,
    http.Client? client,
  }) async {
    final plays = playsOf(rows);
    final rt = await runtimes(baseUrl: baseUrl, token: token, ids: plays.map((p) => p.itemId), client: client);
    return tidy(plays, rt);
  }

  /// Les profils présents, celui qui a le plus regardé d'abord.
  static List<String> peopleOf(List<YearPlay> plays) => [for (final e in _top(_byPerson(plays), 1000)) e.$1];

  static Map<String, double> _byPerson(List<YearPlay> plays) {
    final m = <String, double>{};
    for (final p in plays) {
      if (p.who.isNotEmpty) m[p.who] = (m[p.who] ?? 0) + p.hours;
    }
    return m;
  }

  static List<(String, double)> _top(Map<String, double> m, int n) =>
      (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(n).map((e) => (e.key, e.value)).toList();

  /// Raconte l'année de [who] (ou de toute la maison si null).
  factory VjodYear.of(List<YearPlay> all, {required int year, String? who}) {
    final everyone = _byPerson(all);
    final plays = [for (final p in all) if (who == null || p.who == who) p]..sort((a, b) => a.at.compareTo(b.at));
    if (plays.isEmpty) return VjodYear(year: year, who: who, people: _top(everyone, 20));

    final series = <String, double>{};
    final films = <String, double>{};
    final episodeNames = <String>{};
    final filmNames = <String>{};
    final months = List<double>.filled(12, 0);
    final weekdays = List<double>.filled(7, 0);
    final hours = List<double>.filled(24, 0);
    final days = <DateTime, double>{};
    // (jour, série) → épisodes différents vus ce jour-là.
    final binges = <(DateTime, String), Set<String>>{};
    final ids = <String, String>{};
    var total = 0.0;
    for (final p in plays) {
      total += p.hours;
      months[p.at.month - 1] += p.hours;
      weekdays[p.at.weekday - 1] += p.hours;
      hours[p.at.hour] += p.hours;
      final d = DateTime(p.at.year, p.at.month, p.at.day);
      days[d] = (days[d] ?? 0) + p.hours;
      if (p.name.isEmpty) continue;
      if (p.isEpisode) {
        final s = WatchMonth.seriesOf(p.name);
        series[s] = (series[s] ?? 0) + p.hours;
        if (p.itemId.isNotEmpty) ids[s] = p.itemId;
        episodeNames.add(p.name);
        // Une lecture de moins de 10 minutes ne compte pas comme un épisode vu.
        if (p.hours >= 1 / 6) (binges[(d, s)] ??= <String>{}).add(p.name);
      } else if (p.isMovie) {
        films[p.name] = (films[p.name] ?? 0) + p.hours;
        if (p.itemId.isNotEmpty) ids[p.name] = p.itemId;
        filmNames.add(p.name);
      }
    }

    (DateTime, double)? biggest;
    for (final e in days.entries) {
      if (biggest == null || e.value > biggest.$2) biggest = (e.key, e.value);
    }
    (String, int, DateTime)? binge;
    for (final e in binges.entries) {
      final n = e.value.length;
      if (n >= 3 && (binge == null || n > binge.$2)) binge = (e.key.$2, n, e.key.$1);
    }
    final firstPlay = plays.firstWhere((p) => p.name.isNotEmpty, orElse: () => plays.first);
    final firstName = firstPlay.isEpisode ? WatchMonth.seriesOf(firstPlay.name) : firstPlay.name;

    return VjodYear(
      year: year,
      who: who,
      totalHours: total,
      films: filmNames.length,
      episodes: episodeNames.length,
      activeDays: days.length,
      topSeries: _top(series, 5),
      topFilms: _top(films, 5),
      months: months,
      weekdays: weekdays,
      persona: YearPersona.values[_argMax([for (final v in YearPersona.values) _slot(hours, v)])],
      biggestDay: biggest,
      binge: binge,
      first: firstName.isEmpty ? null : firstName,
      people: _top(everyone, 20),
      itemIds: ids,
    );
  }

  static double _slot(List<double> hours, YearPersona v) {
    var s = 0.0;
    for (var h = 0; h < 24; h++) {
      if (YearPersona.ofHour(h) == v) s += hours[h];
    }
    return s;
  }

  /// Une image parlante pour un total d'heures.
  static String compare(double h) {
    if (h >= 48) {
      final d = h / 24;
      return 'soit ${d.toStringAsFixed(d >= 10 ? 0 : 1).replaceAll('.', ',')} jours entiers devant l’écran';
    }
    final f = (h / 2).floor();
    if (f >= 2) return 'de quoi enchaîner $f films de 2 heures';
    return 'un bon début';
  }

  /// Demande à Jellyfin toutes les lectures de [year].
  static Future<(List<YearPlay>?, String)> load({
    required String baseUrl,
    required String token,
    required int year,
    http.Client? client,
  }) async {
    final uri = Uri.parse('$baseUrl/user_usage_stats/submit_custom_query');
    final body = jsonEncode({'CustomQueryString': query(year), 'ReplaceUserId': true});
    final headers = {...WatchMonth.auth(token), 'Content-Type': 'application/json'};
    try {
      final r = await (client?.post(uri, headers: headers, body: body) ?? http.post(uri, headers: headers, body: body))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 404) return (null, 'Le module Playback Reporting n’est pas installé sur Jellyfin.');
      if (r.statusCode == 401 || r.statusCode == 403) return (null, 'Réservé aux administrateurs de Jellyfin.');
      if (r.statusCode != 200) return (null, 'Jellyfin a répondu ${r.statusCode}.');
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final rows = j is Map ? (j['results'] as List? ?? const []) : const [];
      final raw = [for (final x in rows) if (x is List) List<Object?>.from(x)];
      return (await tidyFromServer(raw, baseUrl: baseUrl, token: token, client: client), '');
    } on TimeoutException {
      return (null, 'Jellyfin n’a pas répondu à temps.');
    } catch (e) {
      return (null, 'Lecture impossible : $e');
    }
  }

  /// L'historique du profil connecté, pour tout le monde (pas besoin d'être
  /// administrateur) : chaque film ou épisode vu dans l'année, à la date où
  /// il a été vu en dernier, compté une fois pour sa durée.
  static Future<(List<YearPlay>?, String)> loadMine({
    required String baseUrl,
    required String token,
    required String userId,
    required String who,
    required int year,
    http.Client? client,
  }) async {
    final plays = <YearPlay>[];
    final headers = WatchMonth.auth(token);
    try {
      for (var start = 0; start < 5000; start += 300) {
        final uri = Uri.parse('$baseUrl/Users/$userId/Items').replace(queryParameters: {
          'Recursive': 'true',
          'IncludeItemTypes': 'Movie,Episode',
          'Filters': 'IsPlayed',
          'SortBy': 'DatePlayed',
          'SortOrder': 'Descending',
          'EnableUserData': 'true',
          'EnableImages': 'false',
          'Fields': 'SeriesName',
          'StartIndex': '$start',
          'Limit': '300',
        });
        final r = await (client?.get(uri, headers: headers) ?? http.get(uri, headers: headers))
            .timeout(const Duration(seconds: 30));
        if (r.statusCode == 401 || r.statusCode == 403) return (null, 'Jellyfin refuse l’accès à ton historique.');
        if (r.statusCode != 200) return (null, 'Jellyfin a répondu ${r.statusCode}.');
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final items = j is Map ? (j['Items'] as List? ?? const []) : const [];
        var older = false;
        for (final it in items) {
          if (it is! Map) continue;
          final ud = it['UserData'];
          final at = parseUtc(ud is Map ? ud['LastPlayedDate'] : null);
          if (at == null || at.year < year) {
            older = true;
            break;
          }
          if (at.year > year) continue;
          final ticks = (it['RunTimeTicks'] as num?)?.toDouble() ?? 0;
          final h = ticks / 1e7 / 3600;
          if (h <= 0) continue;
          final type = '${it['Type'] ?? ''}';
          var name = '${it['Name'] ?? ''}'.trim();
          if (type == 'Episode') {
            final series = '${it['SeriesName'] ?? ''}'.trim();
            final se = 's${it['ParentIndexNumber'] ?? 0}e${it['IndexNumber'] ?? 0}';
            if (series.isNotEmpty) name = '$series - $se - $name';
          }
          plays.add(YearPlay(who, type, name, h, at, itemId: '${it['Id'] ?? ''}'));
        }
        if (older || items.length < 300) break;
      }
      return (plays, '');
    } on TimeoutException {
      return (null, 'Jellyfin n’a pas répondu à temps.');
    } catch (e) {
      return (null, 'Lecture impossible : $e');
    }
  }

  /// Pour chaque élément (épisode ou film), celui qui porte les belles
  /// images : la série d'un épisode, le film lui-même.
  static Future<Map<String, String>> artIds({
    required String baseUrl,
    required String token,
    required String userId,
    required Iterable<String> ids,
    http.Client? client,
  }) async {
    final list = ids.where((i) => i.isNotEmpty).toSet().toList();
    final out = {for (final i in list) i: i};
    if (list.isEmpty) return out;
    try {
      final uri = Uri.parse('$baseUrl/Users/$userId/Items').replace(queryParameters: {
        'Ids': list.join(','),
        'Fields': 'SeriesId',
        'EnableImages': 'false',
      });
      final headers = WatchMonth.auth(token);
      final r = await (client?.get(uri, headers: headers) ?? http.get(uri, headers: headers))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return out;
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      for (final it in (j is Map ? (j['Items'] as List? ?? const []) : const [])) {
        if (it is! Map) continue;
        final id = '${it['Id'] ?? ''}';
        final series = '${it['SeriesId'] ?? ''}';
        if (id.isNotEmpty && series.isNotEmpty) out[id] = series;
      }
    } catch (_) {}
    return out;
  }

  /// Le premier générique trouvé parmi [ids] (dans l'ordre), ou null.
  static Future<(String, String)?> themeSong({
    required String baseUrl,
    required String token,
    required String userId,
    required List<(String, String)> ids,
    http.Client? client,
  }) async {
    final headers = WatchMonth.auth(token);
    for (final (title, id) in ids) {
      if (id.isEmpty) continue;
      try {
        final uri = Uri.parse('$baseUrl/Items/$id/ThemeSongs')
            .replace(queryParameters: {'UserId': userId, 'InheritFromParent': 'true'});
        final r = await (client?.get(uri, headers: headers) ?? http.get(uri, headers: headers))
            .timeout(const Duration(seconds: 10));
        if (r.statusCode != 200) continue;
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final items = j is Map ? (j['Items'] as List? ?? const []) : const [];
        if (items.isNotEmpty && items.first is Map) {
          final songId = '${(items.first as Map)['Id'] ?? ''}';
          if (songId.isNotEmpty) return (title, songId);
        }
      } catch (_) {}
    }
    return null;
  }
}
