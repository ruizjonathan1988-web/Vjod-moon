import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/requestz/requestz_client.dart';
import '../../../data/services/requestz/requestz_models.dart';
import '../../../preference/requestz_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../widgets/horizontal_scroll_section.dart';
import '../../widgets/media_card.dart';
import '../../widgets/seerr/seerr_status_dot.dart';
import '../../widgets/seerr/seerr_text_field.dart';
import '../settings/requestz_config_screen.dart';
import 'game_request_detail_screen.dart';

/// « Demander un jeu » : l'équivalent de Découvrir (Seerr) pour les jeux.
///
/// Même présentation que Seerr dans VJOD : le jeu sélectionné en grand fond,
/// son nom et son résumé au-dessus, puis des rangées d'affiches (Mes
/// demandes, Populaires, Sorties récentes) avec les mêmes pastilles d'état.
/// Une recherche remplace les rangées par une grille d'affiches. Chaque
/// affiche ouvre la fiche du jeu, avec son bouton « Demander ».
class GameRequestsScreen extends StatefulWidget {
  const GameRequestsScreen({super.key, this.client, this.prefs});

  /// Pour les tests ; sinon ceux de l'appli.
  final RequestzClient? client;
  final RequestzPreferences? prefs;

  @override
  State<GameRequestsScreen> createState() => _GameRequestsScreenState();
}

class _GameRequestsScreenState extends State<GameRequestsScreen> {
  late final RequestzClient _client =
      widget.client ?? GetIt.instance<RequestzClient>();
  late final RequestzPreferences? _prefs =
      widget.prefs ??
      (GetIt.instance.isRegistered<RequestzPreferences>()
          ? GetIt.instance<RequestzPreferences>()
          : null);

  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  int _searchSeq = 0;
  String _lastQuery = '';

  List<RequestzRequest> _requests = const [];
  List<RequestzGame> _popular = const [];
  List<RequestzGame> _recent = const [];
  List<RequestzGame> _results = const [];
  Map<String, RequestzKnownGame> _known = const {};

  bool _loading = false;
  bool _searching = false;
  String? _error;
  String? _searchError;
  String? _lastError;

  RequestzGame? _selected;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
    _known = _prefs?.knownGames ?? const {};
    if (_client.isConfigured) unawaited(_loadAll());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query
      ..removeListener(_onQueryChanged)
      ..dispose();
    super.dispose();
  }

  // ── Données ──────────────────────────────────────────────────────────

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // Chaque rangée se charge seule : une qui échoue ne vide pas les autres.
    final results = await Future.wait([
      _guard(_client.myRequests),
      _guard(_client.popular),
      _guard(_client.recent),
    ]);
    if (!mounted) return;
    final requests = results[0] as List<RequestzRequest>?;
    final popular = results[1] as List<RequestzGame>?;
    final recent = results[2] as List<RequestzGame>?;
    setState(() {
      _loading = false;
      _requests = requests ?? _requests;
      _popular = popular ?? _popular;
      _recent = recent ?? _recent;
      if (requests == null && popular == null && recent == null) {
        _error = _lastError ?? 'G.G. Requestz est injoignable.';
      }
      _selected ??= _popular.firstOrNull ?? _recent.firstOrNull;
    });
    _remember([..._popular, ..._recent]);
  }

  Future<Object?> _guard(Future<Object?> Function() call) async {
    try {
      return await call();
    } on RequestzException catch (error) {
      _lastError = error.message;
      return null;
    }
  }

  Future<void> _refreshRequests() async {
    final list = await _guard(_client.myRequests) as List<RequestzRequest>?;
    if (!mounted || list == null) return;
    setState(() => _requests = list);
  }

  void _remember(Iterable<RequestzGame> games) {
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(
      prefs
          .rememberGames([
            for (final game in games)
              (
                title: game.title,
                igdbId: game.igdbId,
                coverUrl: game.posterUrl,
              ),
          ])
          .then((_) {
            if (mounted) setState(() => _known = prefs.knownGames);
          })
          .catchError((Object _) {}),
    );
  }

  void _onQueryChanged() {
    final text = _query.text.trim();
    if (text == _lastQuery) return;
    _lastQuery = text;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _search);
    setState(() {});
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final text = _query.text.trim();
    final seq = ++_searchSeq;
    if (text.length < 2) {
      setState(() {
        _results = const [];
        _searchError = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final found = await _client.search(text, perPage: 30);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = found;
        if (found.isNotEmpty) _selected = found.first;
      });
      _remember(found);
    } on RequestzException catch (error) {
      if (!mounted || seq != _searchSeq) return;
      setState(() => _searchError = error.message);
    } finally {
      if (mounted && seq == _searchSeq) setState(() => _searching = false);
    }
  }

  /// La demande encore suivie pour ce titre (la liste des demandes ne donne
  /// pas l'identifiant IGDB : on rapproche par le titre).
  RequestzRequest? _requestFor(String title) {
    final key = requestzTitleKey(title);
    for (final request in _requests) {
      if (request.status == RequestzStatus.cancelled) continue;
      if (requestzTitleKey(request.title) == key) return request;
    }
    return null;
  }

  /// Une demande vue comme un jeu, avec l'affiche et l'id dont on se souvient.
  RequestzGame _gameOf(RequestzRequest request) {
    final known = _known[requestzTitleKey(request.title)];
    return RequestzGame(
      igdbId: known?.igdbId ?? '',
      title: request.title,
      coverUrl: known?.coverUrl,
      platforms: request.platforms,
    );
  }

  // ── Actions ──────────────────────────────────────────────────────────

  Future<void> _open(RequestzGame game) async {
    if (game.igdbId.isEmpty) {
      // Demande faite ailleurs que dans VJOD : on retrouve le jeu par son nom.
      _query.text = game.title;
      await _search();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GameRequestDetailScreen(
          game: game,
          client: _client,
          prefs: _prefs,
        ),
      ),
    );
    if (mounted) unawaited(_refreshRequests());
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const RequestzConfigScreen()),
    );
    if (!mounted) return;
    setState(() {});
    if (_client.isConfigured) unawaited(_loadAll());
  }

  void _select(RequestzGame game) {
    if (_selected?.igdbId == game.igdbId && _selected?.title == game.title) {
      return;
    }
    setState(() => _selected = game);
  }

  // ── Affichage ────────────────────────────────────────────────────────

  bool get _compact =>
      !PlatformDetection.isTV &&
      (PlatformDetection.useMobileUi || MediaQuery.sizeOf(context).width < 600);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: const Text('Demander un jeu'),
        actions: [
          IconButton(
            tooltip: 'Réglages G.G. Requestz',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: _client.isConfigured ? _buildDiscover() : _buildNotConfigured(),
    );
  }

  Widget _buildNotConfigured() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sports_esports_outlined,
              size: 56,
              color: AppColorScheme.onSurface.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 16),
            const Text(
              'Pour demander des jeux, relie d’abord ton serveur G.G. Requestz.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton(
              autofocus: true,
              onPressed: _openSettings,
              child: const Text('Relier G.G. Requestz'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiscover() {
    final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final searchMode = _query.text.trim().length >= 2;
    final selected = _selected;
    return Stack(
      fit: StackFit.expand,
      children: [
        FullscreenBackdropSwitcher(
          imageUrl: selected?.backdropUrl,
          duration: const Duration(milliseconds: 600),
          fadeInDuration: Duration.zero,
        ),
        const _GradientScrim(),
        Padding(
          padding: EdgeInsets.only(top: top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: _compact ? 16 : 48,
                  vertical: 4,
                ),
                child: SeerrTextField(
                  controller: _query,
                  hint: 'Chercher un jeu',
                  onSubmitted: (_) => _search(),
                ),
              ),
              if (!_compact)
                _InfoPanel(
                  game: selected,
                  status: selected == null
                      ? null
                      : _requestFor(selected.title)?.status,
                ),
              Expanded(child: searchMode ? _buildResults() : _buildRows()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _card(RequestzGame game, {bool autofocus = false}) {
    final seerrStatus = _requestFor(game.title)?.status.seerrMediaStatus;
    return MediaCard(
      title: game.title,
      subtitle: game.year?.toString(),
      imageUrl: game.posterUrl,
      width: _compact ? 110 : 130,
      aspectRatio: 2 / 3,
      itemType: 'Game',
      autofocus: autofocus,
      onTap: () => _open(game),
      onFocus: () => _select(game),
      onHoverStart: () => _select(game),
      overlayOccupiesTopLeft: seerrStatus != null,
      imageOverlays: [
        if (seerrStatus != null)
          Positioned(
            top: 6,
            left: 6,
            child: SeerrStatusTag(status: seerrStatus),
          ),
      ],
    );
  }

  Widget _row(String title, List<RequestzGame> games, {bool first = false}) {
    final side = _compact ? 16.0 : 48.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: HorizontalScrollSection(
        title: title,
        headerPadding: EdgeInsets.symmetric(horizontal: side),
        builder: (context, controller) => SizedBox(
          height: _compact ? 248 : 280,
          child: ListView.separated(
            controller: controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: side, vertical: 8),
            itemCount: games.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) => _card(
              games[index],
              autofocus: first && index == 0 && PlatformDetection.isTV,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRows() {
    if (_loading && _popular.isEmpty && _recent.isEmpty && _requests.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return _MessageView(text: _error!, onRetry: _loadAll);
    }
    final mine = [
      for (final request in _requests)
        if (request.status != RequestzStatus.cancelled) _gameOf(request),
    ];
    final rows = <Widget>[
      if (mine.isNotEmpty) _row('Mes demandes', mine, first: true),
      if (_popular.isNotEmpty)
        _row('Populaires', _popular, first: mine.isEmpty),
      if (_recent.isNotEmpty)
        _row(
          'Sorties récentes',
          _recent,
          first: mine.isEmpty && _popular.isEmpty,
        ),
    ];
    if (rows.isEmpty) {
      return const _MessageView(
        text: 'Cherche un jeu ci-dessus pour le demander.',
      );
    }
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 32),
        children: rows,
      ),
    );
  }

  Widget _buildResults() {
    if (_searching && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_searchError != null) {
      return _MessageView(text: _searchError!, onRetry: _search);
    }
    if (_results.isEmpty) {
      return const _MessageView(text: 'Aucun jeu trouvé.');
    }
    final side = _compact ? 16.0 : 48.0;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(side, 12, side, 32),
      child: Wrap(
        spacing: 14,
        runSpacing: 18,
        children: [for (final game in _results) _card(game)],
      ),
    );
  }
}

/// Le dégradé de Découvrir : le fond reste lisible sous le texte.
class _GradientScrim extends StatelessWidget {
  const _GradientScrim();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColorScheme.scrim.withValues(alpha: 0.8),
            AppColorScheme.scrim.withValues(alpha: 0.33),
            AppColorScheme.scrim.withValues(alpha: 0.87),
          ],
          stops: const [0.0, 0.25, 0.6],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// Le panneau de Découvrir : nom, note, année, plateformes et résumé du jeu
/// sélectionné.
class _InfoPanel extends StatelessWidget {
  const _InfoPanel({required this.game, this.status});

  final RequestzGame? game;
  final RequestzStatus? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bodySmall = theme.textTheme.bodySmall;
    final summaryHeight = (bodySmall?.fontSize ?? 12) * 1.4 * 3 + 8.0;
    final g = game;
    if (g == null) return SizedBox(height: 70 + summaryHeight);
    final shadows = [
      Shadow(
        blurRadius: 4,
        color: AppColorScheme.scrim.withValues(alpha: 0.54),
      ),
    ];
    final secondary = AppColorScheme.onSurface.withValues(alpha: 0.7);
    final meta = [
      if (g.year != null) '${g.year}',
      if (g.platforms.isNotEmpty) g.platforms.take(3).join(', '),
      if (status != null) status!.label,
    ].join('   ·   ');
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Padding(
        key: ValueKey('${g.igdbId}/${g.title}'),
        padding: const EdgeInsets.fromLTRB(48, 12, 48, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              g.title,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: AppColorScheme.onSurface,
                fontWeight: FontWeight.bold,
                shadows: shadows,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                if (g.rating != null) ...[
                  const Icon(Icons.star, size: 16, color: AppColors.orange500),
                  const SizedBox(width: 4),
                  Text(
                    g.rating!.toStringAsFixed(1),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: secondary,
                      shadows: shadows,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Flexible(
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: secondary,
                      shadows: shadows,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: summaryHeight,
              child: g.summary.isEmpty
                  ? const SizedBox.shrink()
                  : Text(
                      g.summary,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: bodySmall?.copyWith(
                        color: AppColorScheme.onSurface.withValues(alpha: 0.8),
                        shadows: shadows,
                        height: 1.4,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({required this.text, this.onRetry});

  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onRetry,
                child: const Text('Réessayer'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
