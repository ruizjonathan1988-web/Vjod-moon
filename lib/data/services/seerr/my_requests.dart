import '../vjod/ma_tv.dart';
import 'seerr_api_models.dart';

/// Where one of the viewer's requests stands, in the order the My Requests
/// row lists them: what can be watched first, then what is on its way.
enum MyRequestState { ready, downloading, approved, pending, failed, declined }

/// One card of the My Requests row.
class MyRequestEntry {
  final SeerrRequest request;
  final MyRequestState state;

  /// Share of the download done, from 0 to 1, while [state] is downloading.
  final double? progress;

  /// VJOD 5.9: when the download should end, and whether it is stuck, as
  /// Radarr or Sonarr say it live (through Ma TV).
  final DateTime? eta;
  final bool stalled;

  /// Téléchargé, mais Radarr ou Sonarr refuse de le ranger : la raison.
  final String? blocked;

  /// Les épisodes de la file sont rangés, sans qu'on sache si tous ceux
  /// demandés sont là : la file ne dit rien de ceux qu'elle n'a pas.
  final bool episodesIn;

  const MyRequestEntry({
    required this.request,
    required this.state,
    this.progress,
    this.eta,
    this.stalled = false,
    this.blocked,
    this.episodesIn = false,
  });

  SeerrMedia get media => request.media!;

  MyRequestEntry withState(MyRequestState state) =>
      MyRequestEntry(request: request, state: state);

  /// One card per title, however many requests it took.
  String get key => '${request.type}:${media.tmdbId ?? media.id}';

  /// What a "ready" announcement remembers, so each request is announced
  /// once.
  String get readyKey => 'req:${request.id}';
}

/// How long a request that came through stays in the row: long enough to
/// notice it, short enough that the row keeps meaning "what's new".
const myRequestsReadyWindow = Duration(days: 14);

/// How long a refused or failed request stays, so the viewer learns of it.
const myRequestsDeclinedWindow = Duration(days: 7);

/// Reads [request]'s state from the request and its media together: Seerr
/// marks a request completed before the library has scanned the file, and
/// keeps a request approved while Radarr or Sonarr is downloading it.
MyRequestState requestState(SeerrRequest request) {
  if (request.status == SeerrRequest.statusDeclined) {
    return MyRequestState.declined;
  }
  if (request.status == SeerrRequest.statusFailed) {
    return MyRequestState.failed;
  }
  final media = request.media;
  final mediaStatus = request.is4k ? media?.status4k : media?.status;
  final downloads = request.is4k ? media?.downloadStatus4k : media?.downloadStatus;
  if (downloads != null && downloads.isNotEmpty) {
    return MyRequestState.downloading;
  }
  if (mediaStatus == SeerrMediaStatus.available) return MyRequestState.ready;
  // A series request for some seasons leaves the series partly available
  // once those seasons are in, which is all that was asked.
  if (mediaStatus == SeerrMediaStatus.partiallyAvailable &&
      request.status == SeerrRequest.statusCompleted) {
    return MyRequestState.ready;
  }
  if (request.status == SeerrRequest.statusPending) {
    return MyRequestState.pending;
  }
  return MyRequestState.approved;
}

/// Share of [items] already downloaded, or null when nothing reports a size.
///
/// Sonarr lists a season pack once per episode with the same download id and
/// the whole pack's size, so each download id counts once.
double? downloadProgress(List<SeerrDownloadingItem>? items) {
  if (items == null || items.isEmpty) return null;
  final seen = <String>{};
  var size = 0;
  var left = 0;
  for (final item in items) {
    final itemSize = item.size;
    if (itemSize == null || itemSize <= 0) continue;
    // Same rule as SeerrDownloadSummary.fromItems so the « Mes demandes »
    // badge and the card show the same percentage: skip a release held back
    // by a delay profile (no download id — Sonarr lists it once per episode
    // with the full size, which would wildly inflate the total), and count
    // each download once.
    final id = item.downloadId;
    if (id == null || id.isEmpty || !seen.add(id)) continue;
    size += itemSize;
    left += (item.sizeLeft ?? 0).clamp(0, itemSize);
  }
  if (size <= 0) return null;
  return ((size - left) / size).clamp(0.0, 1.0);
}

DateTime? _parse(String? value) =>
    value == null ? null : DateTime.tryParse(value);

/// When [request] last moved: the library add for what came through,
/// otherwise the request's own last change.
DateTime? _lastChange(SeerrRequest request, MyRequestState state) {
  final media = request.media;
  if (state == MyRequestState.ready) {
    final added = _parse(media?.mediaAddedAt);
    if (added != null) return added;
  }
  return _parse(request.updatedAt) ?? _parse(request.createdAt);
}

/// The viewer's requests as the row shows them: one card per title, what can
/// be watched first, then what is downloading, approved, awaiting approval,
/// and lastly what went wrong. Old successes and old refusals drop off.
List<MyRequestEntry> myRequestEntries(
  List<SeerrRequest> requests, {
  required DateTime now,
  int limit = 20,
}) {
  final byKey = <String, (MyRequestEntry, DateTime?)>{};
  for (final request in requests) {
    if (request.media == null) continue;
    final state = requestState(request);
    final changed = _lastChange(request, state);
    final window = switch (state) {
      MyRequestState.ready => myRequestsReadyWindow,
      MyRequestState.declined || MyRequestState.failed =>
        myRequestsDeclinedWindow,
      _ => null,
    };
    if (window != null &&
        (changed == null || now.difference(changed) > window)) {
      continue;
    }
    final media = request.media!;
    final entry = MyRequestEntry(
      request: request,
      state: state,
      progress: state == MyRequestState.downloading
          ? downloadProgress(
              request.is4k ? media.downloadStatus4k : media.downloadStatus,
            )
          : null,
    );
    final existing = byKey[entry.key];
    // Two requests for one title, such as two seasons: the one further
    // along speaks for both.
    if (existing == null || state.index < existing.$1.state.index) {
      byKey[entry.key] = (entry, changed);
    }
  }

  final sorted = byKey.values.toList()
    ..sort((a, b) {
      final byState = a.$1.state.index.compareTo(b.$1.state.index);
      if (byState != 0) return byState;
      final at = a.$2;
      final bt = b.$2;
      if (at == null && bt == null) return 0;
      if (at == null || bt == null) return at == null ? 1 : -1;
      return bt.compareTo(at);
    });
  return [for (final (entry, _) in sorted.take(limit)) entry];
}

/// Ready requests not announced yet. The first time ever, when nothing has
/// been [announced], nothing is new: the viewer saw those already.
List<MyRequestEntry> newlyReady(
  List<MyRequestEntry> entries,
  List<String>? announced,
) {
  if (announced == null) return const [];
  final known = announced.toSet();
  return [
    for (final entry in entries)
      if (entry.state == MyRequestState.ready && !known.contains(entry.readyKey))
        entry,
  ];
}

/// Titles still shown as approved or awaiting approval that the library
/// already holds, as the [MyRequestEntry.key]s worth asking the server about.
List<MyRequestEntry> libraryCandidates(List<MyRequestEntry> entries) => [
  for (final entry in entries)
    if (_mayBeInLibrary(entry)) entry,
];

/// Un film téléchargé en entier peut être rangé et rester dans la file de
/// Radarr : la bibliothèque a le dernier mot. Pas une série, que la
/// bibliothèque peut avoir sans la saison demandée, ni un film demandé en 4K,
/// qu'elle peut avoir en moins bien.
bool _mayBeInLibrary(MyRequestEntry e) => switch (e.state) {
  MyRequestState.approved || MyRequestState.pending => true,
  MyRequestState.downloading =>
    e.request.type != 'tv' && !e.request.is4k && (e.progress ?? 0) >= 1,
  _ => false,
};

/// Seerr learns that a request came through only when its own scan runs,
/// and keeps a series request approved until every season is in. A title the
/// library already holds is ready to watch whatever Seerr still says.
///
/// Requests older than [myRequestsReadyWindow] that turn out to be in the
/// library are dropped, since the row is for what is new. Those found here
/// lead the ready ones: Seerr hasn't noticed them yet, so they came last.
List<MyRequestEntry> promoteInLibrary(
  List<MyRequestEntry> entries,
  Set<String> inLibrary, {
  required DateTime now,
}) => _promote(
  entries,
  (e) => _mayBeInLibrary(e) && inLibrary.contains(e.key),
  now,
);

List<MyRequestEntry> _promote(
  List<MyRequestEntry> entries,
  bool Function(MyRequestEntry) arrivedNow,
  DateTime now,
) {
  final promoted = <MyRequestEntry>[];
  final arrived = <MyRequestEntry>[];
  final late = <MyRequestEntry>[];
  for (final entry in entries) {
    if (!arrivedNow(entry)) {
      promoted.add(entry);
      continue;
    }
    final changed =
        _parse(entry.request.updatedAt) ?? _parse(entry.request.createdAt);
    if (changed != null && now.difference(changed) > myRequestsReadyWindow) {
      // Demandé il y a longtemps mais encore suivi comme téléchargement : il
      // vient peut-être d'arriver. Après les autres prêts, sans disparaître.
      if (entry.state == MyRequestState.downloading) {
        late.add(entry.withState(MyRequestState.ready));
      }
      continue;
    }
    arrived.add(entry.withState(MyRequestState.ready));
  }
  return [
    for (final state in MyRequestState.values) ...[
      if (state == MyRequestState.ready) ...arrived,
      for (final entry in promoted)
        if (entry.state == state) entry,
      if (state == MyRequestState.ready) ...late,
    ],
  ];
}

/// VJOD 5.9: the queue Radarr and Sonarr show live (through Ma TV) puts each
/// request where it really is: downloading, how far, until when. Seerr only
/// learns it at its next scan. A series sums the seasons it asked for.
///
/// Un film déjà rangé, que la file garde encore, est prêt.
List<MyRequestEntry> applyLiveDownloads(
  List<MyRequestEntry> entries,
  List<MaTvDownload> downloads, {
  DateTime? now,
}) {
  if (downloads.isEmpty) return entries;
  final stored = <String>{};
  final live = <MyRequestEntry>[];
  for (final e in entries) {
    final mine = switch (e.state) {
      MyRequestState.ready ||
      MyRequestState.failed ||
      MyRequestState.declined => const <MaTvDownload>[],
      _ => _downloadsOf(e, downloads),
    };
    if (mine.isNotEmpty &&
        e.request.type != 'tv' &&
        !e.request.is4k &&
        mine.every((d) => d.stored)) {
      stored.add(e.key);
    }
    live.add(mine.isEmpty ? e : _live(e, mine));
  }
  if (stored.isEmpty) return live;
  return _promote(live, (e) => stored.contains(e.key), now ?? DateTime.now());
}

List<MaTvDownload> _downloadsOf(MyRequestEntry e, List<MaTvDownload> downloads) {
  final tv = e.request.type == 'tv';
  final tmdb = e.media.tmdbId;
  final tvdb = e.media.tvdbId;
  final seasons = {
    for (final s in e.request.seasons ?? const []) s.seasonNumber,
  };
  return [
    for (final d in downloads)
      if (d.isTv == tv &&
          ((tmdb != null && d.tmdbId == tmdb) || (tvdb != null && d.tvdbId == tvdb)) &&
          (!tv || seasons.isEmpty || d.season == null || seasons.contains(d.season)))
        d,
  ];
}

MyRequestEntry _live(MyRequestEntry e, List<MaTvDownload> mine) {
  final progress = mine.map((d) => d.progress).reduce((a, b) => a + b) / mine.length;
  DateTime? eta;
  for (final d in mine) {
    if (d.eta != null && (eta == null || d.eta!.isAfter(eta))) eta = d.eta;
  }
  return MyRequestEntry(
    request: e.request,
    state: MyRequestState.downloading,
    progress: progress,
    eta: eta,
    stalled: mine.any((d) => d.stalled),
    // Tant qu'un épisode arrive encore, la barre avance : rien à signaler.
    blocked: progress < 1
        ? null
        : mine.map((d) => d.blocked).nonNulls.firstOrNull,
    episodesIn: e.request.type == 'tv' && mine.every((d) => d.stored),
  );
}
