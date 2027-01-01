import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/viewmodels/seerr_discover_view_model.dart';
import '../../../data/models/aggregated_library.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../data/repositories/user_views_repository.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/row_data_source.dart';
import '../../../data/services/vjod/vjod_collection_service.dart';
import '../../../data/services/vjod/vjod_collections.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/game_library.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_rayon_art.dart';
import '../../layout/screen_form.dart';
import '../../navigation/destinations.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart' show bottomNavContentPadding;
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_rayon_tile.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../navigation/tab_scroll_memory.dart';

/// The SmartLists collections that VJOD now draws itself from the whole
/// catalogue. Until they are deleted from the server, Explorer leaves them
/// out so nothing shows twice.
const _replacedSmartLists = {
  'feel good',
  'mode pop-corn',
  'mouchoirs obligatoires',
  'ça retourne le cerveau',
  'nuit blanche',
  'grand spectacle',
  'petit film, grosse claque',
  'soirée en famille',
  'pépites jamais vues',
  'casses & braquages',
  'voyages dans le temps',
  "perdus dans l'espace",
  'fin du monde',
  "dans la tête d'un tueur",
  'mafia & gangsters',
  'évasions',
  'machines & ia',
  "inspiré d'une histoire vraie",
  'à binger ce week-end',
  'épisodes de 30 min',
  'toujours en cours',
  'le meilleur du cinéma français',
  'cinéma russe & soviétique',
  'cinéma coréen & japonais',
};

final _smartMark = RegExp(r'\s*\[smart\]\s*$', caseSensitive: false);

/// Le nom d'une collection, sans la marque « [Smart] » que l'extension du
/// serveur ajoute à celles qu'elle fabrique.
String serverCollectionName(String name) => name.replaceFirst(_smartMark, '');

/// Une collection du serveur qui répète un rayon qu'Explorer montre à la date
/// [now] : Noël et Halloween ne remplacent la leur qu'en saison.
bool repeatsExplorer(String name, DateTime now) {
  final n = serverCollectionName(name).toLowerCase().trim();
  if (_replacedSmartLists.contains(n)) return true;
  return _smartMark.hasMatch(name) &&
      vjodCollections.any(
        (c) => c.inSeason(now) && (c.title(true).toLowerCase() == n || c.title(false).toLowerCase() == n),
      );
}

/// Names that make a server collection a palmarès: awards, top lists,
/// classics.
bool _isPalmares(String name) {
  final n = name.toLowerCase();
  return n.contains('top 250') ||
      n.contains('oscar') ||
      n.contains('cannes') ||
      n.contains('césar') ||
      n.contains('cesar') ||
      n.contains('palmarès') ||
      n.contains('grands classiques');
}

/// Le rayon mis en grand en tête d'Explorer : celui de la saison (Noël,
/// Halloween) quand il y en a un, sinon une ambiance, qui change chaque jour.
VjodCollection vjodRayonDuMoment(DateTime now) {
  for (final c in vjodThemesInSeason(now)) {
    if (c.months.isNotEmpty) return c;
  }
  return vjodAmbianceOfDay(now) ?? vjodThemeOfDay(now);
}

/// Explorer: every VJOD collection, family by family, each one the whole
/// catalogue (what the server holds first, the rest a press away from being
/// asked for), then the server's own palmarès and sagas.
class ExplorerScreen extends StatefulWidget {
  const ExplorerScreen({super.key});

  /// L'adresse d'Explorer ouvert sur les rayons de [family].
  static String routeFor(VjodFamily family) =>
      '${Destinations.explorer}?rayon=${family.name}';

  @override
  State<ExplorerScreen> createState() => _ExplorerScreenState();
}

class _ExplorerScreenState extends State<ExplorerScreen> {

  @override
  void dispose() {
    _tabScroll.dispose();
    _familyFocus.dispose();
    super.dispose();
  }

  late final ScrollController _tabScroll = TabScrollMemory.controller('explorer');
  List<AggregatedItem> _palmares = const [];
  List<AggregatedItem> _sagas = const [];

  /// Les bibliothèques de livres, de BD et de musique, gardées d'une visite à
  /// l'autre pour que leur tuile ne change pas de place à chaque ouverture.
  /// Chaque profil a les siennes.
  static final Map<String, List<AggregatedLibrary>> _booksMusicOf = {};
  late final String _profile = GetIt.instance.isRegistered<MediaServerClient>()
      ? '${GetIt.instance<MediaServerClient>().baseUrl}|${GetIt.instance<MediaServerClient>().userId}'
      : '';
  List<AggregatedLibrary> get _booksMusic => _booksMusicOf[_profile] ?? const [];

  /// Les titres prêts de chaque ambiance, comptés l'une après l'autre.
  final Map<String, ({int ready, bool more})> _ready = {};

  /// La famille demandée par l'adresse (`?rayon=studios`), où s'ouvrir.
  VjodFamily? _family;
  bool _addressRead = false;
  final _familyKey = GlobalKey();
  final _familyFocus = FocusNode(debugLabel: 'explorerFamily');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_addressRead) return;
    _addressRead = true;
    final asked = GoRouterState.of(context).uri.queryParameters['rayon'];
    for (final f in VjodFamily.values) {
      // Les premiers rayons sont déjà en haut.
      if (f.name == asked && f != VjodFamily.ready) _family = f;
    }
    if (_family == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tabScroll.hasClients) return;
      _tabScroll.jumpTo(0);
      _revealFamily();
    });
  }

  /// Descend d'un écran à la fois : la liste ne construit que ce qu'elle
  /// montre, et la famille n'existe qu'une fois proche.
  void _revealFamily() {
    if (!mounted || !_tabScroll.hasClients) return;
    final title = _familyKey.currentContext;
    if (title != null) {
      unawaited(Scrollable.ensureVisible(title));
      // Ses rayons n'existent qu'à l'image suivante.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && PlatformDetection.isTV) _familyFocus.requestFocus();
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    final position = _tabScroll.position;
    if (position.pixels >= position.maxScrollExtent) return;
    _tabScroll.jumpTo(
      (position.pixels + position.viewportDimension).clamp(
        0.0,
        position.maxScrollExtent,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealFamily());
  }

  /// Server sections opened in full with their Tout voir tile.
  final Set<String> _expanded = {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadServerCollections());
    unawaited(_loadBooksMusic());
    WidgetsBinding.instance.addPostFrameCallback((_) => _countReady());
  }

  Future<void> _loadBooksMusic() async {
    if (!GetIt.instance.isRegistered<UserViewsRepository>()) return;
    try {
      final views = await GetIt.instance<UserViewsRepository>().getUserViews();
      final found = [
        for (final lib in views)
          if (const {'books', 'audiobooks', 'music'}
                  .contains(lib.collectionType.toLowerCase()) &&
              !isGameLibrary(lib.id, lib.collectionType, lib.name))
            lib,
      ];
      if (mounted) setState(() => _booksMusicOf[_profile] = found);
    } catch (e) {
      debugPrint('[Explorer] Livres et musique : $e');
    }
  }

  /// Une seule bibliothèque s'ouvre tout de suite ; plusieurs, on choisit.
  Future<void> _openBooksMusic(String title) async {
    var lib = _booksMusic.first;
    if (_booksMusic.length > 1) {
      final id = await showVjodActionSheet(
        context,
        title: title,
        actions: [
          for (final l in _booksMusic)
            VjodSheetAction(
              l.id,
              switch (l.collectionType.toLowerCase()) {
                'music' => Icons.album_outlined,
                'audiobooks' => Icons.headphones_outlined,
                _ => Icons.menu_book_outlined,
              },
              l.name,
            ),
        ],
      );
      if (id == null || !mounted) return;
      lib = _booksMusic.firstWhere((l) => l.id == id);
    }
    unawaited(
      context.push(
        libraryRoute(lib.id, lib.collectionType, lib.name, serverId: lib.serverId),
      ),
    );
  }

  /// Compte les titres prêts des ambiances, une à la fois pour ne pas gêner
  /// l'écran. Un compte raté laisse sa tuile sans nombre, jamais un zéro faux.
  Future<void> _countReady() async {
    final di = GetIt.instance;
    if (!mounted ||
        !di.isRegistered<SeerrRepository>() ||
        !di.isRegistered<PluginSyncService>() ||
        !di<PluginSyncService>().seerrAvailable) {
      return;
    }
    final now = DateTime.now();
    try {
      final repo = await di.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      var misses = 0;
      for (final c in vjodCollections) {
        if (c.family != VjodFamily.ambiances || !c.inSeason(now)) continue;
        if (!mounted) return;
        final ({int ready, bool more})? count;
        try {
          count = await VjodCollectionService.readyCount(repo, c);
        } catch (e) {
          debugPrint('[Explorer] ${c.id} non compté : $e');
          // Une ambiance ratée n'arrête pas les autres ; deux de suite, c'est
          // Seerr qui ne répond plus.
          if (++misses == 2) return;
          continue;
        }
        misses = 0;
        if (!mounted) return;
        if (count case final titles? when titles.ready > 0) {
          setState(() => _ready[c.id] = titles);
        }
      }
    } catch (e) {
      debugPrint('[Explorer] Titres prêts non comptés : $e');
    }
  }

  /// The studio's or the service's logo, from Seerr's own lists.
  static String? _logoFor(VjodCollection c) {
    final studio = c.query.studio;
    if (studio != null) {
      for (final st in SeerrDiscoverViewModel.popularStudios) {
        if (st.id == studio) return st.logoPath;
      }
    }
    final network = c.query.network;
    if (network != null) {
      for (final n in SeerrDiscoverViewModel.popularNetworks) {
        if (n.id == network) return n.logoPath;
      }
    }
    return null;
  }

  Future<void> _loadServerCollections() async {
    try {
      final client = GetIt.instance<MediaServerClient>();
      final all = await RowDataSource(client).loadBoxSets(client.baseUrl);
      final palmares = <AggregatedItem>[];
      final sagas = <AggregatedItem>[];
      for (final item in all) {
        final name = item.name;
        if (repeatsExplorer(name, DateTime.now())) continue;
        (_isPalmares(name) ? palmares : sagas).add(item);
      }
      if (!mounted) return;
      setState(() {
        _palmares = palmares;
        _sagas = sagas;
      });
    } catch (e) {
      debugPrint('[Explorer] Server collections failed: $e');
    }
  }

  void _openCollection(VjodCollection c, bool french) {
    context.push(
      Destinations.seerrBrowseWith(
        filterId: c.id,
        filterName: c.title(french),
        mediaType: c.query.mediaType,
        filterType: vjodFilterType,
      ),
    );
  }

  void _openServerCollection(AggregatedItem item) {
    context.push(Destinations.item(item.id, serverId: item.serverId));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.explorer,
        child: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: VjodExplorerGlow()),
        // La place vraiment libre : le menu de côté du Fold ouvert en prend.
        LayoutBuilder(
          builder: (context, box) => _buildRayons(context, box.maxWidth),
        ),
      ],
    );
  }

  Widget _buildRayons(BuildContext context, double width) {
    final l10n = AppLocalizations.of(context);
    final french = l10n.localeName.startsWith('fr');
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final form = ScreenForm.of(context);
    // La toile de la télé fait 1150 de large (tv_ui_scale.dart).
    final s = isMobile ? 0.9 : (width / 1150).clamp(0.7, 1.4);
    final navbarIsTop =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0))
        : 0.0;
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;
    final now = DateTime.now();

    // L'anneau est dans la tuile : les marges et les écarts le retirent.
    final ring = VjodRayonTile.ringOf(s);
    final edge = (isMobile ? 16.0 : 58 * s) - ring;
    final gap = (isMobile ? 12.0 : 18 * s) - 2 * ring;
    final inner = width - 2 * edge;
    final tileW = switch (form) {
      ScreenForm.large => width * 0.215,
      ScreenForm.unfolded => (width * 0.3).clamp(200.0, 270.0),
      ScreenForm.phone || ScreenForm.cover => width * 0.52,
    };
    final tileH = tileW * 9 / 16 + ring;

    Widget padded(Widget child) => Padding(
      padding: EdgeInsets.symmetric(horizontal: edge),
      child: child,
    );

    Widget sectionTitle(String text, {Key? key}) => Padding(
      key: key,
      padding: EdgeInsets.fromLTRB(edge + ring, 22 * s, edge + ring, 6 * s),
      child: Text(
        text,
        style: TextStyle(
          color: vjodInk,
          fontSize: 22 * s,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    VjodRayonTile collectionTile(
      VjodCollection c, {
      double? w,
      double? h,
      bool large = false,
      bool autofocus = false,
      FocusNode? focusNode,
    }) => VjodRayonTile(
      width: w ?? tileW,
      height: h ?? tileH,
      scale: s,
      title: c.title(french),
      subtitle: large ? (french ? 'Le rayon du moment' : 'Shelf of the moment') : null,
      art: vjodCollectionArt(c.id),
      logoUrl: _logoFor(c),
      large: large,
      ready: switch (_ready[c.id]) {
        (:final ready, :final more) => '$ready${more ? '+' : ''}',
        null => null,
      },
      readyLabel: switch (_ready[c.id]) {
        (:final ready, :final more) =>
          french
              ? '${more ? 'au moins ' : ''}$ready ${ready > 1 ? 'titres prêts' : 'titre prêt'}'
              : '${more ? 'at least ' : ''}$ready ready to play',
        null => null,
      },
      autofocus: autofocus,
      focusNode: focusNode,
      onTap: () => _openCollection(c, french),
    );

    final moment = vjodRayonDuMoment(now);
    List<VjodCollection> of(VjodFamily family) => [
      for (final c in vjodCollections)
        if (c.family == family && c.id != moment.id && c.inSeason(now)) c,
    ];

    VjodRayonTile allGenres(double w, double h) => VjodRayonTile(
      width: w,
      height: h,
      scale: s,
      title: l10n.allGenres,
      art: vjodAllGenresArt,
      onTap: () => context.push(Destinations.allGenres),
    );
    final booksTitle = french ? 'Livres, BD et musique' : 'Books, comics and music';

    final children = <Widget>[
      padded(
        _firstBlock(
          width: inner,
          gap: gap,
          beside: form == ScreenForm.large || form == ScreenForm.unfolded,
          big: (w, h) => collectionTile(
            moment,
            w: w,
            h: h,
            large: true,
            autofocus: PlatformDetection.isTV && _family == null,
          ),
          small: [
            // VJOD 5.45 : Bientôt n'a plus d'onglet nulle part ; son
            // calendrier complet s'ouvre d'ici, en tête, sans défiler.
            (w, h) => VjodRayonTile(
              width: w,
              height: h,
              scale: s,
              title: l10n.vjodTabSoon,
              icon: Icons.calendar_month_outlined,
              onTap: () => context.push(Destinations.bientot),
            ),
            // Avec des livres ou de la musique, « Tous les genres » passe au
            // bout des thèmes.
            if (_booksMusic.isEmpty)
              allGenres
            else
              (w, h) => VjodRayonTile(
                width: w,
                height: h,
                scale: s,
                title: booksTitle,
                art: vjodBooksMusicArt,
                onTap: () => _openBooksMusic(booksTitle),
              ),
            for (final c in of(VjodFamily.ready))
              (w, h) => collectionTile(c, w: w, h: h),
          ],
        ),
      ),
    ];

    for (final family in VjodFamily.values) {
      if (family == VjodFamily.ready) continue;
      final collections = of(family);
      if (collections.isEmpty) continue;
      children
        ..add(
          sectionTitle(
            vjodFamilyTitle(family, french),
            key: family == _family ? _familyKey : null,
          ),
        )
        ..add(
          SizedBox(
            height: tileH,
            child: ListView.separated(
              key: PageStorageKey('explorer-${family.name}'),
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: edge),
              itemCount:
                  collections.length +
                  (family == VjodFamily.themes && _booksMusic.isNotEmpty ? 1 : 0),
              separatorBuilder: (_, _) => SizedBox(width: gap),
              itemBuilder: (_, i) => i == collections.length
                  ? allGenres(tileW, tileH)
                  : collectionTile(
                      collections[i],
                      focusNode: i == 0 && family == _family ? _familyFocus : null,
                    ),
            ),
          ),
        );
    }

    // A server can hold dozens of sagas: two lines of them, then a tile
    // that opens the rest in place, so the remote isn't held down to reach
    // the end of Explorer.
    final columns = ((inner + gap) / (tileW + gap)).floor().clamp(1, 8);
    final gridW = (inner - (columns - 1) * gap) / columns;
    final shortList = columns * 2 - 1;
    void serverSection(String title, List<AggregatedItem> all) {
      if (all.isEmpty) return;
      final expanded = _expanded.contains(title) || all.length <= shortList + 1;
      final items = expanded ? all : all.take(shortList).toList();
      children
        ..add(sectionTitle(title))
        ..add(
          padded(
            Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final item in items)
                  VjodRayonTile(
                    width: gridW,
                    height: tileH * 0.7,
                    scale: s,
                    title: serverCollectionName(item.name),
                    onTap: () => _openServerCollection(item),
                  ),
                if (!expanded)
                  VjodRayonTile(
                    width: gridW,
                    height: tileH * 0.7,
                    scale: s,
                    title: french
                        ? 'Tout voir (${all.length})'
                        : 'See all (${all.length})',
                    onTap: () => setState(() => _expanded.add(title)),
                  ),
              ],
            ),
          ),
        );
    }

    serverSection(french ? 'Palmarès' : 'Awards & top lists', _palmares);
    serverSection('Sagas & collections', _sagas);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(edge + ring, top, edge + ring, 8 * s),
          child: Text('EXPLORER', style: vjodDisplay(42 * s)),
        ),
        Expanded(
          child: Builder(
            builder: (context) => ListView(
              controller: _tabScroll,
              padding: EdgeInsets.only(bottom: bottomNavContentPadding(context, 48)),
              children: children,
            ),
          ),
        ),
      ],
    );
  }

  /// Le grand rayon et les quatre petits : côte à côte sur un écran large,
  /// l'un sous les autres sur un téléphone ou le Fold fermé.
  Widget _firstBlock({
    required double width,
    required double gap,
    required bool beside,
    required Widget Function(double w, double h) big,
    required List<Widget Function(double w, double h)> small,
  }) {
    if (!beside) {
      final w = (width - gap) / 2;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          big(width, width * 0.5),
          SizedBox(height: gap),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (final t in small) t(w, w * 9 / 16)],
          ),
        ],
      );
    }
    final w = (width - 2 * gap) / 4;
    final h = w * 9 / 16;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        big(2 * w, 2 * h + gap),
        SizedBox(width: gap),
        SizedBox(
          width: 2 * w + gap,
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (final t in small) t(w, h)],
          ),
        ),
      ],
    );
  }
}
