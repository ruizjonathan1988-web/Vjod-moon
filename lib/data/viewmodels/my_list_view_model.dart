// « Ma liste » : en un seul endroit, les favoris du serveur et les titres mis
// de côté chez Seerr parce que le serveur ne les a pas.
import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import '../../preference/preference_constants.dart';
import '../../preference/user_preferences.dart';
import '../../util/accent_folding.dart';
import '../../util/vjod_log.dart';
import '../models/aggregated_item.dart';
import '../repositories/item_mutation_repository.dart';
import '../repositories/seerr_repository.dart';
import '../services/seerr/seerr_api_models.dart';
import '../services/user_data_sync.dart';
import '../utils/blocked_ratings.dart';
import '../utils/bounded_concurrency.dart';
import 'seerr_discover_view_model.dart';

/// Un titre de la liste : sur le serveur, chez Seerr, ou les deux.
class MyListEntry {
  final AggregatedItem? server;
  final SeerrDiscoverItem? wished;

  const MyListEntry({this.server, this.wished}) : assert(server != null || wished != null);

  /// Le même titre garde son numéro d'une lecture à l'autre.
  String get id => server != null ? 'serveur ${server!.id}' : 'seerr $seerrType ${wished!.id}';

  /// `movie` ou `tv`, pour Seerr.
  String get seerrType => wished?.mediaType == 'tv' ? 'tv' : 'movie';

  FavoriteTypeFilter get type {
    final kind = server?.type;
    if (kind == null) return seerrType == 'tv' ? FavoriteTypeFilter.series : FavoriteTypeFilter.movie;
    return MyListViewModel.types.firstWhere(
      (t) => t.itemTypes!.contains(kind),
      orElse: () => FavoriteTypeFilter.movie,
    );
  }

  String get title => server?.name ?? wished!.displayTitle;
  double? get note => server?.communityRating ?? wished?.voteAverage;
  int? get year =>
      server?.productionYear ?? int.tryParse((wished?.releaseDate ?? wished?.firstAirDate ?? '').split('-').first);
}

/// Les tris de la page.
const myListSorts = [LibrarySortBy.name, LibrarySortBy.communityRating, LibrarySortBy.premiereDate];

class MyListViewModel extends ChangeNotifier {
  final MediaServerClient _client;
  final UserPreferences _prefs;
  final ItemMutationRepository _mutations;

  /// Seerr, ou null quand il n'y en a pas ou en mode enfant : Seerr ne dit pas
  /// l'âge des titres.
  final Future<SeerrRepository?> Function() _seerr;
  final bool Function() _hideAdult;

  MyListViewModel({
    required MediaServerClient client,
    required UserPreferences prefs,
    required ItemMutationRepository mutations,
    required Future<SeerrRepository?> Function() seerr,
    bool Function()? hideAdult,
  }) : _client = client,
       _prefs = prefs,
       _mutations = mutations,
       _seerr = seerr,
       _hideAdult = hideAdult ?? (() => false) {
    final saved = _prefs.get(_sortPref);
    _sort = myListSorts.contains(saved) ? saved : LibrarySortBy.name;
    userDataSync.addListener(_onUserData);
  }

  static final _sortPref = UserPreferences.librarySortBy('ma_liste');

  static const types = [
    FavoriteTypeFilter.movie,
    FavoriteTypeFilter.series,
    FavoriteTypeFilter.episode,
    FavoriteTypeFilter.collection,
    FavoriteTypeFilter.person,
    FavoriteTypeFilter.musicVideo,
    FavoriteTypeFilter.musicArtist,
    FavoriteTypeFilter.musicAlbum,
    FavoriteTypeFilter.audio,
  ];

  static const _page = 200;
  static const _maxWishPages = 50;
  static const _fields =
      'Type,UserData,CommunityRating,OfficialRating,ProductionYear,PremiereDate,SortName,ImageTags,ProviderIds';

  var _server = const <AggregatedItem>[];
  var _wished = const <SeerrDiscoverItem>[];
  var _removed = const <String>{};

  bool _loading = true;
  bool get loading => _loading;

  /// Le serveur n'a pas tout donné : il manque des favoris.
  bool _serverFailed = false;
  bool get serverFailed => _serverFailed;

  /// Seerr ne répond pas : il manque les titres qui ne sont pas sur le serveur.
  bool _wishedFailed = false;
  bool get wishedFailed => _wishedFailed;

  late LibrarySortBy _sort;
  LibrarySortBy get sort => _sort;

  Future<void> setSort(LibrarySortBy value) async {
    if (value == _sort) return;
    _sort = value;
    _rebuild();
    notifyListeners();
    await _prefs.set(_sortPref, value);
  }

  var _entries = const <MyListEntry>[];
  List<MyListEntry> get entries => _entries;

  List<MyListEntry> of(FavoriteTypeFilter type) => [for (final e in _entries) if (e.type == type) e];

  int _ticket = 0;

  /// La page était sous une autre : ce qui a changé depuis arrive sans vider
  /// l'écran. Ce qu'une source ne redonne pas reste affiché.
  Future<void> load() async {
    final ticket = ++_ticket;
    if (_entries.isEmpty) {
      _loading = true;
      notifyListeners();
    }
    await Future.wait([_loadServer(ticket), _loadWished(ticket)]);
    if (ticket != _ticket) return;
    _loading = false;
    _removed = const {};
    _rebuild();
    notifyListeners();
    await _completeWished(ticket);
  }

  Future<void> _loadServer(int ticket) async {
    var failed = false;
    final lists = await Future.wait([
      for (final type in types)
        _favorites(type).then<List<AggregatedItem>?>((l) => l).catchError((Object e) {
          vjodLogError('Ma liste : ${type.name}', e);
          failed = true;
          return null;
        }),
    ]);
    if (ticket != _ticket) return;
    final known = _server;
    _server = [
      for (final (i, list) in lists.indexed)
        // Ce qui n'est pas revenu reste comme avant.
        ...list ?? known.where((k) => types[i].itemTypes!.contains(k.type)),
    ];
    _serverFailed = failed;
  }

  Future<List<AggregatedItem>> _favorites(FavoriteTypeFilter type) async {
    final found = <String, AggregatedItem>{};
    for (var from = 0; ; from += _page) {
      final answer = await _client.itemsApi.getItems(
        sortBy: 'SortName',
        sortOrder: 'Ascending',
        startIndex: from,
        limit: _page,
        recursive: true,
        isFavorite: true,
        includeItemTypes: type.itemTypes,
        fields: _fields,
      );
      final before = found.length;
      final items = (answer['Items'] as List? ?? const []).cast<Map<String, dynamic>>();
      for (final raw in items) {
        final id = raw['Id']?.toString() ?? '';
        found[id] = AggregatedItem(id: id, serverId: _client.baseUrl, rawData: raw);
      }
      if (items.length < _page || found.length == before) return withoutBlockedItems(found.values.toList());
    }
  }

  Future<void> _loadWished(int ticket) async {
    try {
      final seerr = await _seerr();
      if (seerr != null) await seerr.ensureInitialized();
      if (ticket != _ticket) return;
      if (seerr == null || !seerr.isAvailable) {
        // Réglé sur le serveur, mais pas joignable d'ici : il manque des titres.
        _wishedFailed = seerr?.serverReportsEnabled ?? false;
        if (!_wishedFailed) _wished = const [];
        return;
      }
      final found = <String, SeerrDiscoverItem>{};
      for (var page = 1; page <= _maxWishPages; page++) {
        final answer = await seerr.getWatchlist(page: page);
        for (final item in answer.results) {
          if (item.id <= 0 || item.isBlacklisted) continue;
          found['${item.mediaType} ${item.id}'] = item;
        }
        if (answer.results.isEmpty || page >= answer.totalPages) break;
      }
      if (ticket != _ticket) return;
      // L'affiche déjà lue d'un titre connu reste.
      final known = {for (final w in _wished) if (w.posterPath != null) '${w.mediaType} ${w.id}': w};
      _wished = [for (final MapEntry(:key, :value) in found.entries) _with(value, known[key])];
      _wishedFailed = false;
    } catch (e) {
      if (ticket != _ticket) return;
      vjodLogError('Ma liste : titres pas sur le serveur', e);
      _wishedFailed = true;
    }
  }

  /// La liste de Seerr ne donne que des noms : l'affiche, l'année et la note se
  /// lisent titre par titre, et arrivent sur la page déjà ouverte.
  Future<void> _completeWished(int ticket) async {
    final bare = [for (final w in _wished) if (w.posterPath == null) w];
    if (bare.isEmpty) return;
    final seerr = await _seerr();
    if (seerr == null || ticket != _ticket) return;
    await mapBounded<SeerrDiscoverItem, void>(bare, 4, (item) async {
      if (ticket != _ticket) return;
      try {
        final full = await seerr.getDiscoverItem(item.mediaType == 'tv' ? 'tv' : 'movie', item.id);
        if (ticket != _ticket) return;
        _wished = [for (final w in _wished) identical(w, item) ? _with(item, full) : w];
        _rebuild();
        notifyListeners();
      } catch (e) {
        // Le titre reste dans la liste, sans affiche.
        vjodLogError('Ma liste : affiche de ${item.id}', e);
      }
    });
  }

  static SeerrDiscoverItem _with(SeerrDiscoverItem item, SeerrDiscoverItem? full) => full == null
      ? item
      : SeerrDiscoverItem(
          id: item.id,
          mediaType: item.mediaType,
          title: full.title ?? item.title,
          name: full.name ?? item.name,
          posterPath: full.posterPath ?? item.posterPath,
          backdropPath: full.backdropPath ?? item.backdropPath,
          overview: full.overview ?? item.overview,
          releaseDate: full.releaseDate ?? item.releaseDate,
          firstAirDate: full.firstAirDate ?? item.firstAirDate,
          genreIds: full.genreIds,
          voteAverage: full.voteAverage ?? item.voteAverage,
          voteCount: full.voteCount ?? item.voteCount,
          adult: full.adult || item.adult,
          // L'état vient de la liste, lue à l'instant.
          mediaInfo: item.mediaInfo ?? full.mediaInfo,
        );

  void _rebuild() {
    final hideAdult = _hideAdult();
    final byTmdb = {
      for (final w in _wished)
        if (!hideAdult || !SeerrDiscoverViewModel.isNsfw(w)) '${w.mediaType == 'tv' ? 'tv' : 'movie'} ${w.id}': w,
    };
    final all = <MyListEntry>[
      for (final item in _server)
        MyListEntry(
          server: item,
          // Dans les deux listes : une seule affiche, celle du serveur.
          wished: switch (item.type) {
            'Movie' => byTmdb.remove('movie ${item.tmdbId}'),
            'Series' => byTmdb.remove('tv ${item.tmdbId}'),
            _ => null,
          },
        ),
      for (final w in byTmdb.values) MyListEntry(wished: w),
    ].where((e) => !_removed.contains(e.id)).toList();
    int byName(MyListEntry a, MyListEntry b) => _key(a).compareTo(_key(b));
    all.sort((a, b) {
      final first = switch (_sort) {
        LibrarySortBy.communityRating => (b.note ?? 0).compareTo(a.note ?? 0),
        LibrarySortBy.premiereDate => (b.year ?? 0).compareTo(a.year ?? 0),
        _ => 0,
      };
      return first != 0 ? first : byName(a, b);
    });
    _entries = all;
  }

  static String _key(MyListEntry e) => foldAccents(e.server?.sortName ?? e.title).toLowerCase();

  /// Retire un titre, des deux côtés s'il y est deux fois. Vrai quand c'est
  /// fait ; sinon il revient à sa place.
  Future<bool> remove(MyListEntry entry) async {
    _removed = {..._removed, entry.id};
    _rebuild();
    notifyListeners();
    try {
      if (entry.wished case final wished?) {
        final seerr = await _seerr();
        if (seerr == null) throw StateError('Seerr absent');
        await seerr.removeFromWatchlist(tmdbId: wished.id, mediaType: entry.seerrType);
        _wished = [for (final w in _wished) if (w.id != wished.id || w.mediaType != wished.mediaType) w];
      }
      if (entry.server case final server?) {
        await _mutations.setFavorite(server.id, isFavorite: false);
        _server = [for (final s in _server) if (s.id != server.id) s];
      }
      return true;
    } catch (e) {
      vjodLogError('Ma liste : retirer ${entry.id}', e);
      return false;
    } finally {
      _removed = {..._removed}..remove(entry.id);
      _rebuild();
      if (!_disposed) notifyListeners();
    }
  }

  /// Un favori retiré ailleurs (sa fiche, un autre appareil) s'en va d'ici.
  void _onUserData() {
    final patched = userDataSync.applyAll(_server);
    if (identical(patched, _server)) return;
    _server = [
      for (final (i, item) in patched.indexed)
        if (identical(item, _server[i]) || item.isFavorite) item,
    ];
    _rebuild();
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _ticket++;
    userDataSync.removeListener(_onUserData);
    super.dispose();
  }
}
