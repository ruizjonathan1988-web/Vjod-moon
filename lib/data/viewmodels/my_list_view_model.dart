// « Ma liste » : en un seul endroit, les favoris du serveur et les titres mis
// de côté chez Seerr parce que le serveur ne les a pas.
import 'dart:async';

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

/// Les sortes de la page, dans son ordre.
enum MyListKind {
  films(['Movie']),
  series(['Series']),
  episodes(['Season', 'Episode']),
  collections(['BoxSet', 'Playlist']),
  people(['Person']),
  music(['MusicArtist', 'MusicAlbum', 'Audio', 'MusicVideo']),
  others(['Book', 'AudioBook', 'Video', 'Photo', 'PhotoAlbum']);

  const MyListKind(this.itemTypes);

  /// Ce que le serveur appelle ainsi.
  final List<String> itemTypes;
}

/// Seerr est réglé, mais ne répond pas, ou a oublié ce profil.
class SeerrSilent implements Exception {
  final bool signedOut;
  const SeerrSilent({this.signedOut = false});

  @override
  String toString() => signedOut ? 'Session Seerr expirée' : 'Seerr ne répond pas';
}

/// Ce qu'est devenu un titre retiré.
enum MyListRemoval {
  done,

  /// Retiré du serveur, mais Seerr, muet, l'a peut-être aussi.
  seerrUnknown,
  failed,
}

/// Un titre de la liste : sur le serveur, chez Seerr, ou les deux.
class MyListEntry {
  final AggregatedItem? server;
  final SeerrDiscoverItem? wished;

  const MyListEntry({this.server, this.wished}) : assert(server != null || wished != null);

  /// Le même titre garde son numéro d'une lecture à l'autre.
  String get id => server != null ? 'serveur ${server!.id}' : 'seerr $seerrType ${wished!.id}';

  /// `movie` ou `tv`, pour Seerr.
  String get seerrType => wished?.mediaType == 'tv' ? 'tv' : 'movie';

  MyListKind get kind {
    final type = server?.type;
    if (type == null) return seerrType == 'tv' ? MyListKind.series : MyListKind.films;
    return MyListKind.values.firstWhere((k) => k.itemTypes.contains(type), orElse: () => MyListKind.others);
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

  /// Seerr prêt à répondre, null quand il n'y en a pas pour ce profil, ou
  /// [SeerrSilent].
  final Future<SeerrRepository?> Function() _seerr;
  final bool Function() _hideAdult;

  /// Si l'âge du titre convient. Faux tant qu'on ne le sait pas.
  final bool Function(String seerrType, int tmdbId) _ageAllows;

  MyListViewModel({
    required MediaServerClient client,
    required UserPreferences prefs,
    required ItemMutationRepository mutations,
    required Future<SeerrRepository?> Function() seerr,
    bool Function()? hideAdult,
    bool Function(String seerrType, int tmdbId)? ageAllows,
  }) : _client = client,
       _prefs = prefs,
       _mutations = mutations,
       _seerr = seerr,
       _hideAdult = hideAdult ?? (() => false),
       _ageAllows = ageAllows ?? ((_, _) => true) {
    final saved = _prefs.get(_sortPref);
    _sort = myListSorts.contains(saved) ? saved : LibrarySortBy.name;
    userDataSync.addListener(_onUserData);
  }

  static final _sortPref = UserPreferences.librarySortBy('ma_liste');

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

  /// La panne vient d'une session expirée : réessayer n'y changera rien.
  bool _signedOut = false;
  bool get signedOut => _wishedFailed && _signedOut;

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

  List<MyListEntry> of(MyListKind kind) => [for (final e in _entries) if (e.kind == kind) e];

  int _ticket = 0;
  bool _reading = false;

  /// La lecture de Seerr en cours.
  Future<void>? _wishedReading;

  /// La page était sous une autre : ce qui a changé depuis arrive sans vider
  /// l'écran. Ce qu'une source ne redonne pas reste affiché, et chacune se
  /// montre dès qu'elle a répondu.
  Future<void> load() async {
    final ticket = ++_ticket;
    _reading = true;
    if (_entries.isEmpty) {
      _loading = true;
      notifyListeners();
    }
    Future<void> shown(Future<void> source) async {
      await source;
      if (ticket == _ticket) _show();
    }

    final wished = _wishedReading = _loadWished(ticket);
    unawaited(wished.whenComplete(() {
      if (identical(_wishedReading, wished)) _wishedReading = null;
    }));
    await Future.wait([shown(_loadServer(ticket)), shown(wished)]);
    if (ticket != _ticket) return;
    _reading = false;
    _loading = false;
    _show();
    if (!_disposed) await _completeWished(ticket);
  }

  /// Ce qui filtre la liste a changé (âge d'un titre enfin connu).
  void refilter() => _show();

  void _show() {
    if (_disposed) return;
    _rebuild();
    notifyListeners();
  }

  Future<void> _loadServer(int ticket) async {
    var failed = false;
    final lists = await Future.wait([
      for (final kind in MyListKind.values)
        _favorites(kind).then<List<AggregatedItem>?>((l) => l).catchError((Object e) {
          vjodLogError('Ma liste : ${kind.name}', e);
          failed = true;
          return null;
        }),
    ]);
    if (ticket != _ticket) return;
    final known = _server;
    _server = [
      for (final (i, list) in lists.indexed)
        // Ce qui n'est pas revenu reste comme avant.
        ...list ?? known.where((k) => MyListKind.values[i].itemTypes.contains(k.type)),
    ];
    _serverFailed = failed;
  }

  Future<List<AggregatedItem>> _favorites(MyListKind kind) async {
    final found = <String, AggregatedItem>{};
    for (var from = 0; ; from += _page) {
      final answer = await _client.itemsApi.getItems(
        sortBy: 'SortName',
        sortOrder: 'Ascending',
        startIndex: from,
        limit: _page,
        recursive: true,
        isFavorite: true,
        includeItemTypes: kind.itemTypes,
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
      if (ticket != _ticket) return;
      if (seerr == null) {
        _wishedFailed = false;
        _wished = const [];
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
      _signedOut = e is SeerrSilent && e.signedOut;
    }
  }

  /// Combien d'affiches arrivent ensemble : chacune à son tour, la page se
  /// redessinait autant de fois.
  static const _batch = 12;

  /// La liste de Seerr ne donne que des noms : l'affiche, l'année et la note se
  /// lisent titre par titre, et arrivent sur la page déjà ouverte.
  Future<void> _completeWished(int ticket) async {
    final bare = [for (final w in _wished) if (w.posterPath == null) w];
    for (var from = 0; from < bare.length; from += _batch) {
      final found = <SeerrDiscoverItem, SeerrDiscoverItem>{};
      try {
        final seerr = await _seerr();
        if (seerr == null || ticket != _ticket || _disposed) return;
        await mapBounded<SeerrDiscoverItem, void>(bare.skip(from).take(_batch).toList(), 4, (item) async {
          if (ticket != _ticket) return;
          try {
            found[item] = await seerr.getDiscoverItem(item.mediaType == 'tv' ? 'tv' : 'movie', item.id);
          } catch (e) {
            // Le titre reste dans la liste, sans affiche.
            vjodLogError('Ma liste : affiche de ${item.id}', e);
          }
        });
      } on SeerrSilent catch (e) {
        vjodLogError('Ma liste : affiches', e);
        return;
      }
      if (ticket != _ticket) return;
      _wished = [for (final w in _wished) _with(w, found[w])];
      _show();
    }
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
        if (!hideAdult || !SeerrDiscoverViewModel.isNsfw(w))
          if (w.mediaType == 'tv' ? 'tv' : 'movie' case final type when _ageAllows(type, w.id)) '$type ${w.id}': w,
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
    // Calculée une fois par titre, pas à chaque comparaison.
    final names = {for (final e in all) e: foldAccents(e.server?.sortName ?? e.title).toLowerCase()};
    int byName(MyListEntry a, MyListEntry b) => names[a]!.compareTo(names[b]!);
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

  /// Le genre du titre chez Seerr, null quand il ne peut pas y être.
  static String? _seerrTypeOf(MyListEntry entry) => entry.server?.tmdbId == null
      ? null
      : switch (entry.kind) {
          MyListKind.films => 'movie',
          MyListKind.series => 'tv',
          _ => null,
        };

  /// Le même titre du serveur, dans la liste de Seerr telle qu'on la connaît.
  SeerrDiscoverItem? _atSeerr(MyListEntry entry) {
    final type = _seerrTypeOf(entry);
    if (type == null) return null;
    for (final w in _wished) {
      if ('${w.id}' == '${entry.server!.tmdbId}' && (w.mediaType == 'tv' ? 'tv' : 'movie') == type) return w;
    }
    return null;
  }

  /// Retire un titre, des deux côtés s'il y est deux fois. Un
  /// refus le ramène à sa place.
  Future<MyListRemoval> remove(MyListEntry entry) async {
    _removed = {..._removed, entry.id};
    _rebuild();
    notifyListeners();
    try {
      // Seerr n'avait pas encore répondu quand l'affiche a été choisie.
      var wished = entry.wished ?? _atSeerr(entry);
      while (wished == null && _wishedReading != null) {
        await _wishedReading;
        wished = _atSeerr(entry);
      }
      if (wished != null) {
        final seerr = await _seerr();
        if (seerr == null) throw StateError('Seerr absent');
        await seerr.removeFromWatchlist(tmdbId: wished.id, mediaType: entry.seerrType);
        final gone = '${wished.mediaType} ${wished.id}';
        _wished = [for (final w in _wished) if ('${w.mediaType} ${w.id}' != gone) w];
      }
      if (entry.server case final server?) {
        await _mutations.setFavorite(server.id, isFavorite: false);
        _server = [for (final s in _server) if (s.id != server.id) s];
      }
      return wished == null && _wishedFailed && _seerrTypeOf(entry) != null
          ? MyListRemoval.seerrUnknown
          : MyListRemoval.done;
    } catch (e) {
      vjodLogError('Ma liste : retirer ${entry.id}', e);
      return MyListRemoval.failed;
    } finally {
      _removed = {..._removed}..remove(entry.id);
      _show();
      // Une lecture partie avant le retrait le ramènerait : elle recommence.
      if (_reading && !_disposed) unawaited(load());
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
    // La lecture en cours va au bout : un retrait peut attendre sa réponse.
    _disposed = true;
    userDataSync.removeListener(_onUserData);
    super.dispose();
  }
}
