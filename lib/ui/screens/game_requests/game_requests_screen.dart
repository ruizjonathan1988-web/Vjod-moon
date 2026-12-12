import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/game_requests/game_request_models.dart';
import '../../../data/services/game_requests/seerrng_games_client.dart';
import '../../../preference/game_requests_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../widgets/horizontal_scroll_section.dart';
import '../../widgets/media_card.dart';
import '../../widgets/seerr/seerr_status_dot.dart';
import '../../widgets/seerr/seerr_text_field.dart';
import '../settings/game_requests_config_screen.dart';
import 'game_request_detail_screen.dart';

/// « Demander un jeu » : l'équivalent de Découvrir (Seerr) pour les jeux.
///
/// Même présentation que Seerr dans VJOD : le jeu sélectionné en grand fond,
/// son nom et son résumé au-dessus, puis des rangées d'affiches (Demandes,
/// Populaires) avec les mêmes pastilles d'état. Une rangée de consoles en
/// haut choisit pour quelle console on cherche et on demande. Une recherche
/// remplace les rangées par une grille d'affiches. Chaque affiche ouvre la
/// fiche du jeu, avec son bouton « Demander ».
class GameRequestsScreen extends StatefulWidget {
  const GameRequestsScreen({super.key, this.client, this.prefs});

  /// Pour les tests ; sinon ceux de l'appli.
  final SeerrngGamesClient? client;
  final GameRequestsPreferences? prefs;

  @override
  State<GameRequestsScreen> createState() => _GameRequestsScreenState();
}

class _GameRequestsScreenState extends State<GameRequestsScreen> {
  late final SeerrngGamesClient _client =
      widget.client ?? GetIt.instance<SeerrngGamesClient>();
  late final GameRequestsPreferences? _prefs =
      widget.prefs ??
      (GetIt.instance.isRegistered<GameRequestsPreferences>()
          ? GetIt.instance<GameRequestsPreferences>()
          : null);

  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  int _searchSeq = 0;
  int _popularSeq = 0;
  String _lastQuery = '';

  List<GameSystem> _systems = const [];
  GameSystem? _system;
  List<GameRequest> _requests = const [];
  final Map<String, List<CatalogGame>> _popular = {};
  List<CatalogGame> _results = const [];

  bool _loading = false;
  bool _loadingPopular = false;
  bool _searching = false;
  String? _error;
  String? _searchError;

  CatalogGame? _selected;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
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
    List<GameSystem>? systems;
    List<GameRequest>? requests;
    String? error;
    // Chaque partie se charge seule : l'une qui échoue ne vide pas l'autre.
    await Future.wait([
      () async {
        try {
          systems = await _client.systems();
        } on GameRequestsException catch (e) {
          error = e.message;
        }
      }(),
      () async {
        try {
          requests = await _client.requests();
        } on GameRequestsException catch (e) {
          error ??= e.message;
        }
      }(),
    ]);
    if (!mounted) return;
    final list = systems ?? _systems;
    final remembered = _prefs?.lastSystem ?? '';
    setState(() {
      _loading = false;
      _systems = list;
      _requests = requests ?? _requests;
      _system ??= list.where((s) => s.slug == remembered).firstOrNull ??
          list.firstOrNull;
      if (systems == null) _error = error ?? 'SeerrNG est injoignable.';
    });
    final system = _system;
    if (system != null) unawaited(_loadPopular(system));
  }

  Future<void> _loadPopular(GameSystem system) async {
    if (_popular.containsKey(system.slug)) {
      setState(() => _selected = _popular[system.slug]!.firstOrNull ?? _selected);
      return;
    }
    final seq = ++_popularSeq;
    setState(() => _loadingPopular = true);
    try {
      final games = await _client.popular(system);
      if (!mounted) return;
      setState(() {
        _popular[system.slug] = games;
        if (seq == _popularSeq) _selected = games.firstOrNull ?? _selected;
      });
    } on GameRequestsException {
      // La rangée reste vide ; les demandes et la recherche restent là.
    } finally {
      if (mounted && seq == _popularSeq) {
        setState(() => _loadingPopular = false);
      }
    }
  }

  Future<void> _refreshRequests() async {
    try {
      final list = await _client.requests();
      if (mounted) setState(() => _requests = list);
    } on GameRequestsException {
      // On garde la liste précédente.
    }
  }

  void _chooseSystem(GameSystem system) {
    if (_system?.slug == system.slug) return;
    setState(() {
      _system = system;
      _results = const [];
    });
    unawaited(_prefs?.setLastSystem(system.slug).catchError((Object _) {}));
    unawaited(_loadPopular(system));
    if (_query.text.trim().length >= 2) unawaited(_search());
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
    final system = _system;
    final seq = ++_searchSeq;
    if (text.length < 2 || system == null) {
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
      final found = await _client.search(text, system);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = found;
        if (found.isNotEmpty) _selected = found.first;
      });
    } on GameRequestsException catch (error) {
      if (!mounted || seq != _searchSeq) return;
      setState(() => _searchError = error.message);
    } finally {
      if (mounted && seq == _searchSeq) setState(() => _searching = false);
    }
  }

  /// La demande suivie pour ce jeu sur cette console, s'il y en a une.
  GameRequest? _requestFor(CatalogGame game, GameSystem? system) {
    for (final request in _requests) {
      if (!request.status.isOpen &&
          request.status != GameRequestStatus.available) {
        continue;
      }
      if (request.matches(game, system)) return request;
    }
    return null;
  }

  // ── Actions ──────────────────────────────────────────────────────────

  Future<void> _open(CatalogGame game, GameSystem? system) async {
    final target = system ?? _system;
    if (target == null || game.igdbId <= 0) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GameRequestDetailScreen(
          game: game,
          system: target,
          client: _client,
        ),
      ),
    );
    if (mounted) unawaited(_refreshRequests());
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const GameRequestsConfigScreen(),
      ),
    );
    if (!mounted) return;
    setState(() {
      _popular.clear();
      _system = null;
    });
    if (_client.isConfigured) unawaited(_loadAll());
  }

  void _select(CatalogGame game) {
    if (_selected?.igdbId == game.igdbId) return;
    setState(() => _selected = game);
  }

  // ── Affichage ────────────────────────────────────────────────────────

  bool get _compact =>
      !PlatformDetection.isTV &&
      (PlatformDetection.useMobileUi || MediaQuery.sizeOf(context).width < 600);

  double get _side => _compact ? 16.0 : 48.0;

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
            tooltip: 'Réglages SeerrNG',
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
              'Pour demander des jeux, relie d’abord ton serveur SeerrNG.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton(
              autofocus: true,
              onPressed: _openSettings,
              child: const Text('Relier SeerrNG'),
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
                padding: EdgeInsets.symmetric(horizontal: _side, vertical: 4),
                child: SeerrTextField(
                  controller: _query,
                  hint: _system == null
                      ? 'Chercher un jeu'
                      : 'Chercher un jeu ${_system!.name}',
                  onSubmitted: (_) => _search(),
                ),
              ),
              if (_systems.isNotEmpty) _buildSystems(),
              if (!_compact)
                _InfoPanel(
                  game: selected,
                  status: selected == null
                      ? null
                      : _requestFor(selected, _system)?.statusText,
                ),
              Expanded(child: searchMode ? _buildResults() : _buildRows()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSystems() {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: _side, vertical: 6),
        itemCount: _systems.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final system = _systems[index];
          return ChoiceChip(
            label: Text(system.name),
            selected: system.slug == _system?.slug,
            onSelected: (_) => _chooseSystem(system),
          );
        },
      ),
    );
  }

  Widget _card(
    CatalogGame game, {
    GameSystem? system,
    GameRequest? request,
    bool autofocus = false,
  }) {
    final shown = request ?? _requestFor(game, system ?? _system);
    final seerrStatus = shown?.status.seerrMediaStatus;
    return MediaCard(
      title: game.title,
      subtitle: request != null
          ? [request.platformName ?? '', request.statusText]
                .where((s) => s.isNotEmpty)
                .join(' · ')
          : game.year?.toString(),
      imageUrl: game.posterUrl,
      width: _compact ? 110 : 130,
      aspectRatio: 2 / 3,
      itemType: 'Game',
      autofocus: autofocus,
      onTap: () => _open(game, system),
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

  Widget _row(String title, List<Widget> cards) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: HorizontalScrollSection(
        title: title,
        headerPadding: EdgeInsets.symmetric(horizontal: _side),
        builder: (context, controller) => SizedBox(
          height: _compact ? 248 : 280,
          child: ListView.separated(
            controller: controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: _side, vertical: 8),
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) => cards[index],
          ),
        ),
      ),
    );
  }

  GameSystem? _systemOf(GameRequest request) =>
      _systems.where((s) => s.slug == request.platformSlug).firstOrNull;

  Widget _buildRows() {
    if (_loading && _systems.isEmpty && _requests.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return _MessageView(text: _error!, onRetry: _loadAll);
    }
    if (_systems.isEmpty) {
      return const _MessageView(
        text:
            'Aucune console n’est encore ouverte aux demandes dans SeerrNG '
            '(Réglages › Services › Software acquisition).',
      );
    }
    final tv = PlatformDetection.isTV;
    final shown = [
      for (final r in _requests)
        if ((r.status.isOpen || r.status == GameRequestStatus.available) &&
            (r.catalogId ?? 0) > 0)
          r,
    ];
    final popular = _popular[_system?.slug] ?? const <CatalogGame>[];
    final rows = <Widget>[
      if (shown.isNotEmpty)
        _row('Demandes', [
          for (var i = 0; i < shown.length; i++)
            _card(
              CatalogGame(
                igdbId: shown[i].catalogId!,
                title: shown[i].title,
                coverUrl: shown[i].coverUrl,
              ),
              system: _systemOf(shown[i]),
              request: shown[i],
              autofocus: tv && i == 0,
            ),
        ]),
      if (popular.isNotEmpty)
        _row('Populaires · ${_system?.name ?? ''}', [
          for (var i = 0; i < popular.length; i++)
            _card(popular[i], autofocus: tv && shown.isEmpty && i == 0),
        ])
      else if (_loadingPopular)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
    ];
    if (rows.isEmpty) {
      return const _MessageView(
        text: 'Cherche un jeu ci-dessus pour le demander.',
      );
    }
    return RefreshIndicator(
      onRefresh: () async {
        _popular.remove(_system?.slug);
        await _loadAll();
      },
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
      return const _MessageView(text: 'Aucun jeu trouvé sur cette console.');
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(_side, 12, _side, 32),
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

  final CatalogGame? game;
  final String? status;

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
      ?status,
    ].join('   ·   ');
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Padding(
        key: ValueKey(g.igdbId),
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
