import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/viewmodels/seerr_discover_view_model.dart';
import '../../widgets/offline_aware_image.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/row_data_source.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/vjod/vjod_collection_service.dart';
import '../../../data/services/vjod/vjod_collections.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/top_toolbar.dart';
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

/// The mock-up's muted tile colours, picked by name so a tile keeps its
/// colour from one visit to the next.
const _tileHues = [
  Color(0xFF3A2A2A),
  Color(0xFF26313B),
  Color(0xFF2F3A2C),
  Color(0xFF3B3326),
  Color(0xFF2D2A3A),
  Color(0xFF3A2632),
  Color(0xFF243534),
  Color(0xFF33302A),
  Color(0xFF2A3240),
  Color(0xFF3D2B23),
];

Color _tileHue(String key) {
  var h = 0;
  for (final unit in key.codeUnits) {
    h = (h * 31 + unit) & 0xFFFFFFFF;
  }
  return _tileHues[h % _tileHues.length];
}

/// Explorer: every VJOD collection, family by family, each one the whole
/// catalogue (what the server holds first, the rest a press away from being
/// asked for), then the server's own palmarès and sagas.
class ExplorerScreen extends StatefulWidget {
  const ExplorerScreen({super.key});

  @override
  State<ExplorerScreen> createState() => _ExplorerScreenState();
}

class _ExplorerScreenState extends State<ExplorerScreen> {

  @override
  void dispose() {
    _tabScroll.dispose();
    super.dispose();
  }

  late final ScrollController _tabScroll = TabScrollMemory.controller('explorer');
  List<AggregatedItem> _palmares = const [];
  List<AggregatedItem> _sagas = const [];

  /// Server sections opened in full with their Tout voir tile.
  final Set<String> _expanded = {};

  /// VJOD 5.33 : a picture behind each ambiance and theme tile, as the
  /// platforms have their logo: the backdrop of the collection's first title.
  ///
  /// VJOD 5.42 : gardées pour la session et sur l'appareil (une journée),
  /// pour que les tuiles aient leur image dès l'ouverture : avant, Explorer
  /// redemandait toutes les images à Seerr à chaque visite (3,5 s sur le
  /// Fold).
  static final Map<String, String> _artMemory = {};
  static DateTime? _artFetchedAt;
  static const _artKey = 'vjod_explorer_art';
  final Map<String, String> _art = {..._artMemory};

  @override
  void initState() {
    super.initState();
    unawaited(_loadServerCollections());
    unawaited(_restoreArtThenLoad());
  }

  Future<void> _restoreArtThenLoad() async {
    final now = DateTime.now();
    if (_artFetchedAt != null && now.difference(_artFetchedAt!) < const Duration(hours: 12)) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_artKey);
      if (raw != null && _artMemory.isEmpty) {
        final j = jsonDecode(raw);
        if (j is Map && j['art'] is Map) {
          final saved = {for (final e in (j['art'] as Map).entries) '${e.key}': '${e.value}'};
          _artMemory.addAll(saved);
          if (mounted) setState(() => _art.addAll(saved));
          final at = DateTime.tryParse('${j['at']}');
          if (at != null && now.difference(at) < const Duration(hours: 24)) {
            _artFetchedAt = at;
            return;
          }
        }
      }
    } catch (_) {}
    await _loadArt();
    _artFetchedAt = DateTime.now();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_artKey, jsonEncode({'at': _artFetchedAt!.toIso8601String(), 'art': _artMemory}));
    } catch (_) {}
  }

  Future<void> _loadArt() async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return;
      final now = DateTime.now();
      final todo = [
        for (final c in vjodCollections)
          if (c.inSeason(now) && _logoFor(c) == null && c.family != VjodFamily.ready) c,
      ];
      // Four at a time: a weak TV keeps answering while they come.
      for (var i = 0; i < todo.length; i += 4) {
        final batch = todo.skip(i).take(4).toList();
        final pages = await Future.wait([
          for (final c in batch)
            VjodCollectionService.fetchPage(repo, c).catchError((Object _) => null),
        ]);
        if (!mounted) return;
        final found = <String, String>{};
        for (final (j, page) in pages.indexed) {
          for (final item in page?.results ?? const <SeerrDiscoverItem>[]) {
            final b = item.backdropPath;
            if (b != null && b.isNotEmpty) {
              found[batch[j].id] = 'https://image.tmdb.org/t/p/w780$b';
              break;
            }
          }
        }
        _artMemory.addAll(found);
        if (found.isNotEmpty) setState(() => _art.addAll(found));
      }
    } catch (e) {
      debugPrint('[Explorer] Images des tuiles : $e');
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
        if (_replacedSmartLists.contains(name.toLowerCase().trim())) continue;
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
    final l10n = AppLocalizations.of(context);
    final french = l10n.localeName.startsWith('fr');
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final width = MediaQuery.sizeOf(context).width;
    final s = isMobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
    final navbarIsTop =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0))
        : 0.0;
    final left = isMobile ? 16.0 : 64 * s;
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;
    final now = DateTime.now();

    // Two tiles a row on a phone, five on a TV, as in the mock-up.
    final gap = isMobile ? 12.0 : 16 * s;
    final columns = isMobile ? 2 : 5;
    final tileW = ((width - 2 * left - (columns - 1) * gap) / columns)
        .floorToDouble();
    final tileH = isMobile ? 96.0 : 128 * s;

    var first = true;
    bool takeFirst() {
      final was = first;
      first = false;
      return was && PlatformDetection.isTV;
    }

    Widget sectionTitle(String text) => Padding(
      padding: EdgeInsets.only(top: 30 * s, bottom: 14 * s),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: vjodInk.withValues(alpha: 0.7),
          fontSize: 15 * s,
          fontWeight: FontWeight.w700,
          letterSpacing: 2,
        ),
      ),
    );

    final children = <Widget>[];

    // On a phone Bientôt has no tab of its own: it opens Explorer, where it
    // is seen without scrolling.
    if (TopToolbar.vjodNarrow(context)) {
      children.add(
        Padding(
          padding: EdgeInsets.only(top: 6 * s),
          child: _ExplorerTile(
            width: width - 2 * left,
            height: tileH * 0.75,
            scale: s,
            color: vjodRed,
            title: l10n.vjodTabSoon,
            autofocus: takeFirst(),
            onTap: () => context.push(Destinations.bientot),
          ),
        ),
      );
    }

    for (final family in VjodFamily.values) {
      final collections = [
        for (final c in vjodCollections)
          if (c.family == family && c.inSeason(now)) c,
      ];
      if (collections.isEmpty) continue;
      children
        ..add(sectionTitle(vjodFamilyTitle(family, french)))
        ..add(
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final c in collections)
                _ExplorerTile(
                  width: tileW,
                  height: tileH,
                  scale: s,
                  color: _logoFor(c) != null
                      ? const Color(0xFF1C1D22)
                      : _tileHue(c.id),
                  chip: family == VjodFamily.ready
                      ? vjodFamilyTitle(family, french)
                      : null,
                  title: c.title(french),
                  logoUrl: _logoFor(c),
                  imageUrl: _art[c.id],
                  autofocus: takeFirst(),
                  onTap: () => _openCollection(c, french),
                ),
            ],
          ),
        );
    }

    // A server can hold dozens of sagas: two lines of them, then a tile
    // that opens the rest in place, so the remote isn't held down to reach
    // the end of Explorer.
    final shortList = columns * 2 - 1;
    void serverSection(String title, List<AggregatedItem> all) {
      if (all.isEmpty) return;
      final expanded = _expanded.contains(title) || all.length <= shortList + 1;
      final items = expanded ? all : all.take(shortList).toList();
      children
        ..add(sectionTitle(title))
        ..add(
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final item in items)
                _ExplorerTile(
                  width: tileW,
                  height: tileH,
                  scale: s,
                  color: _tileHue(item.name),
                  title: item.name,
                  autofocus: takeFirst(),
                  onTap: () => _openServerCollection(item),
                ),
              if (!expanded)
                _ExplorerTile(
                  width: tileW,
                  height: tileH,
                  scale: s,
                  color: const Color(0xFF24252B),
                  title: french
                      ? 'Tout voir (${all.length})'
                      : 'See all (${all.length})',
                  autofocus: false,
                  onTap: () => setState(() => _expanded.add(title)),
                ),
            ],
          ),
        );
    }

    serverSection(french ? 'Palmarès' : 'Awards & top lists', _palmares);
    serverSection('Sagas & collections', _sagas);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('EXPLORER', style: vjodDisplay(56 * s)),
          SizedBox(height: 8 * s),
          Text(
            french
                ? 'Coche verte : disponible. + rouge : à demander, prêt en une dizaine de minutes.'
                : 'Green tick: available. Red +: to request, ready in about ten minutes.',
            style: TextStyle(
              color: vjodInk.withValues(alpha: 0.65),
              fontSize: 17 * s,
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        Expanded(
          child: ListView(
            controller: _tabScroll,
            padding: EdgeInsets.fromLTRB(left, 0, left, 48),
            children: children,
          ),
        ),
      ],
    );
  }
}

class _ExplorerTile extends StatelessWidget {
  final double width;
  final double height;
  final double scale;
  final Color color;
  final String? chip;
  final String title;
  final bool autofocus;
  final VoidCallback onTap;

  /// A studio's or a service's logo, drawn in place of the name.
  final String? logoUrl;

  /// A picture behind the name (ambiances and themes).
  final String? imageUrl;

  const _ExplorerTile({
    required this.width,
    required this.height,
    required this.scale,
    required this.color,
    required this.title,
    required this.autofocus,
    required this.onTap,
    this.chip,
    this.logoUrl,
    this.imageUrl,
  });

  Widget _nameText(double s) => Text(
    title.toUpperCase(),
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: vjodDisplay(24 * s).copyWith(height: 1.05),
  );

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: width,
        height: height,
        padding: imageUrl != null && logoUrl == null ? EdgeInsets.zero : EdgeInsets.all(14 * s),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: color,
          boxShadow: vjodFocusRing(s, on: focused),
        ),
        child: logoUrl != null
            ? Padding(
                padding: EdgeInsets.all(10 * s),
                child: OfflineAwareImage(
                  imageUrl: logoUrl!,
                  fit: BoxFit.contain,
                  errorWidget: (_, _, _) =>
                      Align(alignment: Alignment.bottomLeft, child: _nameText(s)),
                ),
              )
            : imageUrl != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  OfflineAwareImage(imageUrl: imageUrl!, fit: BoxFit.cover),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xE60B0B0D), Color(0x330B0B0D)],
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.all(14 * s),
                    child: Align(alignment: Alignment.bottomLeft, child: _nameText(s)),
                  ),
                ],
              )
            : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (chip != null)
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: 9 * s,
                  vertical: 3 * s,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF7FD6A8).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  chip!,
                  style: TextStyle(
                    color: const Color(0xFF7FD6A8),
                    fontSize: 12 * s,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            else
              const SizedBox.shrink(),
            _nameText(s),
          ],
        ),
      ),
    );
  }
}
