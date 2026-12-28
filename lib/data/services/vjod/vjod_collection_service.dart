import '../../repositories/seerr_repository.dart';
import '../seerr/seerr_api_models.dart';
import 'vjod_collections.dart';

/// Reads a VJOD collection from Seerr: one page of its discover search, or a
/// row's worth with what the library holds put first.
abstract final class VjodCollectionService {
  /// One page of [collection]'s search, or null when its keyword is unknown
  /// to TMDB.
  static Future<SeerrDiscoverPage?> fetchPage(
    SeerrRepository repo,
    VjodCollection collection, {
    int page = 1,
  }) {
    // Home draws a dozen of these at once and again at every refresh: the
    // same page is asked of Seerr once per half hour.
    final key = '${collection.id}#$page';
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _lifetime) {
      return hit.page;
    }
    final future = _fetchPage(repo, collection, page: page);
    _cache[key] = (at: DateTime.now(), page: future);
    future.then<void>((value) {
      if (value == null) _cache.remove(key);
    }, onError: (Object _) => _cache.remove(key));
    return future;
  }

  /// VJOD 5.14: a collection's page in « Voir tout ». Past its last page
  /// (Séries Disney+ stopped near 50 titles: only those with 100 votes or
  /// more), the same search goes on without the vote threshold, so the whole
  /// catalogue follows, the best known first. Titles already shown are left
  /// to the caller to skip. Without [relax] it stops there: the viewer chose
  /// how many votes a title needs.
  static Future<SeerrDiscoverPage?> fetchBrowsePage(
    SeerrRepository repo,
    VjodCollection collection, {
    int page = 1,
    bool relax = true,
  }) async {
    final rest = relax ? relaxedCollection(collection) : null;
    if (rest == null) return fetchPage(repo, collection, page: page);
    final first = await fetchPage(repo, collection, page: 1);
    final strictPages = first == null ? 0 : (first.results.isEmpty ? 0 : first.totalPages);
    if (page <= strictPages) {
      final strict = page == 1 ? first : await fetchPage(repo, collection, page: page);
      if (strict == null) return null;
      final restFirst = await fetchPage(repo, rest, page: 1);
      return SeerrDiscoverPage(
        results: strict.results,
        page: page,
        totalPages: strictPages + (restFirst?.totalPages ?? 0),
        totalResults: strict.totalResults + (restFirst?.totalResults ?? 0),
      );
    }
    final more = await fetchPage(repo, rest, page: page - strictPages);
    if (more == null) return null;
    return SeerrDiscoverPage(
      results: more.results,
      page: page,
      totalPages: strictPages + more.totalPages,
      totalResults: more.totalResults,
    );
  }

  /// [collection] narrowed by what the viewer picked under « Trier et
  /// filtrer », or null when the two rule each other out (French only, among
  /// the Korean series). What isn't picked stays as the collection has it.
  ///
  /// TMDB can't ask for « any of these genres, and that one »: a collection
  /// made of any of several genres only sends the picked ones, and the caller
  /// keeps the titles of the collection ([anyOfGenres]).
  static VjodCollection? narrowed(
    VjodCollection collection, {
    String? sortBy,
    Set<int> genreIds = const {},
    String? language,
    String? status,
    int? voteAverageGte,
    int? voteCountGte,
    int? runtimeGte,
    int? runtimeLte,
    String? dateGte,
    String? dateLte,
  }) {
    final choices = <Object?>[
      sortBy, ([...genreIds]..sort()).join(','), language, status,
      voteAverageGte, voteCountGte, runtimeGte, runtimeLte, dateGte, dateLte,
    ];
    if (choices.every((c) => c == null || c == '')) return collection;
    final q = collection.query;
    if (language != null && q.language != null && language != q.language) {
      return null;
    }
    if (status != null &&
        q.status != null &&
        !status.split('|').contains(q.status)) {
      return null;
    }
    T? later<T extends Comparable<Object>>(T? a, T? b) =>
        a == null || (b != null && b.compareTo(a) > 0) ? b : a;
    T? sooner<T extends Comparable<Object>>(T? a, T? b) =>
        a == null || (b != null && b.compareTo(a) < 0) ? b : a;
    // Sorted by title or date, the whole catalogue comes in one go rather than
    // the well known titles first. By rating, titles with a handful of votes
    // would lead: they still come after.
    final votes = q.voteCountGte;
    final wholeCatalogue =
        sortBy != null &&
        !sortBy.startsWith('vote_average') &&
        (votes ?? 0) > relaxedVoteCount;
    return VjodCollection(
      id: '${collection.id}~choix:${choices.map((c) => c ?? '').join(';')}',
      family: collection.family,
      titleFr: collection.titleFr,
      titleEn: collection.titleEn,
      query: VjodQuery(
        mediaType: q.mediaType,
        genre: genreIds.isEmpty
            ? q.genre
            : {
                if (q.genre != null && anyOfGenres(collection).isEmpty)
                  ...q.genre!.split(','),
                for (final id in genreIds) '$id',
              }.join(','),
        keyword: q.keyword,
        studio: q.studio,
        network: q.network,
        language: language ?? q.language,
        voteAverageGte: later<num>(
          q.voteAverageGte,
          voteAverageGte,
        )?.toDouble(),
        voteCountGte:
            voteCountGte ?? (wholeCatalogue ? relaxedVoteCount : votes),
        runtimeGte: later<num>(q.runtimeGte, runtimeGte)?.toInt(),
        runtimeLte: sooner<num>(q.runtimeLte, runtimeLte)?.toInt(),
        dateGte: later<String>(q.dateGte, dateGte),
        dateLte: sooner<String>(q.dateLte, dateLte),
        status: q.status ?? status,
        sortBy: sortBy ?? q.sortBy,
      ),
    );
  }

  /// The genres of which [collection] takes any one, empty when it asks for
  /// all of its genres or for none.
  static Set<int> anyOfGenres(VjodCollection collection) => {
    if (collection.query.genre case final genre? when genre.contains('|'))
      for (final id in genre.split('|')) int.parse(id),
  };

  /// [collection] without its threshold on the number of votes (a few still
  /// asked, to leave out empty pages), or null when it has none to drop. A
  /// minimum rating stays: it is what makes « Pépites » what they are.
  static VjodCollection? relaxedCollection(VjodCollection collection) {
    final q = collection.query;
    if ((q.voteCountGte ?? 0) <= relaxedVoteCount) return null;
    return VjodCollection(
      id: '${collection.id}~suite',
      family: collection.family,
      titleFr: collection.titleFr,
      titleEn: collection.titleEn,
      query: VjodQuery(
        mediaType: q.mediaType,
        genre: q.genre,
        keyword: q.keyword,
        studio: q.studio,
        network: q.network,
        language: q.language,
        voteAverageGte: q.voteAverageGte,
        voteCountGte: relaxedVoteCount,
        runtimeGte: q.runtimeGte,
        runtimeLte: q.runtimeLte,
        dateGte: q.dateGte,
        dateLte: q.dateLte,
        status: q.status,
        sortBy: q.sortBy,
      ),
    );
  }

  /// The few votes a title still needs once a collection goes past its
  /// well known ones.
  static const relaxedVoteCount = 5;

  static const _lifetime = Duration(minutes: 30);
  static final Map<String, ({DateTime at, Future<SeerrDiscoverPage?> page})>
  _cache = {};

  /// Forgets what was kept, so the next read asks Seerr again.
  static void clearCache() => _cache.clear();

  static Future<SeerrDiscoverPage?> _fetchPage(
    SeerrRepository repo,
    VjodCollection collection, {
    int page = 1,
  }) async {
    final q = collection.query;
    int? keywordId;
    final keyword = q.keyword;
    if (keyword != null) {
      keywordId = await repo.keywordId(keyword);
      if (keywordId == null) return null;
    }
    if (q.mediaType == 'tv') {
      return repo.discoverTv(
        page: page,
        sortBy: q.sortBy,
        genre: q.genre,
        network: q.network,
        keywords: keywordId,
        language: q.language,
        status: q.status,
        voteAverageGte: q.voteAverageGte,
        voteCountGte: q.voteCountGte,
        withRuntimeGte: q.runtimeGte,
        withRuntimeLte: q.runtimeLte,
        firstAirDateGte: q.dateGte,
        firstAirDateLte: q.dateLte,
      );
    }
    return repo.discoverMovies(
      page: page,
      sortBy: q.sortBy,
      genre: q.genre,
      studio: q.studio,
      keywords: keywordId,
      language: q.language,
      voteAverageGte: q.voteAverageGte,
      voteCountGte: q.voteCountGte,
      withRuntimeGte: q.runtimeGte,
      withRuntimeLte: q.runtimeLte,
      primaryReleaseDateGte: q.dateGte,
      primaryReleaseDateLte: q.dateLte,
    );
  }

  /// A home row of [collection]: its first [pages] pages, each title once,
  /// what the library holds first, then what is on its way, then the rest,
  /// each group in Seerr's own order. [hidden] holds `movie:<id>` keys the
  /// viewer said no to.
  static Future<List<SeerrDiscoverItem>> loadRow(
    SeerrRepository repo,
    VjodCollection collection, {
    int pages = 2,
    Set<String> hidden = const {},
  }) async {
    final fetched = await Future.wait([
      for (var p = 1; p <= pages; p++)
        fetchPage(repo, collection, page: p).catchError((Object _) => null),
    ]);
    final seen = <int>{};
    final items = <SeerrDiscoverItem>[];
    for (final page in fetched) {
      if (page == null) continue;
      for (final item in page.results) {
        if (!seen.add(item.id)) continue;
        if (item.isBlacklisted) continue;
        if (hidden.contains('${collection.query.mediaType}:${item.id}')) {
          continue;
        }
        items.add(item);
      }
    }
    final ordered = availableFirst(items);
    if (collection.readyOnly) {
      return [
        for (final item in ordered)
          if (item.isAvailable) item,
      ];
    }
    return ordered;
  }

  /// Combien de titres de [collection] sont prêts à regarder, parmi ceux que
  /// montrent ses [pages] premières pages : les mêmes que l'Accueil, gardées
  /// une demi-heure. [more] : la collection continue après. Null quand rien
  /// n'a pu être compté.
  static Future<({int ready, bool more})?> readyCount(
    SeerrRepository repo,
    VjodCollection collection, {
    int pages = 2,
  }) async {
    final ready = <int>{};
    var more = false;
    for (var p = 1; p <= pages; p++) {
      final page = await fetchPage(repo, collection, page: p);
      if (page == null) return null;
      for (final item in page.results) {
        if (item.isAvailable && !item.isBlacklisted) ready.add(item.id);
      }
      more = page.totalPages > p;
      if (!more) break;
    }
    return (ready: ready.length, more: more);
  }

  /// Available, then requested or downloading, then the rest. Stable.
  static List<SeerrDiscoverItem> availableFirst(List<SeerrDiscoverItem> items) {
    int rank(SeerrDiscoverItem item) {
      final status = item.mediaInfo?.status;
      if (SeerrMediaStatus.isAvailable(status)) return 0;
      if (status == SeerrMediaStatus.pending ||
          status == SeerrMediaStatus.processing) {
        return 1;
      }
      return 2;
    }

    final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
    indexed.sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }
}
