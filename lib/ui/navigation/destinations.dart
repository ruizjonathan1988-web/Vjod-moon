import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import '../../util/platform_detection.dart';
import '../../data/services/vjod/iptv_progress.dart';

extension NavigationX on BuildContext {
  void popOrHome() {
    final router = GoRouter.of(this);

    if (!mounted) return;

    if (router.canPop()) {
      try {
        router.pop();
        return;
      } catch (_) {}
    }
    router.go(Destinations.home);
  }

  void navigateTopLevel(String route) {
    final router = GoRouter.of(this);
    if (!mounted) return;

    if (PlatformDetection.isWeb) {
      router.go(route);
      return;
    }
    router.push(route);
  }
}

class Destinations {
  const Destinations._();

  // Auth
  static const startup = '/';
  static const serverSelect = '/server-select';
  static const embyConnect = '/emby-connect';
  static const webDiagnostics = '/_diag';

  static String webDiagnosticsRoute({
    String? reason,
    String? targetUrl,
    String? detail,
  }) {
    final trimmedDetail = (detail ?? '').trim();
    final safeDetail = trimmedDetail.length > 220
        ? '${trimmedDetail.substring(0, 220)}...'
        : trimmedDetail;

    final params = <String, String>{
      if (reason != null && reason.isNotEmpty) 'reason': reason,
      if (targetUrl != null && targetUrl.isNotEmpty) 'url': targetUrl,
      if (safeDetail.isNotEmpty) 'detail': safeDetail,
    };
    if (params.isEmpty) {
      return webDiagnostics;
    }
    return Uri(path: webDiagnostics, queryParameters: params).toString();
  }

  static const server = '/server';
  static const login = '/login';

  /// First-run setup. Sits between login and home the first time a user lands
  /// on a server, and is reachable again from About afterwards.
  static const setup = '/setup';

  // General
  static const home = '/home';
  static const search = '/search';

  // Browsing
  static const libraryBrowse = '/library/:libraryId';
  static const allGenres = '/genres';
  static const allFavorites = '/favorites';
  static const enRoute = '/en-route';
  static const bientot = '/bientot';
  /// VJOD's Films and Séries: the whole catalogue (see catalogue_screen.dart).
  static const catalogue = '/catalogue';
  static String catalogueFor({required bool tv, String? library}) => Uri(
    path: catalogue,
    queryParameters: {'kind': tv ? 'tv' : 'movie', 'library': ?library},
  ).toString();
  static const explorer = '/explorer';

  /// Le PC de jeu d'un ami, joué avec Moonlight.
  static const gamePc = '/pc-de-jeu';

  /// Brancher RomM (adresse et compte).
  static const rommSettings = '/romm';

  /// VJOD 4.30: the Replay tab.
  static const replay = '/replay';

  /// VJOD 5.33 : « Direct », la TV et le Replay réunis.
  static const direct = '/direct';
  static const providerSeriesPath = '/provider-series';
  static const tv = '/tv';
  /// Kids Mode's TV: Ma TV's Jeunesse channels only.
  static const kidsTv = '/kids-tv';
  static const folderView = '/folders';
  static const folderBrowse = '/folder/:folderId';
  static const collectionBrowse = '/collection/:collectionId';
  static const libraryViewRoute = '/library-view/:libraryId';
  static const musicBrowse = '/music/:libraryId';
  static const bookBrowse = '/books/:libraryId';
  static const genreBrowse = '/genre/:genreName';
  static const studioBrowse = '/studio/:studioName';

  // Item details
  static const itemDetail = '/item/:itemId';

  // Games
  static const gameLibrary = '/games/:libraryId';
  static const gameSystem = '/games/:libraryId/system/:systemId';
  /// VJOD : chercher un jeu dans toutes les consoles.
  static const gameSearch = '/games/:libraryId/search';
  static const gameDetail = '/game/:libraryId/:gameId';
  static const gamePlayer = '/game-player/:libraryId/:gameId';

  /// Native player on a game file of this device (a `LocalGame`), no server.
  /// Open it with `openLocalGame(context, game)`.
  static const localGamePlayer = '/local-game-player/:localGameId';

  // Live TV
  static const liveTv = '/live-tv';
  static const liveTvGuide = '/live-tv/guide';
  static const liveTvSchedule = '/live-tv/schedule';
  static const liveTvRecordings = '/live-tv/recordings';
  static const liveTvSeriesRecordings = '/live-tv/series-recordings';
  static const liveTvPlayer = '/live-tv/player';

  // Playback
  static const videoPlayer = '/player/video';
  static const externalPlayer = '/player/external';
  static const audioPlayer = '/player/audio';
  static const bookReader = '/player/book/:itemId';
  static const photoPlayer = '/player/photo/:itemId';
  static const trailerPlayer = '/player/trailer';
  static const providerPlayerPath = '/player/iptv';
  static const nextUp = '/player/next-up/:itemId';
  static const stillWatching = '/player/still-watching/:itemId';

  // Admin
  static const admin = '/admin';
  static const adminUsers = '/admin/users';
  static const adminUsersAdd = '/admin/users/add';
  static const adminUsersEdit = '/admin/users/:userId';
  static const adminLibraries = '/admin/libraries';
  static const adminLibrariesAdd = '/admin/libraries/add';
  static const adminLibrariesEdit = '/admin/libraries/:libraryId';
  /// VJOD : jeux du serveur (dossier, médiathèque, Moonbase).
  static const adminServerGames = '/admin/server-games';
  static const adminSettings = '/admin/settings';
  static const adminSettingsDisplay = '/admin/settings/display';
  static const adminSettingsMetadata = '/admin/settings/metadata';
  static const adminSettingsNfo = '/admin/settings/nfo';
  static const adminSettingsPlayback = '/admin/settings/playback';
  static const adminSettingsResume = '/admin/settings/resume';
  static const adminSettingsStreaming = '/admin/settings/streaming';
  static const adminSettingsTrickplay = '/admin/settings/trickplay';
  static const adminSettingsNetworking = '/admin/settings/networking';
  static const adminSettingsBranding = '/admin/settings/branding';
  static const adminTasks = '/admin/tasks';
  static const adminTasksDetail = '/admin/tasks/:taskId';
  static const adminPlugins = '/admin/plugins';
  static const adminPluginsDetail = '/admin/plugins/:pluginId';
  static const adminRepositories = '/admin/repositories';
  static const adminActivity = '/admin/activity';
  static const adminDevices = '/admin/devices';
  static const adminKeys = '/admin/keys';
  static const adminBackups = '/admin/backups';
  static const adminLogs = '/admin/logs';
  static const adminLogsFile = '/admin/logs/:fileName';
  static const adminLiveTv = '/admin/live-tv';
  static const adminLiveTvChannels = '/admin/live-tv-channels';
  static const adminAnalytics = '/admin/analytics';
  static const adminAnalyticsItems = '/admin/analytics/items';
  static const adminMetadataEdit = '/admin/metadata/:itemId';
  static const adminPremiere = '/admin/premiere';
  static const adminDatabase = '/admin/database';
  static const adminCinemaIntros = '/admin/cinema-intros';
  static const adminDlna = '/admin/dlna';
  static const adminCameraUpload = '/admin/camera-upload';
  static const adminConversions = '/admin/conversions';
  static const adminGroup = '/admin/group/:groupId';

  // Settings
  static const settings = '/settings';

  // Seerr
  static const seerrDiscover = '/seerr/discover';
  static const seerrRequests = '/seerr/requests';
  static const seerrBrowse = '/seerr/browse';
  static const seerrMediaDetail = '/seerr/media/:itemId';
  static const seerrPersonDetail = '/seerr/person/:personId';
  static const seerrCollectionDetail = '/seerr/collection/:collectionId';

  /// VJOD : demander un jeu à SeerrNG et suivre ses demandes.
  /// Hors de « /games » : ce préfixe a ses propres règles hors ligne.
  static const gameRequests = '/game-requests';

  /// VJOD 5.89 : VJOD Arena, les tournois entre potes.
  static const arena = '/arena';
  static const arenaChannel = '/arena/direct';
  static const arenaCup = '/arena/tournoi/:cupId';
  static String arenaOf(String libraryId) =>
      Uri(path: arena, queryParameters: {'jeux': libraryId}).toString();
  static String arenaCupOf(String cupId) => '/arena/tournoi/${Uri.encodeComponent(cupId)}';
  static String arenaChannelOf({required String cup, required String match}) =>
      Uri(path: arenaChannel, queryParameters: {'arena': '$cup~$match'}).toString();
  // VJOD 5.32 : demandes de sport (Sportarr).
  static const sport = '/sport';

  static String library(
    String libraryId, {
    List<String>? includeItemTypes,
    bool favorites = false,
    String? serverId,
    String? collectionType,
  }) {
    final base = '/library/$libraryId';
    final params = <String>[];
    if (includeItemTypes != null && includeItemTypes.isNotEmpty) {
      final types = includeItemTypes.map(Uri.encodeComponent).join(',');
      params.add('types=$types');
    }
    if (favorites) params.add('favorites=1');
    // Films ou séries : la page prend son style avant la réponse du serveur.
    if (collectionType == 'movies' || collectionType == 'tvshows') params.add('kind=$collectionType');
    if (serverId != null && serverId.isNotEmpty) {
      params.add('serverId=${Uri.encodeQueryComponent(serverId)}');
    }
    if (params.isEmpty) return base;
    return '$base?${params.join('&')}';
  }

  static String libraryView(String libraryId) => '/library-view/$libraryId';
  static String libraryGenresOf(String libraryId) =>
      '/library/$libraryId/genres';
  static String libraryLettersOf(String libraryId) =>
      '/library/$libraryId/letters';
  static String librarySuggestionsOf(String libraryId) =>
      '/library/$libraryId/suggestions';
  /// [seasonContext] names the season the viewer was browsing, which is not
  /// always the item's own season: a special inlined by
  /// DisplaySpecialsWithinSeasons is listed under a regular season while still
  /// living in Specials. Carrying it keeps the episode list and the play queue
  /// on the season that was on screen.
  static String item(
    String itemId, {
    String? serverId,
    bool autoPlay = false,
    String? seasonContext,
  }) {
    final base = '/item/$itemId';
    final params = <String>[
      if (serverId != null) 'serverId=$serverId',
      if (autoPlay) 'autoPlay=true',
      if (seasonContext != null && seasonContext.isNotEmpty)
        'seasonContext=${Uri.encodeQueryComponent(seasonContext)}',
    ];
    return params.isEmpty ? base : '$base?${params.join('&')}';
  }

  static String itemListOf(String itemId) => '/item/$itemId/list';

  // Games
  static String gamesLibrary(String libraryId) =>
      '/games/${Uri.encodeComponent(libraryId)}';
  static String gameSearchOf(String libraryId) =>
      '/games/${Uri.encodeComponent(libraryId)}/search';
  static String gameSystemOf(
    String libraryId,
    String systemId, {
    String? systemName,
  }) {
    final base =
        '/games/${Uri.encodeComponent(libraryId)}/system/${Uri.encodeComponent(systemId)}';
    final params = <String>[
      if (systemName != null && systemName.isNotEmpty)
        'name=${Uri.encodeQueryComponent(systemName)}',
    ];
    return params.isEmpty ? base : '$base?${params.join('&')}';
  }

  /// [serverGameId] is given for a device game the server also has, so its
  /// page can offer the server copy (saves kept on the server). [autoPlay]
  /// lance la partie dès que la fiche est prête (« joue à Sonic »).
  static String gameDetailOf(
    String libraryId,
    String gameId, {
    String? serverGameId,
    bool autoPlay = false,
  }) {
    final base =
        '/game/${Uri.encodeComponent(libraryId)}/${Uri.encodeComponent(gameId)}';
    final params = <String>[
      if (serverGameId != null && serverGameId.isNotEmpty)
        'server=${Uri.encodeQueryComponent(serverGameId)}',
      if (autoPlay) 'lance=1',
    ];
    return params.isEmpty ? base : '$base?${params.join('&')}';
  }
  static String gamePlayerOf(
    String libraryId,
    String gameId, {
    required String core,
    String? romFileName,
    String? biosId,
    String? name,
    bool startFresh = false,
    bool forceEmulatorJs = false,
    bool hardwareRenderingEnabled = true,
    Map<String, String> netplay = const {},
  }) {
    final base =
        '/game-player/${Uri.encodeComponent(libraryId)}/${Uri.encodeComponent(gameId)}';
    final params = <String>[
      'core=${Uri.encodeQueryComponent(core)}',
      if (romFileName != null && romFileName.isNotEmpty)
        'romFile=${Uri.encodeQueryComponent(romFileName)}',
      if (biosId != null && biosId.isNotEmpty)
        'bios=${Uri.encodeQueryComponent(biosId)}',
      if (name != null && name.isNotEmpty)
        'name=${Uri.encodeQueryComponent(name)}',
      if (startFresh) 'fresh=1',
      if (forceEmulatorJs) 'backend=emulatorjs',
      if (!hardwareRenderingEnabled) 'hw=0',
      for (final e in netplay.entries)
        '${e.key}=${Uri.encodeQueryComponent(e.value)}',
    ];
    return '$base?${params.join('&')}';
  }

  /// The [localGamePlayer] location for the device game [localGameId]
  /// (`LocalGame.id`).
  static String localGamePlayerOf(
    String localGameId, {
    bool startFresh = false,
    bool hardwareRenderingEnabled = true,
    Map<String, String> netplay = const {},
  }) {
    final base = '/local-game-player/${Uri.encodeComponent(localGameId)}';
    final params = <String>[
      if (startFresh) 'fresh=1',
      if (!hardwareRenderingEnabled) 'hw=0',
      for (final e in netplay.entries)
        '${e.key}=${Uri.encodeQueryComponent(e.value)}',
    ];
    return params.isEmpty ? base : '$base?${params.join('&')}';
  }

  static String genre(
    String genreName, {
    required String genreId,
    String? parentId,
    String? includeType,
  }) {
    final base = '/genre/${Uri.encodeComponent(genreName)}';
    final params = <String>['genreId=$genreId'];
    if (parentId != null) params.add('parentId=$parentId');
    if (includeType != null) params.add('includeType=$includeType');
    return '$base?${params.join('&')}';
  }

  static String studio(String studioName) =>
      '/studio/${Uri.encodeComponent(studioName)}';

  static String folder(String folderId, {String? serverId}) {
    final base = '/folder/$folderId';
    return serverId != null && serverId.isNotEmpty
        ? '$base?serverId=${Uri.encodeComponent(serverId)}'
        : base;
  }

  static String collection(String collectionId) => '/collection/$collectionId';
  static String musicLibrary(String libraryId) => '/music/$libraryId';
  static String bookLibrary(String libraryId, {String? collectionType}) {
    final base = '/books/$libraryId';
    return collectionType != null && collectionType.isNotEmpty
        ? '$base?collectionType=${Uri.encodeComponent(collectionType)}'
        : base;
  }

  static String photo(String itemId) => '/player/photo/$itemId';

  /// A series read straight from the IPTV provider.
  static String providerSeries({
    required String id,
    required String name,
    String poster = '',
    String tmdb = '',
    String quality = '',
    int? source,
  }) => Uri(
    path: providerSeriesPath,
    queryParameters: {
      'id': id,
      'name': name,
      if (poster.isNotEmpty) 'poster': poster,
      if (tmdb.isNotEmpty) 'tmdb': tmdb,
      if (quality.isNotEmpty) 'q': quality,
      if (source != null) 'src': '$source',
    },
  ).toString();
  /// A film or an episode read from the IPTV provider, in the player that has
  /// audio languages and subtitles.
  static String providerPlayer({
    required String url,
    String title = '',
    IptvWatch? watch,
    bool adSkip = false,
  }) => Uri(
    path: providerPlayerPath,
    queryParameters: {
      'url': url,
      if (title.isNotEmpty) 'title': title,
      if (adSkip) 'ads': '1',
      ...?watch?.toQuery(),
    },
  ).toString();

  static String trailer({String? videoId, String? url}) {
    final params = <String, String>{
      if (videoId != null && videoId.isNotEmpty) 'videoId': videoId,
      if (url != null && url.isNotEmpty) 'url': url,
    };
    return Uri(path: trailerPlayer, queryParameters: params).toString();
  }

  static String book(String itemId, {String? serverId}) {
    final base = '/player/book/$itemId';
    return serverId != null
        ? '$base?serverId=${Uri.encodeComponent(serverId)}'
        : base;
  }

  static bool isLiveTvChannelType(String? type) =>
      type == 'TvChannel' || type == 'LiveTvChannel';

  static bool isLiveTvProgramType(String? type) =>
      type == 'Program' || type == 'LiveTvProgram';

  static bool isFolderType(String? type) =>
      type == 'Folder' || type == 'CollectionFolder' || type == 'UserView';

  static String liveTvChannel(String channelId) =>
      '$liveTvPlayer?channelId=${Uri.encodeQueryComponent(channelId)}';

  static String itemOrPhoto(
    String itemId, {
    String? serverId,
    String? type,
    String? channelId,
  }) {
    if (type == 'Photo') return photo(itemId);
    // Channels have no detail screen worth landing on, so go straight to
    // the live player, which resolves the lineup from the id.
    if (isLiveTvChannelType(type)) return liveTvChannel(itemId);
    // A program is only its channel's current airing. Its own id carries no
    // media sources, and asking the server for PlaybackInfo on one fails with
    // a 500, so tune the channel instead.
    if (isLiveTvProgramType(type) && channelId != null && channelId.isNotEmpty) {
      return liveTvChannel(channelId);
    }
    // Folders open their contents rather than a detail screen.
    if (isFolderType(type)) return folder(itemId, serverId: serverId);
    return item(itemId, serverId: serverId);
  }

  static String nextUpFor(String itemId) => '/player/next-up/$itemId';
  static String stillWatchingFor(String itemId) =>
      '/player/still-watching/$itemId';
  static String searchWith(String query) =>
      '/search?query=${Uri.encodeComponent(query)}';
  static String searchInLibrary(String libraryId, {String? query}) {
    final params = <String, String>{'libraryId': libraryId};
    if (query != null && query.trim().isNotEmpty) {
      params['query'] = query.trim();
    }
    return Uri(path: search, queryParameters: params).toString();
  }

  /// Everything the screen needs travels in the route, so a restored or shared
  /// link resolves the same way a fresh tap does.
  static String seerrMedia(
    String itemId, {
    String? mediaType,
    String? title,
    String? because,
  }) {
    final base = '/seerr/media/$itemId';
    final params = <String, String>{};
    if (because != null && because.trim().isNotEmpty) {
      params['because'] = because;
    }
    if (mediaType != null && mediaType.trim().isNotEmpty) {
      params['mediaType'] = mediaType;
    }
    if (title != null && title.trim().isNotEmpty) {
      params['title'] = title;
    }
    if (params.isEmpty) return base;
    return Uri(path: base, queryParameters: params).toString();
  }

  static String seerrPerson(String personId) => '/seerr/person/$personId';
  static String seerrCollection(String collectionId) =>
      '/seerr/collection/$collectionId';

  static String adminUser(String userId) => '/admin/users/$userId';
  static String adminLibrary(String libraryId) => '/admin/libraries/$libraryId';
  static String adminTask(String taskId) => '/admin/tasks/$taskId';
  static String adminPlugin(String pluginId) => '/admin/plugins/$pluginId';
  static String adminLogFile(String fileName) =>
      '/admin/logs/${Uri.encodeComponent(fileName)}';
  static String adminMetadata(String itemId) => '/admin/metadata/$itemId';
  static String adminGroupPath(String groupId) => '/admin/group/$groupId';

  /// Whether [path] is one of the full-screen player routes: video, audio,
  /// the reader and its overlays, live TV, or a game.
  static bool isPlayerRoute(String path) =>
      path.startsWith('/player/') || path == liveTvPlayer || isGameRoute(path);

  /// Whether [path] is a game being played, from the server or the device.
  static bool isGameRoute(String path) =>
      path.startsWith('/game-player/') ||
      path.startsWith('/local-game-player/');

  /// The screens Back may close the app from: home, and those that come before
  /// it. Any other page with nothing under it was opened by a notification, a
  /// link or a set of tabs, and Back goes home from there.
  static bool backMayQuit(String path) => switch (path) {
    '' ||
    startup ||
    serverSelect ||
    embyConnect ||
    webDiagnostics ||
    server ||
    login ||
    setup ||
    home => true,
    _ => false,
  };

  /// The pages Kids Mode closes: administration, live TV, and all that draws
  /// on Seerr or the channels, where no parental rating reaches.
  static bool closedInKidsMode(String path) => const [
    admin,
    '/seerr',
    liveTv,
    direct,
    sport,
    catalogue,
    explorer,
    bientot,
    enRoute,
  ].any(path.startsWith);

  /// The video player turns Escape into leaving fullscreen and the game player
  /// turns it into its own overlay, so both need the global handlers to stand
  /// aside. Every other playback screen relies on being popped from there, so
  /// treating the whole group alike leaves Escape doing nothing in a book, a
  /// photo or a trailer.
  static bool routeReadsBackKey(String path) =>
      path == videoPlayer || isGameRoute(path);

  /// The player routes that play through the shared playback manager, so
  /// opening one replaces whatever it was playing. The trailer, photo, book
  /// and game screens bring their own players.
  static bool playsThroughPlaybackManager(String path) =>
      path == videoPlayer ||
      path == audioPlayer ||
      path == externalPlayer ||
      path == liveTvPlayer;

  /// Where signing out or switching user lands, with nobody signed in yet.
  static bool isSignedOutRoute(String path) =>
      path == startup ||
      path == serverSelect ||
      path == server ||
      path == login;

  static String seerrBrowseWith({
    required String filterId,
    required String filterName,
    required String mediaType,
    required String filterType,
  }) {
    return Uri(
      path: '/seerr/browse',
      queryParameters: {
        'filterId': filterId,
        'filterName': filterName,
        'mediaType': mediaType,
        'filterType': filterType,
      },
    ).toString();
  }
}
