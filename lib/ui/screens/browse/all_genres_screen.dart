import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart' hide ImageType;

import '../../../data/models/aggregated_item.dart';
import '../../../auth/repositories/user_repository.dart';
import '../../../data/services/background_service.dart';
import '../../../data/services/log_service.dart';
import '../../../data/utils/genre_browse_utils.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/focus/focusable_toolbar_button.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../widgets/genre_grid_card.dart';
import '../../widgets/overlay_sheet.dart';
import '../../widgets/poster_size_settings_dialog.dart';
import '../../widgets/focus/context_menu_sheet.dart';
import '../../widgets/quick_return_wrapper.dart';
import '../../widgets/skeleton/skeleton_library_grid.dart';
import '../../widgets/vjod/vjod_rayon_tile.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../../l10n/app_localizations.dart';
import 'package:moonfin/util/state_mounted.dart';
import '../../../util/genre_fr.dart';
import '../../../util/vjod_rayon_art.dart';
import '../../../util/vjod_text.dart';

Color get _navyBackground => AppColorScheme.background;
const _horizontalPadding = 60.0;
const _kCompactBreakpoint = 600.0;
const _genresPageSize = 200;
const _initialArtworkBatch = 12;
const _backgroundArtworkConcurrency = 4;

/// Only movies and series can be opened from this screen, so counting anything
/// else puts genres in the grid that lead nowhere.
const _videoGenreItemTypes = ['Movie', 'Series'];

bool _isCompact(BuildContext context) =>
    !PlatformDetection.isTV &&
    (PlatformDetection.useMobileUi ||
        MediaQuery.sizeOf(context).width < _kCompactBreakpoint);

class AllGenresScreen extends StatefulWidget {
  const AllGenresScreen({super.key});

  @override
  State<AllGenresScreen> createState() => _AllGenresScreenState();
}

class _AllGenresScreenState extends State<AllGenresScreen> {
  final _client = GetIt.instance<MediaServerClient>();
  final _backgroundService = GetIt.instance<BackgroundService>();
  final _prefs = GetIt.instance<UserPreferences>();
  final _scrollController = ScrollController();
  final _firstGenre = FocusNode(debugLabel: 'firstGenre');
  StreamSubscription<String?>? _backgroundSub;
  String? _backdropUrl;
  bool _disposed = false;

  ImageType get _imageType => _prefs.get(UserPreferences.allGenresImageType);

  PosterSize get _posterSize =>
      _prefs.resolveScreenPosterSize(UserPreferences.allGenresPosterSize);

  List<GenreCardData> _genres = [];
  bool _isLoading = true;

  /// Tout (0), les films (1) ou les séries (2).
  int _kind = 0;
  final _kindFocus = [
    for (final n in ['Tout', 'Films', 'Séries']) FocusNode(debugLabel: 'genres$n'),
  ];

  List<String> get _itemTypes => switch (_kind) {
    1 => const ['Movie'],
    2 => const ['Series'],
    _ => _videoGenreItemTypes,
  };

  void _pickKind(int kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _genres = [];
      _isLoading = true;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _load();
  }
  bool _lastGroupCollections = false;
  final Set<String> _usedArtworkIds = {};

  /// A grouping toggle starts a second load, so the first stops writing.
  int _loadToken = 0;

  /// Le serveur n'a pas donné les genres : à ne pas confondre avec une
  /// bibliothèque qui n'en a pas.
  bool _failed = false;
  final _retryFocus = FocusNode(debugLabel: 'genresRetry');

  Future<void> _retry() async {
    setState(() => _isLoading = true);
    await _load();
    if (!mounted || !PlatformDetection.isTV || _failed || _genres.isEmpty) return;
    // Le bouton est parti avec la sélection.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _firstGenre.context != null) _firstGenre.requestFocus();
  }

  void _onChanged() {
    if (!mounted) return;
    final currentGroup =
        _prefs.get(UserPreferences.groupItemsIntoCollections);
    if (_lastGroupCollections != currentGroup) {
      _lastGroupCollections = currentGroup;
      _load();
    } else {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _lastGroupCollections =
        _prefs.get(UserPreferences.groupItemsIntoCollections);
    _backgroundSub = _backgroundService.backgroundStream.listen((url) {
      if (mounted) setState(() => _backdropUrl = url);
    });
    _backdropUrl = _backgroundService.currentUrl;
    _prefs.addListener(_onChanged);
    _load();
  }

  @override
  void dispose() {
    _disposed = true;
    _backgroundSub?.cancel();
    _prefs.removeListener(_onChanged);
    _scrollController.dispose();
    _firstGenre.dispose();
    for (final n in _kindFocus) {
      n.dispose();
    }
    _retryFocus.dispose();
    super.dispose();
  }

  /// Le dessin de ce genre, quand les tuiles sont larges : il est livré avec
  /// l'appli, donc rien à demander au serveur pour l'image.
  /// Les autres thèmes gardent les images du serveur.
  String? _artOf(GenreCardData genre) =>
      _drawn ? vjodGenreArt(genre.name) : null;

  bool get _drawn => vjodRayonsDrawn && _imageType == ImageType.thumb;

  Future<void> _load() async {
    final token = ++_loadToken;
    var failed = false;
    try {
      _usedArtworkIds.clear();
      final items = <dynamic>[];
      var startIndex = 0;
      int? total;

      while (true) {
        final response = await _client.itemsApi.getGenres(
          sortBy: 'SortName',
          sortOrder: 'Ascending',
          recursive: true,
          startIndex: startIndex,
          limit: _genresPageSize,
          fields: 'ItemCounts,PrimaryImageTag,ImageTags,BackdropImageTags,PrimaryImageAspectRatio',
          includeItemTypes: _itemTypes,
        );
        if (token != _loadToken) return;

        total ??= response['TotalRecordCount'] as int?;
        final pageItems = (response['Items'] as List?) ?? const [];
        if (pageItems.isEmpty) break;
        items.addAll(pageItems);

        startIndex += pageItems.length;
        if (pageItems.length < _genresPageSize) break;
        if (total != null && startIndex >= total) break;
      }

      final temp = mergeGenresFr(items)
          .map((g) {
            final data = g;
            final itemCount = browsableGenreCount(
              data,
              normalizedItemTypes: _itemTypes,
            );
            return (
              data: data,
              itemCount: itemCount,
            );
          })
          .where((x) => x.itemCount > 0 || !genreReportsCounts(x.data))
          .toList();

      _genres = temp.map((x) {
        final data = x.data;
        final (imageUrl, backdropUrl, hasOwnArtwork) = resolveGenreOwnArtwork(
          genreData: data,
          imageApi: _client.imageApi,
          maxWidth: _genreCardRequestMaxWidth(),
        );

        return GenreCardData(
          id: data['Id']?.toString() ?? '',
          name: data['Name'] as String? ?? '',
          itemCount: x.itemCount,
          imageUrl: imageUrl,
          backdropUrl: backdropUrl,
          isGenreFallback: !hasOwnArtwork,
        );
      }).toList();
    } catch (e) {
      failed = true;
      if (GetIt.instance.isRegistered<LogService>()) {
        GetIt.instance<LogService>().log(
          LogCategory.network,
          'Loading genres failed',
          level: LogLevel.warning,
          error: e,
        );
      }
    }

    if (token != _loadToken) return;
    _isLoading = false;
    _failed = failed;
    if (!_disposed && mounted) {
      setState(() {});
      if (failed && PlatformDetection.isTV) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
            _retryFocus.requestFocus();
          }
        });
      }
    }

    _loadGenreArtwork(token);
  }

  Future<void> _loadGenreArtwork(int token) async {
    final groupCollections = _lastGroupCollections;

    // A genre with its own artwork only needs a query when grouping changes
    // what its count means, or when the server sent no count at all.
    final needsWork = _genres
        .where(
          (genre) =>
              (genre.isGenreFallback && _artOf(genre) == null) ||
              groupCollections ||
              genre.itemCount == 0,
        )
        .toList();

    if (needsWork.isEmpty) return;

    final toLoad = needsWork.take(_initialArtworkBatch).toList();
    await Future.wait(toLoad.map((genre) => _loadGenreItems(genre, token)));

    if (!_disposed && needsWork.length > _initialArtworkBatch) {
      unawaited(
        _loadGenreArtworkAsync(
          needsWork.skip(_initialArtworkBatch).toList(),
          token,
        ),
      );
    }
  }

  Future<void> _loadGenreArtworkAsync(
    List<GenreCardData> remaining,
    int token,
  ) async {
    for (
      var i = 0;
      i < remaining.length && !_disposed && token == _loadToken;
      i += _backgroundArtworkConcurrency
    ) {
      final batch = remaining.skip(i).take(_backgroundArtworkConcurrency);
      await Future.wait(batch.map((genre) => _loadGenreItems(genre, token)));
    }
  }

  Future<void> _loadGenreItems(GenreCardData genre, int token) async {
    if (_disposed || token != _loadToken) return;
    try {
      final groupCollections = _lastGroupCollections;
      final includeItemTypes = groupCollections
          ? [..._itemTypes, 'BoxSet']
          : _itemTypes;

      // This genre has art of its own, so the count is all that is missing.
      if (!genre.isGenreFallback || _artOf(genre) != null) {
        final response = await _client.itemsApi.getItems(
          genreIds: genreIdList(genre.id),
          includeItemTypes: includeItemTypes,
          excludeItemTypes: kNonRootBrowseItemTypes,
          collapseBoxSetItems: groupCollections,
          recursive: true,
          limit: 0,
          enableTotalRecordCount: true,
        );

        final rawTotalCount = response['TotalRecordCount'];
        final totalCount = rawTotalCount is num
            ? rawTotalCount.toInt()
            : 0;
        if (totalCount <= 0) {
          if (_genres.remove(genre) && !_disposed && mounted) {
            setState(() {});
          }
          return;
        }

        genre.itemCount = totalCount;
        if (!_disposed && mounted) setState(() {});
        return;
      }

      // Four random items to build the tile from, since this genre has none.
      final response = await _client.itemsApi.getItems(
        genreIds: genreIdList(genre.id),
        includeItemTypes: includeItemTypes,
        excludeItemTypes: kNonRootBrowseItemTypes,
        sortBy: 'Random',
        sortOrder: 'Ascending',
        collapseBoxSetItems: groupCollections,
        recursive: true,
        limit: 4,
        fields: 'PrimaryImageTag,ImageTags,BackdropImageTags,PrimaryImageAspectRatio',
        enableImageTypes: 'Primary,Backdrop,Thumb',
        imageTypeLimit: 1,
      );

      final items = (response['Items'] as List?) ?? [];
      final rawTotalCount = response['TotalRecordCount'];
      final totalCount = rawTotalCount is num
          ? rawTotalCount.toInt()
          : items.length;
      if (totalCount <= 0 || items.isEmpty) {
        if (_genres.remove(genre) && !_disposed && mounted) {
          setState(() {});
        }
        return;
      }

      genre.itemCount = totalCount;

      final maps = List<Map<String, dynamic>>.from(
        items.whereType<Map>().map((item) => item.cast<String, dynamic>()),
      );
      maps.shuffle();

      final (imageUrl, backdropUrl, usedId) = resolveGenreFallbackArtwork(
        items: maps,
        imageApi: _client.imageApi,
        maxWidth: _genreCardRequestMaxWidth(),
        avoidIds: _usedArtworkIds,
      );

      genre.imageUrl = imageUrl;
      genre.backdropUrl = backdropUrl;
      if (usedId != null) _usedArtworkIds.add(usedId);

      if (!_disposed && mounted) setState(() {});
    } catch (_) {}
  }

  int _genreCardRequestMaxWidth() {
    final requestScale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final widthPx = (_cardWidth() * requestScale).round();
    if (widthPx < 160) return 160;
    if (widthPx > 720) return 720;
    return widthPx;
  }

  double _cardWidth() {
    final posterSize = _posterSize;
    final baseWidth = switch (_imageType) {
      ImageType.thumb => posterSize.landscapeHeight * (16 / 9),
      ImageType.banner => kBannerCardHeight * kBannerAspectRatio,
      ImageType.poster => posterSize.portraitHeight * (2 / 3),
    };
    return baseWidth * _desktopUiScaleFactor();
  }

  double _cardAspectRatio() {
    return switch (_imageType) {
      ImageType.thumb => 16 / 9,
      ImageType.banner => kBannerAspectRatio,
      ImageType.poster => 2 / 3,
    };
  }

  double _desktopUiScaleFactor() {
    return _prefs.get(UserPreferences.desktopUiScale).scaleFactor;
  }

  Future<void> _showSettingsDialog() async {
    final previousPosterSize = _posterSize;
    final previousImageType = _imageType;
    await showFocusRestoringDialog(
      context: context,
      builder: (_) => PosterSizeSettingsDialog(
        prefs: _prefs,
        imageTypePreference: UserPreferences.allGenresImageType,
        posterSizePreference: UserPreferences.allGenresPosterSize,
      ),
    );

    if (!mounted) {
      return;
    }

    if (previousImageType != _imageType) {
      for (final genre in _genres) {
        genre.imageUrl = null;
      }
      await _loadGenreArtwork(_loadToken);
    }

    if (previousPosterSize != _posterSize || previousImageType != _imageType) {
      setStateIfMounted(() {});
    }
  }

  @override
  Widget build(BuildContext context) =>
      RequestInitialFocus(
        // La télécommande arrive sur le premier genre, pas sur la maison. Au
        // doigt, un genre encadré semblerait déjà choisi.
        targetNode: PlatformDetection.isTV && _drawn && (_isLoading || _genres.isNotEmpty)
            ? _firstGenre
            : null,
        child: QuickReturnWrapper(
          scrollController: _scrollController,
          child: _buildContent(context),
        ),
      );

  Widget _buildContent(BuildContext context) {
    final isMobile = _isCompact(context);
    final desktopScale = _desktopUiScaleFactor();
    final hideBackdrops = _prefs.get(UserPreferences.hideBackdropsInLibraries);
    // Les dessins des genres se lisent sur un fond uni, pas sur l'image d'un
    // film.
    final hasBackdrop = !isMobile &&
        !hideBackdrops &&
        _backdropUrl != null &&
        !_drawn;
    return Scaffold(
      backgroundColor: _navyBackground,
      body: Stack(
        children: [
          if (hasBackdrop)
            Positioned.fill(
              child: FullscreenBackdropSwitcher(
                imageUrl: _backdropUrl!,
                duration: BackgroundService.transitionDuration,
              ),
            ),
          Positioned.fill(
            child: Container(
              color: _navyBackground.withAlpha(hasBackdrop ? 140 : 191),
            ),
          ),
          if (!hasBackdrop) const Positioned.fill(child: VjodExplorerGlow()),
          Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  isMobile ? 16.0 : _horizontalPadding,
                  isMobile ? MediaQuery.of(context).padding.top + 8 : 20.0,
                  isMobile ? 16.0 : _horizontalPadding,
                  8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FocusableToolbarButton(
                      icon: Icons.home,
                      size: 42 * desktopScale,
                      iconSize: 24 * desktopScale,
                      tooltip: AppLocalizations.of(context).home,
                      onTap: () => context.go(Destinations.home),
                    ),
                    SizedBox(width: (vjodRayonsDrawn ? 12 : 4) * desktopScale),
                    if (vjodRayonsDrawn)
                      Expanded(
                        child: Text(
                          AppLocalizations.of(context).genres.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: vjodDisplay(36 * desktopScale),
                        ),
                      ),
                    FocusableToolbarButton(
                      icon: Icons.settings,
                      size: 42 * desktopScale,
                      iconSize: 24 * desktopScale,
                      tooltip: AppLocalizations.of(context).displaySettings,
                      onTap: _showSettingsDialog,
                    ),
                    if (!vjodRayonsDrawn) ...[
                      SizedBox(width: 12 * desktopScale),
                      Text(
                        AppLocalizations.of(context).allGenres,
                        style: TextStyle(
                          fontSize: 26 * desktopScale,
                          fontWeight: FontWeight.w300,
                          color: AppColorScheme.onSurface,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (vjodRayonsDrawn)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? 16.0 : _horizontalPadding,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: VjodSegmented(
                      options: [
                        AppLocalizations.of(context).all,
                        AppLocalizations.of(context).movies,
                        AppLocalizations.of(context).series,
                      ],
                      selected: _kind,
                      focusNodes: _kindFocus,
                      scale: 0.85 * desktopScale,
                      onSelect: _pickKind,
                    ),
                  ),
                ),
              Expanded(child: _buildBody()),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const SkeletonLibraryGrid(aspectRatio: 16 / 9);
    }

    // Même avec des genres d'avant : ils ne suivent pas le réglage changé.
    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: VjodRetry(
            message: vjodText(
              context,
              fr: 'Le serveur n’a pas donné les genres.',
              en: 'The server did not send the genres.',
              ru: 'Сервер не прислал жанры.',
              zh: '服务器未返回类型列表。',
            ),
            focusNode: _retryFocus,
            onRetry: _retry,
          ),
        ),
      );
    }

    if (_genres.isEmpty) {
      return Center(
        child: Text(
          AppLocalizations.of(context).noGenresFound,
          style: TextStyle(
            color: AppColorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = _isCompact(context);
        final desktopScale = _desktopUiScaleFactor();
        final hPad = isMobile ? 16.0 : _horizontalPadding * desktopScale;
        final spacing = 16.0 * desktopScale;
        final minColumns = _imageType == ImageType.banner
            ? (constraints.maxWidth < 600 ? 1 : 2)
            : (isMobile ? 1 : 2);
        final maxColumns = isMobile ? 4 : 8;
        final crossAxisCount =
            ((constraints.maxWidth - hPad * 2 + spacing) /
                    (_cardWidth() + spacing))
                .floor()
                .clamp(minColumns, maxColumns);

        return GridView.builder(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 32),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            childAspectRatio: _cardAspectRatio(),
          ),
          itemCount: _genres.length,
          itemBuilder: (context, index) {
            final genre = _genres[index];
            return GenreGridCard(
              genre: genre,
              artAsset: _artOf(genre),
              focusNode: index == 0 ? _firstGenre : null,
              cardFocusExpansion: _prefs.get(
                UserPreferences.cardFocusExpansion,
              ),
              onTap: () => context.push(
                Destinations.genre(
                  genre.name,
                  genreId: genre.id,
                  includeType: _kind == 0 ? null : _itemTypes.single,
                ),
              ),
              onLongPress: () {
                final serverId = GetIt.instance<UserRepository>().currentUser?.serverId ?? '';
                final aggregatedItem = AggregatedItem(
                  id: genre.id,
                  serverId: serverId,
                  rawData: {
                    'Type': 'Genre',
                    'Name': genre.name,
                    'Id': genre.id,
                  },
                );
                showContextMenu(context, aggregatedItem, onChanged: () => setState(() {}));
              },
              onHover: isMobile
                  ? null
                  : (hovering) {
                      final backgroundUrl = genre.backdropUrl ?? genre.imageUrl;
                      if (hovering && backgroundUrl != null) {
                        _backgroundService.setBackgroundUrl(backgroundUrl);
                      }
                    },
            );
          },
        );
      },
    );
  }
}
