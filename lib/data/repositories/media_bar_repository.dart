import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:server_core/server_core.dart';

import '../../preference/user_preferences.dart';
import '../models/media_bar_slide_item.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/current_app_localizations.dart';
import '../models/media_bar_state.dart';
import '../services/tonight/tonight_models.dart';
import '../services/tonight/tonight_service.dart';
import '../services/library_scope_service.dart';
import '../utils/blocked_ratings.dart';

class MediaBarRepository {

  final MediaServerClient _client;
  final UserPreferences _prefs;
  final _random = math.Random();

  static const _fields =
      'Type,Genres,OfficialRating,CommunityRating,CriticRating,'
      'RunTimeTicks,ProductionYear,ImageTags,BackdropImageTags,'
      'Overview,ProviderIds';

  MediaBarRepository(this._client, this._prefs);

  Future<MediaBarState> loadItems() async {
    if (!GetIt.instance.isRegistered<MediaBarRepository>() ||
        GetIt.instance<MediaBarRepository>() != this) {
      return const MediaBarDisabled();
    }

    final mediaBarMode = _prefs.get(UserPreferences.mediaBarMode);
    if (!UserPreferences.isMediaBarModeEnabled(mediaBarMode)) {
      return const MediaBarDisabled();
    }

    final contentType = _prefs.get(UserPreferences.mediaBarContentType);

    final maxItems =
        int.tryParse(_prefs.get(UserPreferences.mediaBarItemCount)) ?? 10;

    // Tonight's picks when there are any; the usual draw otherwise.
    if (_prefs.get(UserPreferences.mediaBarSourceType) ==
        UserPreferences.mediaBarSourceTonight) {
      final tonight = await _tonightSlides(maxItems);
      if (tonight.isNotEmpty) return MediaBarReady(tonight);
    }
    // The pickers in settings are open to everyone and the filtering below is
    // plain item queries, so a plugin is not needed to honour the choice.
    final libraryIds = _splitCsv(UserPreferences.mediaBarLibraryIds);
    final collectionIds = _splitCsv(UserPreferences.mediaBarCollectionIds);
    final excludedGenres = _splitCsv(
      UserPreferences.mediaBarExcludedGenres,
    ).toSet();

    final fetchLimit = maxItems + 2;

    final includeTypes = switch (contentType) {
      'movies' => const ['Movie'],
      'tvshows' => const ['Series'],
      _ => const ['Movie', 'Series'],
    };

    final preferredCollectionTypes = switch (contentType) {
      'movies' => const ['movies'],
      'tvshows' => const ['tvshows'],
      _ => const ['tvshows', 'movies'],
    };

    final allParentIds = <String>{};
    final allParentItemTypes = <String, List<String>>{};
    Object? viewsError;

    try {
      final viewsResponse = await _client.userViewsApi.getUserViews().timeout(
        const Duration(seconds: 4),
      );
      final views = (viewsResponse['Items'] as List? ?? [])
          .cast<Map<String, dynamic>>();

      final validLibraryIds = <String>{};
      for (final view in views) {
        final viewId = view['Id']?.toString();
        if (viewId == null ||
            !supportsMediaBarLibrary(view, preferredCollectionTypes)) {
          continue;
        }

        validLibraryIds.add(viewId);

        // A mixed library is left off this map so it keeps the full type list
        final type = _normalizeCollectionType(view['CollectionType']);
        if (type == 'movies') {
          allParentItemTypes[viewId] = const ['Movie'];
        } else if (type == 'tvshows') {
          allParentItemTypes[viewId] = const ['Series'];
        }
      }

      // Filter libraryIds to only include valid movies/tvshows library IDs
      final filteredLibraryIds = libraryIds
          .where((id) => validLibraryIds.contains(id))
          .toList();

      allParentIds.addAll(filteredLibraryIds);
      allParentIds.addAll(collectionIds);

      if (allParentIds.isEmpty) {
        allParentIds.addAll(validLibraryIds);
      }
    } catch (e) {
      viewsError = e;
      // The views lookup failed, so fall back to what the user picked. Those
      // saved ids can name a library access has since been revoked for, so
      // drop what the policy no longer allows before trusting them.
      allParentIds.addAll(
        await GetIt.instance<LibraryScopeService>().retainPermitted(libraryIds),
      );
      allParentIds.addAll(collectionIds);
    }

    // Whether every library that was asked answered.
    var allAnswered = viewsError == null;
    try {
      final allItems = <Map<String, dynamic>>[];

      if (allParentIds.isEmpty) {
        // A server that didn't answer isn't a bar turned off: what was on
        // screen stays, and the next load tries again.
        return viewsError == null
            ? const MediaBarDisabled()
            : MediaBarError(viewsError);
      } else {
        for (final parentId in allParentIds) {
          if (!GetIt.instance.isRegistered<MediaBarRepository>() ||
              GetIt.instance<MediaBarRepository>() != this) {
            return const MediaBarDisabled();
          }
          try {
            final targetTypes = allParentItemTypes[parentId] ?? includeTypes;
            final batch = await _fetchItems(
              targetTypes,
              fetchLimit,
              parentId: parentId,
            );
            allItems.addAll(batch);
          } catch (_) {
            // Keep fetching remaining libraries if one fails
            allAnswered = false;
          }
        }
      }

      var selected = _selectItemsWithBackdrops(
        allItems,
        maxItems,
        excludedGenres,
      );

      if (selected.isEmpty && allParentIds.isNotEmpty) {
        final fallbackItems = <Map<String, dynamic>>[];
        final targetTypes = allParentItemTypes[allParentIds.first] ?? includeTypes;
        fallbackItems.addAll(
          await _fetchItems(
            targetTypes,
            fetchLimit,
            parentId: allParentIds.first,
          ),
        );

        selected = _selectItemsWithBackdrops(
          fallbackItems,
          maxItems,
          excludedGenres,
        );
      }

      if (selected.isEmpty) {
        final firstLibraryItems =
            await _fetchItemsFromFirstSeriesOrMoviesLibrary(
              includeTypes,
              fetchLimit,
              contentType: contentType,
            );
        selected = _selectItemsWithBackdrops(
          firstLibraryItems,
          maxItems,
          excludedGenres,
        );
      }

      if (selected.isEmpty) {
        // Nothing failed: what was drawn isn't for the age allowed here, and
        // Home starts with its rows.
        if (allAnswered && allItems.any(activeParentalFilter.isBlockedRaw)) {
          return const MediaBarDisabled();
        }
        return const MediaBarError('No items with backdrop images found');
      }

      final items = selected.map(_toSlideItem).toList();
      return MediaBarReady(items);
    } catch (e) {
      final firstLibraryItems = await _fetchItemsFromFirstSeriesOrMoviesLibrary(
        includeTypes,
        fetchLimit,
        contentType: contentType,
      );
      final selected = _selectItemsWithBackdrops(
        firstLibraryItems,
        maxItems,
        excludedGenres,
      );
      if (selected.isNotEmpty) {
        final items = selected.map(_toSlideItem).toList();
        return MediaBarReady(items);
      }
      return MediaBarError(e);
    }
  }

  List<Map<String, dynamic>> _selectItemsWithBackdrops(
    List<Map<String, dynamic>> source,
    int maxItems,
    Set<String> excludedGenres,
  ) {
    final filter = activeParentalFilter;
    final withBackdrops =
        source
            .where(
              (item) =>
                  _hasBackdrop(item) &&
                  !_isBoxSet(item) &&
                  !_hasExcludedGenre(item, excludedGenres) &&
                  !filter.isBlockedRaw(item),
            )
            .toList()
          ..shuffle();
    return withBackdrops.take(maxItems).toList();
  }

  List<String> _splitCsv(Preference<String> pref) =>
      _prefs.get(pref).split(',').where((s) => s.isNotEmpty).toList();

  Future<List<Map<String, dynamic>>> _fetchItemsFromFirstSeriesOrMoviesLibrary(
    List<String>? itemTypes,
    int limit, {
    required String contentType,
  }) async {
    try {
      final viewsResponse = await _client.userViewsApi.getUserViews().timeout(
        const Duration(seconds: 4),
      );
      final views = (viewsResponse['Items'] as List? ?? [])
          .cast<Map<String, dynamic>>();
      if (views.isEmpty) {
        return const <Map<String, dynamic>>[];
      }

      final preferredCollectionTypes = switch (contentType) {
        'movies' => const ['movies'],
        'tvshows' => const ['tvshows'],
        _ => const ['tvshows', 'movies'],
      };

      String? libraryId;

      for (final preferredType in preferredCollectionTypes) {
        for (final view in views) {
          final collectionType = _normalizeCollectionType(
            view['CollectionType'],
          );
          if (collectionType != preferredType) {
            continue;
          }
          final id = view['Id']?.toString();
          if (id != null && id.isNotEmpty) {
            libraryId = id;
            break;
          }
        }
        if (libraryId != null) {
          break;
        }
      }

      if (libraryId == null) {
        for (final view in views) {
          if (!supportsMediaBarLibrary(view, const ['movies', 'tvshows'])) {
            continue;
          }
          final id = view['Id']?.toString();
          if (id != null && id.isNotEmpty) {
            libraryId = id;
            break;
          }
        }
      }

      if (libraryId == null) {
        return const <Map<String, dynamic>>[];
      }

      return await _fetchItems(itemTypes, limit, parentId: libraryId);
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  String _normalizeCollectionType(Object? value) {
    return value?.toString().trim().toLowerCase() ?? '';
  }

  /// How many titles each source hands the selector. The random source reads
  /// this many from a random place in the library, and the dated ones read
  /// this many of the newest.
  static const _poolSize = 40;

  Future<List<Map<String, dynamic>>> _fetchItems(
    List<String>? itemTypes,
    int limit, {
    String? parentId,
  }) async {
    if (!GetIt.instance.isRegistered<MediaBarRepository>() ||
        GetIt.instance<MediaBarRepository>() != this) {
      return const <Map<String, dynamic>>[];
    }
    final sourceType = _prefs.get(UserPreferences.mediaBarSourceType);
    if (sourceType == UserPreferences.mediaBarSourceRecentlyAdded ||
        sourceType == UserPreferences.mediaBarSourceRecentlyReleased) {
      return _fetchDatedItems(sourceType, itemTypes, limit, parentId: parentId);
    }
    try {
      // Get the total count for this parent so we can pick a random window.
      // Asking for a single item keeps it cheap.
      final countResponse = await _client.itemsApi
          .getItems(
            includeItemTypes: itemTypes,
            sortBy: 'SortName',
            sortOrder: 'Ascending',
            // A library the user has grouped with others holds those libraries
            // rather than the titles, so only a recursive walk reaches anything.
            // The type filter keeps the walk to movies and series either way.
            recursive: true,
            parentId: parentId,
            limit: 1,
            enableTotalRecordCount: true,
          )
          .timeout(const Duration(seconds: 15));

      final total = countResponse['TotalRecordCount'] as int? ?? 0;

      if (total <= 0) {
        return const <Map<String, dynamic>>[];
      }

      // Fetch a random window with the fields and backdrop tags the selector
      // needs. A small library takes its whole set starting from the first item.
      final windowSize = math.min(total, _poolSize);
      final maxStartIndex = total - windowSize;
      final startIndex = maxStartIndex > 0
          ? _random.nextInt(maxStartIndex + 1)
          : 0;

      final windowResponse = await _client.itemsApi
          .getItems(
            includeItemTypes: itemTypes,
            sortBy: 'SortName',
            sortOrder: 'Ascending',
            recursive: true,
            parentId: parentId,
            startIndex: startIndex,
            limit: windowSize,
            fields: _fields,
            enableTotalRecordCount: false,
            enableImageTypes: 'Backdrop,Logo,Banner',
          )
          .timeout(const Duration(seconds: 15));

      final windowItems = windowResponse['Items'] as List? ?? [];
      final rawItems = windowItems.cast<Map<String, dynamic>>().toList();

      // Shuffle locally to provide a fresh random feel on every launch
      rawItems.shuffle(_random);
      return rawItems;
    } on TimeoutException {
      return _fetchItemsFromFallbackSource(
        itemTypes,
        limit,
        parentId: parentId,
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode ?? 0;
      if (statusCode == 401 || statusCode == 403) {
        return const <Map<String, dynamic>>[];
      }
      if (statusCode != 400 && statusCode < 500) {
        rethrow;
      }

      return _fetchItemsFromFallbackSource(
        itemTypes,
        limit,
        parentId: parentId,
      );
    }
  }

  /// The newest titles a dated source offers, ordered and cut off the same way
  /// the matching home row does, so the two surfaces agree on what recent
  /// means.
  Future<List<Map<String, dynamic>>> _fetchDatedItems(
    String sourceType,
    List<String>? itemTypes,
    int limit, {
    String? parentId,
  }) async {
    try {
      final response =
          sourceType == UserPreferences.mediaBarSourceRecentlyReleased
          ? await _client.itemsApi
                .getRecentlyReleasedItems(
                  includeItemTypes: itemTypes,
                  parentId: parentId,
                  recursive: true,
                  limit: _poolSize,
                  fields: _fields,
                  enableImageTypes: 'Backdrop,Logo,Banner',
                )
                .timeout(const Duration(seconds: 15))
          : await _client.itemsApi
                .getLatestItems(
                  includeItemTypes: itemTypes,
                  parentId: parentId,
                  limit: _poolSize,
                  fields: _fields,
                  enableImageTypes: 'Backdrop,Logo,Banner',
                )
                .timeout(const Duration(seconds: 15));

      final rawItems = response['Items'] as List? ?? [];
      return rawItems.cast<Map<String, dynamic>>();
    } catch (error) {
      final statusCode = error is DioException
          ? (error.response?.statusCode ?? 0)
          : 0;
      if (statusCode == 401 || statusCode == 403) {
        return const <Map<String, dynamic>>[];
      }
      return _fetchItemsFromFallbackSource(itemTypes, limit, parentId: parentId);
    }
  }

  Future<List<Map<String, dynamic>>> _fetchItemsFromFallbackSource(
    List<String>? itemTypes,
    int limit, {
    String? parentId,
  }) async {
    final reducedLimit = limit > 24 ? 24 : limit;

    try {
      final latestResponse = await _client.itemsApi
          .getLatestItems(
            includeItemTypes: itemTypes,
            parentId: parentId,
            limit: reducedLimit,
            fields: _fields,
          )
          .timeout(const Duration(seconds: 15));
      final rawItems = latestResponse['Items'] as List? ?? [];
      return rawItems.cast<Map<String, dynamic>>();
    } catch (_) {}

    try {
      final fallbackResponse = await _client.itemsApi
          .getItems(
            includeItemTypes: itemTypes,
            sortBy: 'SortName',
            sortOrder: 'Ascending',
            recursive: true,
            parentId: parentId,
            limit: reducedLimit,
            fields: _fields,
            enableTotalRecordCount: false,
            enableImageTypes: 'Backdrop,Logo,Banner',
          )
          .timeout(const Duration(seconds: 15));
      final rawItems = fallbackResponse['Items'] as List? ?? [];
      return rawItems.cast<Map<String, dynamic>>();
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  bool _hasBackdrop(Map<String, dynamic> item) {
    final tags = item['BackdropImageTags'] as List?;
    return tags != null && tags.isNotEmpty;
  }

  bool _isBoxSet(Map<String, dynamic> item) {
    return item['Type'] == 'BoxSet';
  }

  bool _hasExcludedGenre(Map<String, dynamic> item, Set<String> excluded) {
    if (excluded.isEmpty) return false;
    final genres = (item['Genres'] as List?)?.cast<String>() ?? [];
    return genres.any((g) => excluded.contains(g));
  }

  /// Items for the setup wizard previews, free of the bar's own rules.
  ///
  /// The bar refuses to run without a movies or series library, and again
  /// without backdrop artwork, and both refusals hold for the whole session
  /// no matter how often it is asked. The previews only need something real
  /// to draw, so this takes the newest items across everything the user can
  /// see and keeps whatever comes back, posters and all.
  Future<List<MediaBarSlideItem>> fetchPreviewItems({int limit = 10}) async {
    try {
      final response = await _client.itemsApi
          .getItems(
            includeItemTypes: const ['Movie', 'Series'],
            sortBy: 'DateCreated',
            sortOrder: 'Descending',
            recursive: true,
            limit: limit,
            fields: _fields,
          )
          .timeout(const Duration(seconds: 15));
      final items = (response['Items'] as List? ?? [])
          .cast<Map<String, dynamic>>();
      return items.map(_toSlideItem).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// What Tonight picks for the evening as the viewer last described it,
  /// best first, limited to what the library can play now. Each slide says
  /// which evening it was picked for.
  Future<List<MediaBarSlideItem>> _tonightSlides(int maxItems) async {
    try {
      final tonight = TonightService.instance;
      final answers = tonight.suggestAnswers();
      final l10n = currentAppLocalizations();
      // The three lookups are independent: asked together, the banner waits
      // for the slowest one instead of the sum of all three.
      final requestable = activeParentalFilter.isActive
          ? Future<MediaBarSlideItem?>.value(null)
          : _tonightRequestable(tonight, answers);
      final resumeSlide = _tonightResume(l10n);
      final view = await tonight
          .load(answers, libraryOnly: true)
          .timeout(const Duration(seconds: 12));
      final ids = <String>[];
      for (final pick in view.result.picks) {
        final id = pick.candidate.libraryItemId;
        if (id != null && !ids.contains(id)) ids.add(id);
        if (ids.length >= maxItems) break;
      }
      if (ids.isEmpty) return const [];
      final response = await _client.itemsApi
          .getItems(ids: ids, fields: _fields)
          .timeout(const Duration(seconds: 15));
      final byId = {
        for (final item in (response['Items'] as List? ?? [])
            .cast<Map<String, dynamic>>())
          item['Id']?.toString(): item,
      };
      final kicker = tonightKicker(l10n, answers);
      final slides = [
        for (final id in ids)
          if (byId[id] case final data?
              when !isRatingBlocked(data['OfficialRating']?.toString()))
            _toSlideItem(data).withTonight(
              kicker: kicker,
              role: MediaBarSlideItem.rolePick,
            ),
      ];
      // One title not here yet, third, to request in a press. Never on a
      // profile with ratings blocked: its rating isn't known here.
      if (slides.isNotEmpty && !activeParentalFilter.isActive) {
        final toRequest = await requestable;
        if (toRequest != null) {
          slides.insert(
            slides.length < 2 ? slides.length : 2,
            toRequest.withTonight(
              kicker: l10n.tonightNotHereYet,
              role: MediaBarSlideItem.roleRequest,
            ),
          );
        }
      }
      // VJOD 5.38 : ce qui a été laissé en cours ces deux derniers jours
      // ouvre la Une (« Reprendre » en un appui au démarrage) ; plus ancien,
      // il passe après le film du soir.
      if (slides.isNotEmpty) {
        final resume = await resumeSlide;
        if (resume != null) {
          if (_resumeIsRecent) {
            slides.insert(0, resume);
          } else {
            slides.add(resume);
          }
        }
      }
      return slides;
    } catch (e) {
      // The usual draw takes over.
      return const [];
    }
  }

  /// Whether the last resume slide was watched in the last two days.
  bool _resumeIsRecent = false;

  /// The last thing left half watched, as a slide that plays it from there.
  Future<MediaBarSlideItem?> _tonightResume(AppLocalizations l10n) async {
    try {
      final response = await _client.itemsApi
          .getResumeItems(
            limit: 1,
            mediaTypes: 'Video',
            fields: '$_fields,ParentBackdropImageTags,SeriesName,UserData',
          )
          .timeout(const Duration(seconds: 8));
      final data = (response['Items'] as List? ?? [])
          .cast<Map<String, dynamic>>()
          .firstOrNull;
      _resumeIsRecent = false;
      if (data == null) return null;
      final lastPlayed = DateTime.tryParse(
        '${(data['UserData'] as Map?)?['LastPlayedDate'] ?? ''}',
      );
      _resumeIsRecent = lastPlayed != null &&
          DateTime.now().difference(lastPlayed) < const Duration(hours: 48);
      if (isRatingBlocked(data['OfficialRating']?.toString())) return null;
      var slide = _toSlideItem(data);
      final isEpisode = data['Type'] == 'Episode';
      final runTicks = (data['RunTimeTicks'] as num?)?.toInt();
      final posTicks =
          ((data['UserData'] as Map?)?['PlaybackPositionTicks'] as num?)
              ?.toInt();
      final progress = runTicks != null && runTicks > 0 && posTicks != null
          ? (posTicks / runTicks).clamp(0.0, 1.0)
          : null;
      final leftMinutes = runTicks != null && posTicks != null
          ? ((runTicks - posTicks) / 600000000).round()
          : null;
      final episode = (data['IndexNumber'] as num?)?.toInt();
      final caption = [
        if (isEpisode && episode != null) l10n.vjodEpisodeShort(episode),
        if (leftMinutes != null && leftMinutes > 0)
          l10n.vjodMinutesLeft(leftMinutes),
      ].join(' \u00b7 ');
      // An episode stands under its series' name and picture.
      if (isEpisode) {
        final seriesName = data['SeriesName']?.toString();
        final parentId = data['ParentBackdropItemId']?.toString();
        final parentTags = data['ParentBackdropImageTags'] as List?;
        slide = MediaBarSlideItem(
          itemId: slide.itemId,
          serverId: slide.serverId,
          title: seriesName ?? slide.title,
          overview: slide.overview,
          backdropUrl: parentId != null &&
                  parentTags != null &&
                  parentTags.isNotEmpty
              ? _client.imageApi.getBackdropImageUrl(
                  parentId,
                  tag: parentTags[0] as String,
                  maxWidth: 1280,
                )
              : slide.backdropUrl,
          officialRating: slide.officialRating,
          year: slide.year,
          genres: slide.genres,
          runtime: slide.runtime,
          communityRating: slide.communityRating,
          itemType: 'Episode',
        );
      }
      return slide.withTonight(
        kicker: l10n.vjodResume,
        role: MediaBarSlideItem.roleResume,
        caption: caption.isEmpty ? null : caption,
        progress: progress,
      );
    } catch (_) {
      return null;
    }
  }

  /// Tonight's best pick among titles the server doesn't have, as a slide
  /// that opens the request page.
  Future<MediaBarSlideItem?> _tonightRequestable(
    TonightService tonight,
    TonightAnswers answers,
  ) async {
    try {
      final view = await tonight
          .load(answers, requestableOnly: true)
          .timeout(const Duration(seconds: 15));
      final pick = view.result.picks
          .where((p) => p.candidate.tmdbId != null)
          .firstOrNull;
      if (pick == null) return null;
      final c = pick.candidate;
      return MediaBarSlideItem(
        itemId: seerrSlideId(c.mediaType, c.tmdbId!),
        serverId: seerrSlideServer,
        title: c.title,
        overview: c.overview,
        backdropUrl: c.backdropUrl,
        posterUrl: c.posterUrl,
        year: c.year,
        runtime: c.runtimeMinutes == null || c.mediaType == 'tv'
            ? null
            : Duration(minutes: c.runtimeMinutes!),
        communityRating: c.rating,
        tmdbId: '${c.tmdbId}',
        itemType: c.mediaType == 'tv' ? 'Series' : 'Movie',
      );
    } catch (_) {
      return null;
    }
  }

  MediaBarSlideItem _toSlideItem(Map<String, dynamic> data) {
    final itemId = data['Id']?.toString() ?? '';
    final serverId = data['ServerId']?.toString() ?? '';
    final providerIds = data['ProviderIds'] as Map<String, dynamic>?;

    final backdropTags = data['BackdropImageTags'] as List?;
    final backdropUrl = (backdropTags != null && backdropTags.isNotEmpty)
        ? _client.imageApi.getBackdropImageUrl(
            itemId,
            tag: backdropTags[0] as String,
            maxWidth: 1280,
          )
        : null;

    final bannerTag = (data['ImageTags'] as Map?)?['Banner'] as String?;
    final bannerUrl = bannerTag != null
        ? _client.imageApi.getBannerImageUrl(
            itemId,
            tag: bannerTag,
            maxWidth: 1280,
          )
        : null;

    final logoTag = (data['ImageTags'] as Map?)?['Logo'] as String?;
    final logoUrl = logoTag != null
        ? _client.imageApi.getLogoImageUrl(itemId, tag: logoTag, maxWidth: 600)
        : null;

    final primaryTag = (data['ImageTags'] as Map?)?['Primary'] as String?;
    final posterUrl = _client.imageApi.getPrimaryImageUrl(
      itemId,
      tag: primaryTag,
      maxWidth: 600,
    );

    final runTimeTicks = data['RunTimeTicks'] as int?;

    return MediaBarSlideItem(
      itemId: itemId,
      serverId: serverId,
      title: data['Name'] as String? ?? '',
      overview: data['Overview'] as String?,
      backdropUrl: backdropUrl,
      bannerUrl: bannerUrl,
      logoUrl: logoUrl,
      posterUrl: posterUrl,
      officialRating: data['OfficialRating'] as String?,
      year: data['ProductionYear'] as int?,
      genres:
          (data['Genres'] as List?)?.cast<String>().take(3).toList() ??
          const [],
      runtime: runTimeTicks != null
          ? Duration(microseconds: runTimeTicks ~/ 10)
          : null,
      communityRating: (data['CommunityRating'] as num?)?.toDouble(),
      criticRating: (data['CriticRating'] as num?)?.toInt(),
      tmdbId: (providerIds?['Tmdb'] ?? providerIds?['tmdb'])?.toString(),
      imdbId: (providerIds?['Imdb'] ?? providerIds?['imdb'])?.toString(),
      itemType: data['Type'] as String? ?? 'Movie',
      remoteTrailers:
          (data['RemoteTrailers'] as List?)?.cast<Map<String, dynamic>>() ??
          const [],
    );
  }
}

// A mixed library names no collection type, so the bar takes it for either
// kind. Folders and recordings name none either, but a query on one of those
// reaches every library, so they go out by name.
bool supportsMediaBarLibrary(
  Map<String, dynamic> view,
  List<String> preferredTypes,
) {
  final name = (view['Name']?.toString() ?? '').trim().toLowerCase();
  if (name == 'folders' || name == 'recordings') return false;

  final type = (view['CollectionType']?.toString() ?? '').trim().toLowerCase();
  if (type.isEmpty || type == 'mixed' || type == 'unknown') return true;

  return preferredTypes.contains(type);
}

/// "Tonight · With friends · A laugh": the evening a slide was picked for.
String tonightKicker(AppLocalizations l10n, TonightAnswers answers) {
  final company = switch (answers.company) {
    TonightCompany.alone => l10n.tonightWhoAlone,
    TonightCompany.couple => l10n.tonightWhoCouple,
    TonightCompany.family => l10n.tonightWhoFamily,
    TonightCompany.friends => l10n.tonightWhoFriends,
  };
  final time = switch (answers.time) {
    TonightTime.short => l10n.tonightTimeShort,
    TonightTime.evening || TonightTime.any => null,
  };
  final mood = switch (answers.mood) {
    TonightMood.laugh => l10n.tonightMoodLaugh,
    TonightMood.chills => l10n.tonightMoodChills,
    TonightMood.escape => l10n.tonightMoodEscape,
    TonightMood.think => l10n.tonightMoodThink,
    TonightMood.comfort => l10n.tonightMoodComfort,
    TonightMood.surprise => null,
  };
  return [l10n.tonightTitle, company, ?time, ?mood].join(' \u00b7 ');
}

/// Slides for titles not on the server carry this as their server, and
/// open Seerr's page for the title rather than the library's.
const seerrSlideServer = 'seerr';

String seerrSlideId(String mediaType, int tmdbId) => 'seerr:$mediaType:$tmdbId';
