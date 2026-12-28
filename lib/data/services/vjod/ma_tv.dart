/// VJOD's own live TV, read straight from IPTV Checker's "Ma TV" on the
/// seedbox: categories (themes and countries), the channels of one category
/// with what is on now and next, the guide a few hours at a time, and the
/// relay address that plays a channel (with failover between sources, one
/// provider connection shared by everyone watching the same channel).
///
/// Jellyfin stays the sign-in and the say on who may watch TV, and hands
/// VJOD Ma TV's address (the "VJOD – TV" collection); the channels themselves
/// no longer wait on Jellyfin's guide import.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import 'channel_search.dart';
import '../../../preference/seerr_preferences.dart';
import '../../../util/platform_detection.dart';
import 'jellyfin_vjod_config.dart';
import 'ma_tv_alerts.dart';
import 'ma_tv_ceiling.dart';
import 'ma_tv_health.dart';
import 'vjod_snapshots.dart';
import 'ma_tv_sports.dart';
import '../sport/match_stats.dart';
import 'tv_sources.dart';
import '../../../util/vjod_log.dart';
import '../../../util/vjod_timings.dart';
import '../../../util/vjod_light.dart';

class MaTvCategory {
  final String id;
  final String label;

  /// all, replay, theme, country, or (local) fav / recent.
  final String kind;
  final int count;

  const MaTvCategory({required this.id, required this.label, required this.kind, required this.count});

  factory MaTvCategory.fromJson(Map<String, dynamic> j) => MaTvCategory(
    id: j['id']?.toString() ?? '',
    label: j['label']?.toString() ?? '',
    kind: j['kind']?.toString() ?? '',
    count: (j['n'] as num?)?.toInt() ?? 0,
  );
}

class MaTvProgram {
  final String title;
  final DateTime start;
  final DateTime end;
  final String subtitle;
  final String description;
  final String image;
  final String category;
  final String episode;

  const MaTvProgram({
    required this.title,
    required this.start,
    required this.end,
    this.subtitle = '',
    this.description = '',
    this.image = '',
    this.category = '',
    this.episode = '',
  });

  static MaTvProgram? fromJson(Object? json) {
    if (json is! Map) return null;
    final s = (json['s'] as num?)?.toInt();
    final e = (json['e'] as num?)?.toInt();
    if (s == null || e == null) return null;
    return MaTvProgram(
      title: json['t']?.toString() ?? '',
      start: DateTime.fromMillisecondsSinceEpoch(s * 1000),
      end: DateTime.fromMillisecondsSinceEpoch(e * 1000),
      subtitle: json['st']?.toString() ?? '',
      description: json['d']?.toString() ?? '',
      image: json['i']?.toString() ?? '',
      category: json['c']?.toString() ?? '',
      episode: json['ep']?.toString() ?? '',
    );
  }

  bool isOnAt(DateTime t) => !t.isBefore(start) && t.isBefore(end);

  /// 0..1 of the programme gone by at [t].
  double progressAt(DateTime t) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (t.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }

  int get minutes => end.difference(start).inMinutes;
}

class MaTvChannel {
  final String id;
  final int number;
  final String name;
  final String logo;
  final String theme;
  final String country;
  final String quality;

  /// Days of replay the best provider keeps, 0 when none.
  final int replayDays;
  final MaTvProgram? now;
  final MaTvProgram? next;

  const MaTvChannel({
    required this.id,
    required this.number,
    required this.name,
    this.logo = '',
    this.theme = '',
    this.country = '',
    this.quality = '',
    this.replayDays = 0,
    this.now,
    this.next,
  });

  factory MaTvChannel.fromJson(Map<String, dynamic> j) => MaTvChannel(
    id: j['id']?.toString() ?? '',
    number: (j['num'] as num?)?.toInt() ?? 0,
    name: j['name']?.toString() ?? '',
    logo: j['logo']?.toString() ?? '',
    theme: j['theme']?.toString() ?? '',
    country: j['cc']?.toString() ?? '',
    quality: j['q']?.toString() ?? '',
    replayDays: (j['arc'] as num?)?.toInt() ?? 0,
    now: MaTvProgram.fromJson(j['now']),
    next: MaTvProgram.fromJson(j['next']),
  );

  /// The programme on at [t] among the two known, rolling over to the next
  /// one once the current has ended.
  MaTvProgram? programAt(DateTime t) {
    if (now != null && now!.isOnAt(t)) return now;
    if (next != null && next!.isOnAt(t)) return next;
    return null;
  }

  MaTvProgram? programAfter(DateTime t) {
    final cur = programAt(t);
    if (cur == now) return next;
    return null;
  }
}

/// The seedbox's buffer of a channel: from when it goes back.
class MaTvShift {
  final DateTime? from;
  final bool available;
  final int maxMinutes;

  const MaTvShift({this.from, this.available = true, this.maxMinutes = 30});

  static MaTvShift fromJson(Object? json) {
    if (json is! Map || json['off'] == true) return const MaTvShift(available: false);
    final f = json['from'];
    return MaTvShift(
      from: f is num ? DateTime.fromMillisecondsSinceEpoch((f * 1000).round()) : null,
      maxMinutes: json['max_min'] is num ? (json['max_min'] as num).round() : 30,
    );
  }

  /// The delay to use when [wanted] is asked for at [now]: no further back
  /// than the buffer goes (a few seconds of margin), never below zero.
  Duration clamp(Duration wanted, DateTime now) {
    final start = from;
    if (start == null) return Duration.zero;
    final most = now.difference(start) - const Duration(seconds: 3);
    if (most <= Duration.zero) return Duration.zero;
    return wanted > most ? most : (wanted < Duration.zero ? Duration.zero : wanted);
  }

  /// Whether the buffer holds [at].
  bool holds(DateTime at) => from != null && !at.isBefore(from!);
}

/// Reads Ma TV. Every call fails quietly (null) so the screens can offer the
/// Jellyfin guide when the seedbox can't be reached.
class MaTvClient {
  MaTvClient({http.Client? httpClient, TvSourcesServer? server})
    : _http = httpClient,
      _fixed = server;

  final http.Client? _http;
  final TvSourcesServer? _fixed;

  static const _timeout = Duration(seconds: 8);
  static const _listTimeout = Duration(seconds: 30);
  static final Map<String, ({DateTime at, List<MaTvChannel> chans})> _chanCache = {};
  static ({DateTime at, List<MaTvCategory> cats})? _catCache;

  TvSourcesServer? get server => _fixed ?? TvSourcesClient().server;
  bool get isConfigured => server != null;

  /// The Jellyfin user, so source choices stay per profile.
  String? get user {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<SessionRepository>()) return null;
    return getIt<SessionRepository>().activeUserId;
  }

  TvSourcesClient sourcesClient() => TvSourcesClient(server: server, user: user, caps: MaTvDevice.capsSync);

  Future<Object?> _get(
    String path, [
    Map<String, String> query = const {},
    Duration timeout = _timeout,
  ]) async {
    final s = server;
    if (s == null) return null;
    try {
      final uri = s.endpoint(path, query);
      final r = await VjodTimings.time('Ma TV', (_http?.get(uri) ?? http.get(uri)).timeout(timeout), what: path);
      if (MaTvHealth.isAnswer(r.statusCode)) {
        _health?.answered();
      } else {
        _health?.failed(isThere);
      }
      if (r.statusCode != 200) return null;
      return jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      return null;
    } catch (_) {
      _health?.failed(isThere);
      return null;
    }
  }

  /// L'état de Ma TV ne suit que les vraies demandes, pas un client d'essai.
  MaTvHealth? get _health => _http == null && _fixed == null ? MaTvHealth.instance : null;

  /// VJOD 5.87 : Ma TV est-elle là ? La plus petite demande qu'elle connaisse ;
  /// même un refus prouve qu'elle tourne.
  Future<bool> isThere() async {
    final s = server;
    if (s == null) return true;
    final uri = s.endpoint('/tv/api/support');
    final r = await (_http?.get(uri) ?? http.get(uri)).timeout(_timeout);
    return MaTvHealth.isAnswer(r.statusCode);
  }

  /// Sports (Ma TV 3.55): the day's matches of [kinds] (all when empty),
  /// [teams] first; [channel] keeps only the matches shown on that channel.
  /// Null when Ma TV can't be read or is too old to know the route.
  Future<MaTvSports?> sports({
    List<String> kinds = const [],
    List<String> teams = const [],
    String? channel,
    int limit = 80,
  }) async {
    final json = await _get('/tv/api/sports', {
      if (kinds.isNotEmpty) 'sports': kinds.join(','),
      if (teams.isNotEmpty) 'teams': teams.take(30).join('|'),
      if (channel != null) 'chan': channel,
      'limit': '$limit',
    });
    if (json is! Map) return null;
    return MaTvSports.fromJson(Map<String, dynamic>.from(json));
  }

  /// VJOD 5.80 : corners, cartons, buts d'un match en direct (Ma TV 3.135).
  /// Null quand Ma TV ne répond pas ou ne connaît pas encore cette demande.
  Future<MatchStats?> matchStats(String matchId) async {
    final json = await _get('/tv/api/sports/match', {'id': matchId});
    return json is Map ? MatchStats.fromJson(Map<String, dynamic>.from(json)) : null;
  }

  /// What Ma TV wants the administrator to know (failed night, account about
  /// to expire, channel with no working source). Null when it can't be read.
  /// VJOD 5.9: what Radarr and Sonarr are downloading right now, read live
  /// by Ma TV. Null when Ma TV can't be read or is too old to know it.
  Future<List<MaTvDownload>?> downloads() async {
    final json = await _get('/tv/api/downloads');
    return json == null ? null : parseMaTvDownloads(json);
  }

  Future<List<MaTvAlert>?> alerts() async {
    final json = await _get('/tv/api/alerts');
    return json == null ? null : parseMaTvAlerts(json);
  }

  Future<List<MaTvCategory>?> categories({bool fresh = false}) async {
    final c = _catCache;
    if (!fresh && c != null && DateTime.now().difference(c.at) < const Duration(minutes: 5)) {
      return c.cats;
    }
    final json = await _get('/tv/api/cats');
    if (json is! Map || json['cats'] is! List) return c?.cats;
    final cats = _catsOf(json);
    _catCache = (at: DateTime.now(), cats: cats);
    unawaited(VjodSnapshots.write(_snapKey('cats'), json));
    return cats;
  }

  static List<MaTvCategory> _catsOf(Map<dynamic, dynamic> json) => [
    for (final x in json['cats'] as List)
      if (x is Map) MaTvCategory.fromJson(Map<String, dynamic>.from(x)),
  ];

  String _snapKey(String what) => '${server?.url ?? ''}|${user ?? ''}|$what';

  /// The categories last seen, at once (this session, else saved on the
  /// device); null when there are none yet. [categories] brings them up to
  /// date.
  Future<List<MaTvCategory>?> categoriesSaved() async {
    final c = _catCache;
    if (c != null) return c.cats;
    final j = await VjodSnapshots.read(_snapKey('cats'));
    return j is Map && j['cats'] is List ? _catsOf(j) : null;
  }

  /// The channels of [category] last seen, at once; what was on then is
  /// dropped once it has ended.
  Future<List<MaTvChannel>?> channelsSaved(String category) async {
    final c = _chanCache[category];
    if (c != null) return c.chans;
    final j = await VjodSnapshots.read(_snapKey('chans:$category'));
    if (j is! Map || j['chans'] is! List) return null;
    final now = DateTime.now();
    return [
      for (final x in j['chans'] as List)
        if (x is Map) _fresh(MaTvChannel.fromJson(Map<String, dynamic>.from(x)), now),
    ];
  }

  static MaTvChannel _fresh(MaTvChannel c, DateTime now) {
    final n = c.now;
    if (n == null || n.end.isAfter(now)) return c;
    final next = c.next;
    return MaTvChannel(
      id: c.id,
      number: c.number,
      name: c.name,
      logo: c.logo,
      theme: c.theme,
      country: c.country,
      quality: c.quality,
      replayDays: c.replayDays,
      now: next != null && next.start.isBefore(now) && next.end.isAfter(now) ? next : null,
    );
  }

  /// The channels of [category] (`all`, `t:Sport`, `c:FR`…), with now/next.
  /// Kept a minute so zapping back and forth costs nothing.
  Future<List<MaTvChannel>?> channels(String category, {bool fresh = false}) async {
    final c = _chanCache[category];
    if (!fresh && c != null && DateTime.now().difference(c.at) < const Duration(minutes: 1)) {
      return c.chans;
    }
    // A long list (all channels, with what is on now) can take a while on a
    // busy seedbox: waited on longer than the small calls.
    final json = await _get('/tv/api/chans', {'cat': category}, _listTimeout);
    if (json is! Map || json['chans'] is! List) return c?.chans;
    final chans = [
      for (final x in json['chans'] as List)
        if (x is Map) MaTvChannel.fromJson(Map<String, dynamic>.from(x)),
    ];
    _chanCache[category] = (at: DateTime.now(), chans: chans);
    // VJOD 5.14: the whole lineup (12 000 channels with what's on) isn't
    // kept on a small device: written out in one go on the main thread, and
    // held a second time in memory, it froze the SFR box in search (700 MB).
    if (!(category == 'all' && VjodLight.on)) {
      unawaited(VjodSnapshots.write(_snapKey('chans:$category'), json));
    }
    return chans;
  }

  /// Every known channel, for number entry.
  Future<List<MaTvChannel>?> allChannels() => channels('all');

  /// Some channels by id, in that order (favourites, recents): asks only for
  /// them rather than the whole lineup.
  Future<List<MaTvChannel>?> channelsByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final json = await _get('/tv/api/chans', {'ids': ids.take(300).join(',')}, _listTimeout);
    if (json is! Map || json['chans'] is! List) return null;
    return [
      for (final x in json['chans'] as List)
        if (x is Map) MaTvChannel.fromJson(Map<String, dynamic>.from(x)),
    ];
  }

  /// Programmes of up to 100 channels between [from] and [to].
  Future<Map<String, List<MaTvProgram>>?> programs(List<String> ids, DateTime from, DateTime to) async {
    if (ids.isEmpty) return const {};
    final json = await _get('/tv/api/epg', {
      'ids': ids.take(100).join(','),
      'from': '${from.millisecondsSinceEpoch ~/ 1000}',
      'to': '${to.millisecondsSinceEpoch ~/ 1000}',
    });
    if (json is! Map || json['progs'] is! Map) return null;
    final out = <String, List<MaTvProgram>>{};
    (json['progs'] as Map).forEach((k, v) {
      out[k.toString()] = [
        if (v is List)
          for (final p in v)
            if (MaTvProgram.fromJson(p) case final MaTvProgram prog) prog,
      ];
    });
    return out;
  }

  Map<String, String> get _who => {
    if (user != null && user!.isNotEmpty) 'u': user!,
    if (MaTvDevice.capsSync.isNotEmpty) 'caps': MaTvDevice.capsSync,
  };

  /// The relay address playing [channel] live.
  Uri? liveUri(MaTvChannel channel) => server?.endpoint('/tv/play/${channel.id}.ts', _who);

  /// The channel from [at] onwards, out of the seedbox's buffer of the last
  /// minutes; it catches up with live as it plays.
  Uri? shiftUri(MaTvChannel channel, DateTime at) => server?.endpoint('/tv/shift/${channel.id}.ts', {
    ..._who,
    'at': '${at.millisecondsSinceEpoch ~/ 1000}',
  });

  /// How far back the seedbox's buffer of [channel] goes. Null when it can't
  /// be read; [MaTvShift.available] false when the seedbox keeps none.
  Future<MaTvShift?> shiftInfo(MaTvChannel channel) async {
    final json = await _get('/tv/api/shift', {'id': channel.id});
    return json == null ? null : MaTvShift.fromJson(json);
  }

  /// La chaîne est en pause : Ma TV continue de garder la suite (Ma TV 3.141 ;
  /// une version plus ancienne répond comme à [shiftInfo], sans rien garder).
  /// [start] : une nouvelle pause commence.
  Future<void> holdShift(MaTvChannel channel, {bool start = false}) =>
      // Le même appareil que pour l'image : Ma TV reste sur la même connexion.
      _get('/tv/api/shift', {..._who, 'id': channel.id, 'hold': start ? 'start' : '1'});

  /// Chaîne quittée : Ma TV rend tout de suite la connexion gardée pour la pause.
  Future<void> releaseShift(MaTvChannel channel) =>
      _get('/tv/api/shift', {..._who, 'id': channel.id, 'hold': '0'});

  /// A past programme (or the current one from its start), when the provider
  /// keeps it.
  Uri? replayUri(MaTvChannel channel, MaTvProgram program) {
    // Two minutes ahead: guides and recordings are rarely to the minute
    // (VJOD 4.32; the bar moves through the recording).
    final minutes = program.end.difference(program.start).inMinutes + 7;
    return server?.endpoint('/tv/replay/${channel.id}.ts', {
      'start': '${program.start.millisecondsSinceEpoch ~/ 1000 - 120}',
      'dur': '${minutes.clamp(5, 600)}',
      if (MaTvDevice.capsSync.isNotEmpty) 'caps': MaTvDevice.capsSync,
    });
  }

  /// Download speed from the seedbox to this device, in kb/s.
  Future<int?> measureKbps({int kb = 2048}) async {
    final s = server;
    if (s == null) return null;
    try {
      final uri = s.endpoint('/tv/api/speed', {'kb': '$kb'});
      final watch = Stopwatch()..start();
      final r = await (_http?.get(uri) ?? http.get(uri)).timeout(const Duration(seconds: 20));
      watch.stop();
      if (r.statusCode != 200 || r.bodyBytes.length < 64 * 1024) return null;
      final ms = watch.elapsedMilliseconds.clamp(1, 1 << 30);
      return (r.bodyBytes.length * 8 / ms).round();
    } catch (_) {
      return null;
    }
  }

  static void forgetCache() {
    _chanCache.clear();
    _catCache = null;
  }
}

/// What this device can play and what its connection carries, told to the
/// relay so it opens a source that fits: H.264 first on a box that can't
/// decode HEVC, no 4K on a 1080p screen or a thin connection.
class MaTvDevice {
  static const _channel = MethodChannel('vjod/matv');
  static bool? _hevc;
  static int? _kbps;
  static DateTime? _measuredAt;

  /// The choices the viewer cycles through, with their label.
  static const qualities = [
    ('auto', 'Auto'),
    ('2160', '4K'),
    ('1080', '1080p'),
    ('720', '720p'),
    ('480', 'SD (économie)'),
  ];

  static String get quality {
    final getIt = GetIt.instance;
    return getIt.isRegistered<SeerrPreferences>() ? getIt<SeerrPreferences>().maTvQuality : 'auto';
  }

  static String get qualityLabel =>
      labelFor(quality, learnedCap: quality == 'auto' && _learnedBelow(_screenHeight, MaTvCeiling.learned()));

  /// Le libellé du choix de qualité ; en « Auto », dit quand l'appareil a
  /// appris que la 4K y saccadait.
  static String labelFor(String quality, {bool learnedCap = false}) {
    if (quality == 'auto' && learnedCap) return 'Auto (1080p : la 4K saccadait sur cet appareil)';
    return qualities.firstWhere((q) => q.$1 == quality, orElse: () => qualities.first).$2;
  }

  static Future<void> nextQuality() async {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<SeerrPreferences>()) return;
    final i = qualities.indexWhere((q) => q.$1 == quality);
    final next = qualities[(i + 1) % qualities.length].$1;
    await getIt<SeerrPreferences>().setMaTvQuality(next);
    // Choisir soi-même la 4K efface ce que l'appareil avait appris.
    if (next == '2160') await MaTvCeiling.forget();
  }

  /// The tallest picture worth sending: the viewer's ceiling, else the
  /// screen's, lowered to what this device learned it plays smoothly.
  static int get maxHeight => heightFor(quality, _screenHeight, MaTvCeiling.learned());

  /// Un choix manuel gagne toujours ; en « Auto », min(écran, plafond appris).
  static int heightFor(String quality, int screen, int? learned) {
    final q = int.tryParse(quality);
    if (q != null) return q;
    return _learnedBelow(screen, learned) ? learned! : screen;
  }

  static bool _learnedBelow(int screen, int? learned) => learned != null && learned < screen;

  static int get _screenHeight {
    try {
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final size = view.physicalSize;
      final short = size.width < size.height ? size.width : size.height;
      if (short >= 2000) return 2160;
      if (short >= 1000) return 1080;
      return 720;
    } catch (_) {
      return 1080;
    }
  }

  /// The connection measured to the seedbox, kb/s (null until measured).
  static int? get kbps => _kbps;

  /// After repeated stalls the usable rate is lower than measured.
  static int? _measuredKbps;
  static DateTime? _loweredAt;

  /// How long a stutter keeps the ceiling down. On a match night it's the IPTV
  /// servers that choke, not the connection: without this the ceiling only
  /// went down, stutter after stutter, until everything played in 720p.
  static const lowerFor = Duration(minutes: 15);

  static void lowerTo(int kbps, {DateTime? now}) {
    if (kbps <= 0) return;
    final t = now ?? DateTime.now();
    final cur = bandwidth(now: t);
    if (cur == null || kbps < cur) {
      _measuredKbps ??= _kbps;
      _kbps = kbps;
      _loweredAt = t;
    }
  }

  /// The ceiling sent to Ma TV: lowered after a stutter, back to what was
  /// measured [lowerFor] later.
  static int? bandwidth({DateTime? now}) {
    final at = _loweredAt;
    if (at != null && (now ?? DateTime.now()).difference(at) >= lowerFor) {
      _kbps = _measuredKbps;
      _loweredAt = null;
      _measuredKbps = null;
    }
    return _kbps;
  }

  /// For tests.
  static void resetForTest({int? kbps}) {
    _kbps = kbps;
    _measuredKbps = null;
    _loweredAt = null;
  }

  static String get capsSync {
    final codecs = (_hevc ?? true) ? 'h264,hevc' : 'h264';
    final bw = bandwidth();
    return '$codecs;maxh=$maxHeight${bw == null ? '' : ';bw=$bw'}';
  }

  static Future<String> caps() async {
    if (_hevc == null) {
      // A browser rarely decodes HEVC: Ma TV then hands H.264 files first.
      var hevc = !PlatformDetection.isWeb;
      if (PlatformDetection.isAndroid) {
        try {
          hevc = await _channel.invokeMethod<bool>('hasHevcDecoder') ?? true;
        } catch (_) {
          hevc = true;
        }
      }
      _hevc = hevc;
    }
    return capsSync;
  }

  /// Times a 2 MB download from the seedbox, again after 15 minutes (the Fold
  /// moves between home Wi-Fi and 4G).
  static Future<void> measure(MaTvClient client, {bool force = false}) async {
    final at = _measuredAt;
    if (!force && at != null && DateTime.now().difference(at) < const Duration(minutes: 15)) return;
    final k = await client.measureKbps();
    if (k != null) {
      _kbps = k;
      _measuredAt = DateTime.now();
      _measuredKbps = null;
      _loweredAt = null;
    }
  }
}

/// Whether this Jellyfin profile may watch live TV (the server's "Allow Live
/// TV access"). Remembered per profile for the session; an unreachable server keeps the
/// last answer rather than locking the family out.
class MaTvAccess {
  static final _allowed = <String, bool>{};

  static Future<bool> allowed() async {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<MediaServerClient>()) return true;
    final client = getIt<MediaServerClient>();
    final profile = '${client.baseUrl}|${client.userId}';
    final known = _allowed[profile];
    if (known != null) return known;
    try {
      final user = await client.usersApi.getCurrentUser().timeout(const Duration(seconds: 6));
      final policy = user.policy;
      return _allowed[profile] = policy == null || policy.enableLiveTvAccess || policy.isAdministrator;
    } catch (e) {
      vjodLogError('Ma TV : droit du profil', e);
      return true;
    }
  }
}

/// Makes sure Ma TV's address is known, reading it from Jellyfin's "VJOD – TV"
/// collection when it isn't yet.
Future<bool> ensureMaTvConfigured() async {
  if (MaTvClient().isConfigured) return true;
  try {
    await syncVjodConfigFromServer();
  } catch (e) {
    vjodLogError('Ma TV : lecture des réglages Jellyfin', e);
  }
  return MaTvClient().isConfigured;
}

/// Favourites, recents and the last channel, per profile.
class MaTvMemory {
  static SeerrPreferences? get _prefs {
    final getIt = GetIt.instance;
    return getIt.isRegistered<SeerrPreferences>() ? getIt<SeerrPreferences>() : null;
  }

  static List<String> get favorites => _prefs?.maTvFavorites ?? const [];
  static bool isFavorite(String id) => favorites.contains(id);

  static Future<bool> toggleFavorite(String id) async {
    final p = _prefs;
    if (p == null) return false;
    final list = [...p.maTvFavorites];
    final now = !list.remove(id);
    if (now) list.add(id);
    await p.setMaTvFavorites(list);
    return now;
  }

  static List<String> get recent => _prefs?.maTvRecent ?? const [];
  static String get lastChannel => _prefs?.maTvLastChannel ?? '';
  static String get lastCategory => _prefs?.maTvLastCategory ?? '';

  static Future<void> watched(String id, String category) async {
    final p = _prefs;
    if (p == null) return;
    final list = [id, ...p.maTvRecent.where((x) => x != id)];
    await p.setMaTvRecent(list);
    await p.setMaTvLastChannel(id);
    // Rechercher, Sports and Enregistrements aren't lists to come back to.
    if (category.isNotEmpty && !const {'search', 'sports', 'rec'}.contains(category)) {
      await p.setMaTvLastCategory(category);
    }
  }
}


/// The channels a search finds (the home search, VJOD 4.15): those whose
/// name or number match first, then those airing a matching programme now or
/// next. At most [limit]; nothing for a single letter.
List<MaTvChannel> searchChannelHits(List<MaTvChannel> all, String query, {int limit = 12}) {
  final q = normalizeChannelQuery(query);
  if (q.isEmpty || (q.length < 2 && int.tryParse(q) == null)) return const [];
  final byName = <MaTvChannel>[];
  final byShow = <MaTvChannel>[];
  // VJOD 5.13: the query is worked out once, not once per channel, and each
  // name only once (channelMatchesQuery did both again for every channel).
  for (final c in all) {
    if (normalizeChannelQuery(c.name).contains(q) || '${c.number}' == q) {
      byName.add(c);
    } else if (q.length >= 3 &&
        [?c.now?.title, ?c.next?.title].any((t) => normalizeChannelQuery(t).contains(q))) {
      byShow.add(c);
    }
  }
  // An exact name (« TF1 ») or number (« 1 ») first.
  int exact(MaTvChannel c) =>
      normalizeChannelQuery(c.name) == q || '${c.number}' == q ? 0 : 1;
  byName.sort((a, b) {
    final e = exact(a) - exact(b);
    return e != 0 ? e : a.number.compareTo(b.number);
  });
  return [...byName, ...byShow].take(limit).toList();
}

/// VJOD 5.9: one title (a series: one season) in Radarr's or Sonarr's queue.
class MaTvDownload {
  const MaTvDownload({
    required this.isTv,
    this.tmdbId,
    this.tvdbId,
    this.season,
    required this.progress,
    this.eta,
    this.stalled = false,
    this.blocked,
    this.stored = false,
  });

  final bool isTv;
  final int? tmdbId;
  final int? tvdbId;
  final int? season;

  /// From 0 to 1.
  final double progress;
  final DateTime? eta;
  final bool stalled;

  /// Pourquoi Radarr ou Sonarr refuse de ranger ce qui est téléchargé.
  final String? blocked;

  /// Ce que la file contient est déjà dans la bibliothèque. Pour une série,
  /// d'autres épisodes demandés peuvent encore manquer.
  final bool stored;
}

List<MaTvDownload> parseMaTvDownloads(Object? json) {
  final items = json is Map ? json['items'] : null;
  if (items is! List) return const [];
  return [
    for (final i in items)
      if (i is Map && (i['tmdb'] is num || i['tvdb'] is num))
        MaTvDownload(
          isTv: i['type'] == 'tv',
          tmdbId: (i['tmdb'] as num?)?.toInt(),
          tvdbId: (i['tvdb'] as num?)?.toInt(),
          season: (i['season'] as num?)?.toInt(),
          progress: ((i['progress'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0),
          eta: DateTime.tryParse('${i['eta'] ?? ''}')?.toLocal(),
          stalled: i['stalled'] == true,
          blocked: switch (i['blocked']) {
            final String why when why.trim().isNotEmpty => why.trim(),
            _ => null,
          },
          stored: i['stored'] == true,
        ),
  ];
}
