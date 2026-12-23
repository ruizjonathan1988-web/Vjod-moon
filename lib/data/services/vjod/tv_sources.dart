/// "Ma TV" of IPTV Checker, the seedbox app that feeds Jellyfin's live TV: each
/// channel of its lineup (fixed numbers, TF1 = 1…) is backed by several
/// provider streams, and its relay can switch between them while playing.
///
/// VJOD reads the sources of the channel on screen and asks the relay for
/// another one; the stream already playing changes source on the spot, so the
/// player never has to retune. The address and key come from the Jellyfin
/// collection "VJOD – TV" IPTV Checker writes, or from a code pasted by hand.
library;

import 'dart:async';
import 'dart:convert';

import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;

import '../../../preference/seerr_preferences.dart';
import '../../../util/vjod_log.dart';

/// Where IPTV Checker's "Ma TV" answers, and the key its TV routes expect.
class TvSourcesServer {
  final String url;
  final String key;

  const TvSourcesServer({required this.url, required this.key});

  static TvSourcesServer? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = _cleanUrl(json['url']?.toString());
    final key = json['key']?.toString().trim() ?? '';
    if (url == null || key.isEmpty) return null;
    return TvSourcesServer(url: url, key: key);
  }

  /// A code copied from IPTV Checker by hand: `https://host/path#key`.
  static TvSourcesServer? fromCode(String code) {
    final text = code.trim();
    final hash = text.lastIndexOf('#');
    if (hash <= 0) return null;
    return fromJson({'url': text.substring(0, hash), 'key': text.substring(hash + 1)});
  }

  Map<String, dynamic> toJson() => {'url': url, 'key': key};

  Uri endpoint(String path, [Map<String, String> query = const {}]) {
    final base = Uri.parse('$url$path');
    return base.replace(queryParameters: {...query, 'k': key});
  }

  static String? _cleanUrl(String? raw) {
    var url = (raw ?? '').trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return null;
    if (!uri.isScheme('http') && !uri.isScheme('https')) return null;
    return url;
  }
}

/// The server carried by a Jellyfin collection's overview (marker
/// `VJOD-TV:` followed by base64 JSON), or null.
TvSourcesServer? tvServerFromOverview(String? overview) {
  final match = RegExp(r'VJOD-TV:([A-Za-z0-9_\-+/=]+)').firstMatch(overview ?? '');
  if (match == null) return null;
  try {
    final raw = match.group(1)!.replaceAll('+', '-').replaceAll('/', '_');
    final json = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(raw))));
    return TvSourcesServer.fromJson(json);
  } catch (_) {
    return null;
  }
}

/// One provider stream behind a channel, as the relay ranks it.
class TvSource {
  final String key;
  final int rank;
  final String provider;
  final String streamName;
  final String quality;
  final int? height;
  final double? fps;
  final int? kbps;
  final int? openMs;
  final String? codec;
  final bool? ok;
  final int? testedAt;
  final bool chosen;
  final bool sticky;
  final bool playing;
  final int busy;

  /// Fluidity measured over 15 s by the nightly test, 0-100.
  final int? fluidity;

  /// What real viewing gave: minutes watched and provider cuts in them.
  final double? liveMinutes;
  final int? liveCuts;

  /// When the first full picture arrived in the test, ms (a slow one makes a
  /// slow zap), and where the server is.
  final int? keyMs;
  final String where;

  /// The real server behind the stream, and whether a better source already
  /// goes through it (it would fall with it, so the panel files it away).
  final String server;
  final bool duplicate;

  /// Its account is full because of connections outside Ma TV (someone's
  /// TiviMate on a shared account): opening it would be refused, or cut them.
  final bool takenElsewhere;

  const TvSource({
    required this.key,
    required this.rank,
    required this.provider,
    required this.streamName,
    required this.quality,
    this.height,
    this.fps,
    this.kbps,
    this.openMs,
    this.codec,
    this.ok,
    this.testedAt,
    this.chosen = false,
    this.sticky = false,
    this.playing = false,
    this.busy = 0,
    this.fluidity,
    this.liveMinutes,
    this.liveCuts,
    this.keyMs,
    this.where = '',
    this.server = '',
    this.duplicate = false,
    this.takenElsewhere = false,
  });

  factory TvSource.fromJson(Map<String, dynamic> j) => TvSource(
    key: j['k']?.toString() ?? '',
    rank: (j['n'] as num?)?.toInt() ?? 0,
    provider: j['provider']?.toString() ?? '',
    streamName: j['name']?.toString() ?? '',
    quality: j['quality']?.toString() ?? '',
    height: (j['h'] as num?)?.toInt(),
    fps: (j['fps'] as num?)?.toDouble(),
    kbps: (j['kbps'] as num?)?.toInt(),
    openMs: (j['ms'] as num?)?.toInt(),
    codec: j['codec']?.toString(),
    ok: j['ok'] is bool ? j['ok'] as bool : null,
    testedAt: (j['tested'] as num?)?.toInt(),
    chosen: j['pref'] == true,
    sticky: j['sticky'] == true,
    playing: j['playing'] == true,
    busy: (j['busy'] as num?)?.toInt() ?? 0,
    fluidity: (j['flu'] as num?)?.toInt(),
    liveMinutes: (j['live_min'] as num?)?.toDouble(),
    liveCuts: (j['live_cuts'] as num?)?.toInt(),
    keyMs: (j['key_ms'] as num?)?.toInt(),
    where: j['where']?.toString() ?? '',
    server: j['server']?.toString() ?? '',
    duplicate: j['dup'] == true,
    takenElsewhere: j['taken'] == true,
  );

  /// "1080p", or the quality the provider announces when never measured.
  String get resolutionLabel {
    final h = height;
    if (h != null && h > 0) {
      if (h >= 2000) return '4K';
      return '${h}p';
    }
    return quality == 'ND' ? '' : quality;
  }

  /// "1080p · 50 i/s · 6,2 Mb/s · 0,8 s", the measured facts that set the rank.
  String details({bool french = true}) {
    final parts = <String>[];
    final res = resolutionLabel;
    if (res.isNotEmpty) parts.add(res);
    final f = fps;
    if (f != null && f > 0) parts.add('${f.round()} ${french ? 'i/s' : 'fps'}');
    final b = kbps;
    if (b != null && b > 0) parts.add('${_decimal(b / 1000, french)} Mb/s');
    final ms = openMs;
    if (ms != null && ms > 0) parts.add('${_decimal(ms / 1000, french)} s');
    final key = keyMs;
    if (key != null && key > 0) parts.add(french ? 'image nette ${_decimal(key / 1000, french)} s' : 'picture ${_decimal(key / 1000, french)} s');
    final flu = fluidity;
    if (flu != null) parts.add(french ? 'fluidité $flu' : 'smoothness $flu');
    final lm = liveMinutes;
    if (lm != null && lm >= 2) {
      final cuts = liveCuts ?? 0;
      parts.add(french
          ? (cuts == 0 ? 'sans coupure en vrai' : '$cuts coupure${cuts > 1 ? 's' : ''} en ${lm.round()} min')
          : (cuts == 0 ? 'no cuts so far' : '$cuts cuts in ${lm.round()} min'));
    }
    return parts.join(' · ');
  }

  static String _decimal(double v, bool french) {
    final s = v.toStringAsFixed(1);
    return french ? s.replaceAll('.', ',') : s;
  }
}

/// A lineup channel and its sources, best first (or the chosen one first).
class TvChannelSources {
  final String id;
  final int number;
  final String name;
  final List<TvSource> sources;

  const TvChannelSources({
    required this.id,
    required this.number,
    required this.name,
    required this.sources,
  });

  factory TvChannelSources.fromJson(Map<String, dynamic> j) => TvChannelSources(
    id: j['id']?.toString() ?? '',
    number: (j['num'] as num?)?.toInt() ?? 0,
    name: j['name']?.toString() ?? '',
    sources: [
      for (final s in (j['sources'] as List? ?? const []))
        if (s is Map) TvSource.fromJson(Map<String, dynamic>.from(s)),
    ],
  );

  /// The source feeding the stream now, else the one a tune would open.
  TvSource? get current {
    for (final s in sources) {
      if (s.playing) return s;
    }
    return sources.isEmpty ? null : sources.first;
  }

  bool get hasChoice => sources.any((s) => s.chosen);
}

/// The digits of a Jellyfin channel number ("1", "01", "1.0" -> 1).
int? lineupNumber(String? channelNumber) {
  final raw = (channelNumber ?? '').trim();
  if (raw.isEmpty) return null;
  final whole = raw.split(RegExp(r'[.,]')).first.replaceAll(RegExp(r'[^0-9]'), '');
  return int.tryParse(whole);
}

/// Talks to "Ma TV". Every call fails quietly (null) so the player keeps
/// working when the seedbox is unreachable or the channel isn't one of its own.
class TvSourcesClient {
  final http.Client? _http;
  final TvSourcesServer? _fixed;

  /// The Jellyfin user, so a source chosen by one profile stays theirs.
  final String? user;

  /// What this device decodes (`h264,hevc`), so sources it can't play go last.
  final String? caps;

  TvSourcesClient({http.Client? httpClient, TvSourcesServer? server, this.user, this.caps})
    : _http = httpClient,
      _fixed = server;

  Map<String, String> get _who => {
    if (user != null && user!.isNotEmpty) 'u': user!,
    if (caps != null && caps!.isNotEmpty) 'caps': caps!,
  };

  static const _timeout = Duration(seconds: 6);

  TvSourcesServer? get server {
    if (_fixed != null) return _fixed;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<SeerrPreferences>()) return null;
    final prefs = getIt<SeerrPreferences>();
    final base = sharedTvServer(prefs);
    if (base == null) return null;
    // The profile's own key once Ma TV gave one (Ma TV 3.60), else the
    // shared one as before.
    final own = personalTvKey(prefs, base.url);
    return own == null ? base : TvSourcesServer(url: base.url, key: own);
  }

  bool get isConfigured => server != null;

  Future<TvChannelSources?> channel(int number) async {
    final s = server;
    if (s == null) return null;
    try {
      final uri = s.endpoint('/tv/api/channel', {'num': '$number', ..._who});
      final r = await (_http?.get(uri) ?? http.get(uri)).timeout(_timeout);
      if (r.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(r.bodyBytes));
      return json is Map ? TvChannelSources.fromJson(Map<String, dynamic>.from(json)) : null;
    } catch (_) {
      return null;
    }
  }

  /// Picks [sourceKey] for the channel (null goes back to automatic). A
  /// [sticky] choice stays until changed; otherwise it lasts a few hours.
  Future<TvChannelSources?> prefer(
    String channelId,
    String? sourceKey, {
    bool sticky = false,
  }) async {
    final s = server;
    if (s == null) return null;
    try {
      final uri = s.endpoint('/tv/api/prefer');
      final body = jsonEncode({
        'id': channelId,
        'src': sourceKey ?? '',
        'sticky': sticky,
        if (user != null && user!.isNotEmpty) 'user': user,
        if (caps != null && caps!.isNotEmpty) 'caps': caps,
      });
      const headers = {'Content-Type': 'application/json'};
      final r = await (_http?.post(uri, headers: headers, body: body) ??
              http.post(uri, headers: headers, body: body))
          .timeout(_timeout);
      if (r.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(r.bodyBytes));
      return json is Map ? TvChannelSources.fromJson(Map<String, dynamic>.from(json)) : null;
    } catch (_) {
      return null;
    }
  }
}

/// Saves the server read from Jellyfin or pasted by hand. Returns whether it
/// changed.
Future<bool> saveTvSourcesServer(TvSourcesServer server) async {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<SeerrPreferences>()) return false;
  final prefs = getIt<SeerrPreferences>();
  final json = jsonEncode(server.toJson());
  if (prefs.vjodTvSourcesJson == json) return false;
  await prefs.setVjodTvSourcesJson(json);
  return true;
}

/// The Ma TV address and key every profile reads from Jellyfin (or pasted by
/// hand). With Ma TV 3.60 and personal keys on, that key only lets a profile
/// ask for its own ([enrollMaTv]).
TvSourcesServer? sharedTvServer(SeerrPreferences prefs) {
  final raw = prefs.vjodTvSourcesJson;
  if (raw.isEmpty) return null;
  try {
    return TvSourcesServer.fromJson(jsonDecode(raw));
  } catch (_) {
    return null;
  }
}

/// This profile's own key for Ma TV at [url], or null.
String? personalTvKey(SeerrPreferences prefs, String url) {
  final raw = prefs.vjodTvPersonalJson;
  if (raw.isEmpty) return null;
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['url'] != url) return null;
    final k = j['key']?.toString() ?? '';
    return k.isEmpty ? null : k;
  } catch (_) {
    return null;
  }
}

/// Whether the admin cut this profile off from Ma TV (Ma TV said so).
bool maTvAccessCut() {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<SeerrPreferences>()) return false;
  try {
    final j = jsonDecode(getIt<SeerrPreferences>().vjodTvPersonalJson);
    return j is Map && j['cut'] == true;
  } catch (_) {
    return false;
  }
}

/// When each profile last asked, so switching profile asks at once.
final _enrolledAt = <String, DateTime>{};

/// Asks Ma TV for this profile's own key, showing the profile's Jellyfin
/// token, which Ma TV has Jellyfin check. Kept for the profile; asked again
/// at most every 30 minutes so a new key (or a cut) set by the admin is
/// picked up. An older Ma TV without personal keys answers 404: the shared
/// key stays in use, as before. Returns whether the key in use changed.
Future<bool> enrollMaTv({required String? token, http.Client? client, bool force = false}) async {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<SeerrPreferences>() || token == null || token.isEmpty) return false;
  final now = DateTime.now();
  final prefs = getIt<SeerrPreferences>();
  final profile = prefs.profileId;
  final last = _enrolledAt[profile];
  if (!force && last != null && now.difference(last) < const Duration(minutes: 30)) return false;
  final base = sharedTvServer(prefs);
  if (base == null) return false;
  _enrolledAt[profile] = now;
  try {
    final uri = base.endpoint('/tv/api/enroll');
    const headers = {'Content-Type': 'application/json'};
    final body = jsonEncode({'token': token});
    final r = await (client?.post(uri, headers: headers, body: body) ?? http.post(uri, headers: headers, body: body))
        .timeout(const Duration(seconds: 15));
    // The profile changed meanwhile: this answer isn't for the new one.
    if (prefs.profileId != profile) {
      _enrolledAt.remove(profile);
      return false;
    }
    final before = prefs.vjodTvPersonalJson;
    String next;
    if (r.statusCode == 200) {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final key = j is Map ? (j['key']?.toString() ?? '') : '';
      if (key.isEmpty) throw const FormatException('réponse sans clé');
      next = jsonEncode({'url': base.url, 'key': key});
    } else if (r.statusCode == 403) {
      next = jsonEncode({'url': base.url, 'cut': true});
    } else if (r.statusCode == 404) {
      // Ma TV before 3.60: nothing changes.
      return false;
    } else {
      throw StateError('Ma TV a répondu ${r.statusCode}');
    }
    if (next == before) return false;
    await prefs.setVjodTvPersonalJson(next);
    return true;
  } catch (e) {
    vjodLogError('Ma TV : clé du profil', e);
    // A passing failure: asked again at the next chance, not in half an hour.
    _enrolledAt.remove(profile);
    return false;
  }
}

/// VJOD 5.56 (Ma TV 3.126) : SeerrNG et Sportarr passent par Ma TV, qui y
/// ajoute leur vraie clé lue sur la seedbox. La clé Ma TV est dans l'adresse,
/// pour que les images (sans en-tête possible) passent aussi.
String maTvRelayUrl(TvSourcesServer server, String service) =>
    '${server.url}/tv/api/svc/${Uri.encodeComponent(server.key)}/$service';

/// Le relais de [service] par la Ma TV de la maison, ou null sans Ma TV.
({String url, String key})? maTvServiceRelay(String service) {
  try {
    final s = TvSourcesClient().server;
    if (s == null) return null;
    return (url: maTvRelayUrl(s, service), key: s.key);
  } catch (_) {
    return null;
  }
}
