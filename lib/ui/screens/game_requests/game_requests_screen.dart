import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/game_requests/game_request_models.dart';
import '../../../data/services/game_requests/seerrng_games_client.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../widgets/horizontal_scroll_section.dart';
import '../../widgets/media_card.dart';
import '../../widgets/seerr/seerr_status_dot.dart';
import '../../widgets/seerr/seerr_text_field.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../settings/game_requests_config_screen.dart';
import 'game_request_detail_screen.dart';

/// « Demander un jeu » : l'équivalent de Découvrir (Seerr) pour les jeux.
///
/// Même présentation que Seerr dans VJOD : le jeu sélectionné en grand fond,
/// son nom et son résumé au-dessus, puis des rangées d'affiches (Demandes,
/// Populaires) avec les mêmes pastilles d'état. Une rangée de consoles en
/// haut choisit pour quelle console on cherche ; « Toutes les consoles »
/// (d'office, VJOD 5.59) cherche partout et la console se choisit en ouvrant
/// le jeu, seulement s'il en a plusieurs. Une recherche
/// remplace les rangées par une grille d'affiches. Chaque affiche ouvre la
/// fiche du jeu, avec son bouton « Demander ».
class GameRequestsScreen extends StatefulWidget {
  const GameRequestsScreen({super.key, this.client});

  /// Pour les tests ; sinon celui de l'appli.
  final SeerrngGamesClient? client;

  @override
  State<GameRequestsScreen> createState() => _GameRequestsScreenState();
}

class _GameRequestsScreenState extends State<GameRequestsScreen> {
  late final SeerrngGamesClient _client =
      widget.client ?? GetIt.instance<SeerrngGamesClient>();

  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  int _searchSeq = 0;
  int _popularSeq = 0;
  String _lastQuery = '';

  List<GameSystem> _systems = const [];

  /// La console choisie ; null = toutes les consoles.
  GameSystem? _system;
  List<GameRequest> _requests = const [];
  final Map<String, List<CatalogGame>> _popular = {};

  /// Pourquoi les populaires d'une console manquent (en tout ou en partie).
  final Map<String, String> _popularErrors = {};

  /// La dernière lecture lancée par console : une plus ancienne qui finit
  /// après ne change rien.
  final Map<String, int> _popularReads = {};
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
    setState(() {
      _loading = false;
      _systems = list;
      _requests = requests ?? _requests;
      final kept = _system?.slug;
      _system = list.where((s) => s.slug == kept).firstOrNull;
      if (systems == null) _error = error ?? 'SeerrNG est injoignable.';
    });
    if (list.isNotEmpty) unawaited(_loadPopular(_system));
    // Tapé avant que les consoles soient lues : rien n'a encore été cherché.
    if (_query.text.trim().length >= 2) unawaited(_search());
  }

  static const _everywhere = '*';

  Future<void> _loadPopular(GameSystem? system) async {
    final key = system?.slug ?? _everywhere;
    final seq = ++_popularSeq;
    if (_popular.containsKey(key) && !_popularErrors.containsKey(key)) {
      setState(() {
        _selected = _popular[key]!.firstOrNull ?? _selected;
        _loadingPopular = false;
      });
      return;
    }
    _popularReads[key] = seq;
    setState(() => _loadingPopular = true);
    String? missing;
    try {
      final games = system == null
          ? await _client.popularEverywhere(
              _systems,
              onMissing: (e) => missing = e.message,
            )
          : await _client.popular(system);
      if (!mounted || _popularReads[key] != seq) return;
      setState(() {
        _popular[key] = games;
        if (missing == null) {
          _popularErrors.remove(key);
        } else {
          _popularErrors[key] = 'Il manque des jeux populaires. $missing';
        }
        if (seq == _popularSeq) _selected = games.firstOrNull ?? _selected;
      });
    } on GameRequestsException catch (e) {
      // Les demandes et la recherche restent là ; la rangée dit la panne.
      if (!mounted || _popularReads[key] != seq) return;
      setState(() {
        final kept = _popular[key]?.isNotEmpty ?? false;
        _popularErrors[key] = kept
            ? 'Il manque des jeux populaires. ${e.message}'
            : 'Impossible de charger les jeux populaires. ${e.message}';
      });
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

  void _chooseSystem(GameSystem? system) {
    if (_system?.slug == system?.slug) return;
    setState(() {
      _system = system;
      _results = const [];
    });
    unawaited(_loadPopular(system));
    if (_query.text.trim().length >= 2) unawaited(_search());
  }

  void _onQueryChanged() {
    final text = _query.text.trim();
    if (text == _lastQuery) return;
    _lastQuery = text;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _search);
    // Sans quoi « Aucun jeu trouvé » s'affiche avant même d'avoir cherché.
    setState(() => _searching = text.length >= 2);
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final text = _query.text.trim();
    final system = _system;
    final seq = ++_searchSeq;
    if (text.length < 2 || _systems.isEmpty) {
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
      final found = system == null
          ? await _client.searchEverywhere(text, _systems)
          : await _client.search(text, system);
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
  GameRequest? _requestFor(CatalogGame game, GameSystem? system) =>
      followedRequestFor(_requests, game, system);

  // ── Actions ──────────────────────────────────────────────────────────

  /// Les consoles ouvertes aux demandes où ce jeu existe (toutes si
  /// SeerrNG ne le dit pas).
  List<GameSystem> _systemsFor(CatalogGame game) {
    final found = [
      for (final s in _systems)
        if (game.systemSlugs.contains(s.slug)) s,
    ];
    return found.isEmpty ? _systems : found;
  }

  /// Recherche sur toutes les consoles : demande laquelle, seulement si le
  /// jeu existe sur plusieurs.
  Future<GameSystem?> _pickSystem(CatalogGame game) async {
    final choices = _systemsFor(game);
    if (choices.length <= 1) return choices.firstOrNull;
    final slug = await showVjodActionSheet(
      context,
      title: game.title,
      subtitle: 'Sur quelle console ?',
      actions: [
        for (final s in choices)
          VjodSheetAction(s.slug, Icons.sports_esports_outlined, s.name),
      ],
    );
    return choices.where((s) => s.slug == slug).firstOrNull;
  }

  Future<void> _open(CatalogGame game, GameSystem? system) async {
    if (game.igdbId <= 0) return;
    final target = system ?? _system ?? await _pickSystem(game);
    if (target == null || !mounted) return;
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
      _popularErrors.clear();
      _popularReads.clear();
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
                      ? 'Chercher un jeu sur toutes les consoles'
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
              // Sans les consoles, pas de recherche : les rangées disent
              // qu'elles arrivent, ou pourquoi elles manquent.
              Expanded(
                child: searchMode && _systems.isNotEmpty
                    ? _buildResults()
                    : _buildRows(),
              ),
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
        itemCount: _systems.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (index == 0) {
            return ChoiceChip(
              label: const Text('Toutes les consoles'),
              selected: _system == null,
              onSelected: (_) => _chooseSystem(null),
            );
          }
          final system = _systems[index - 1];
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
    // Sur toutes les consoles : dire sur laquelle (ou combien) on le trouve.
    String? where;
    if (request == null && _system == null && game.systemSlugs.isNotEmpty) {
      final on = _systemsFor(game);
      where = on.length == 1 ? on.single.name : '${on.length} consoles';
    }
    return MediaCard(
      title: game.title,
      subtitle: request != null
          ? [request.platformName ?? '', request.statusText]
                .where((s) => s.isNotEmpty)
                .join(' · ')
          : _subtitle(game.year, where),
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

  static String? _subtitle(int? year, String? where) {
    final text = [?year?.toString(), ?where].join(' · ');
    return text.isEmpty ? null : text;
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
      for (final r in followedRequests(_requests))
        if ((r.catalogId ?? 0) > 0) r,
    ];
    final popular =
        _popular[_system?.slug ?? _everywhere] ?? const <CatalogGame>[];
    final popularError = _popularErrors[_system?.slug ?? _everywhere];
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
        _row(_system == null ? 'Populaires' : 'Populaires · ${_system!.name}', [
          for (var i = 0; i < popular.length; i++)
            _card(popular[i], autofocus: tv && shown.isEmpty && i == 0),
        ])
      else if (_loadingPopular && popularError == null)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (popularError != null)
        _PopularFailure(
          text: popularError,
          retrying: _loadingPopular,
          side: _side,
          autofocus: tv && shown.isEmpty && popular.isEmpty,
          onRetry: () => _loadPopular(_system),
        ),
    ];
    if (rows.isEmpty) {
      return const _MessageView(
        text: 'Cherche un jeu ci-dessus pour le demander.',
      );
    }
    return RefreshIndicator(
      onRefresh: () async {
        _popular.remove(_system?.slug ?? _everywhere);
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
      return _MessageView(
        text: _system == null
            ? 'Aucun jeu trouvé.'
            : 'Aucun jeu trouvé sur cette console.',
      );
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

/// Les populaires manquent : pourquoi, et de quoi réessayer. Le bouton reste
/// en place pendant l'essai, pour ne pas perdre la sélection de la
/// télécommande.
class _PopularFailure extends StatelessWidget {
  const _PopularFailure({
    required this.text,
    required this.retrying,
    required this.side,
    required this.autofocus,
    required this.onRetry,
  });

  final String text;
  final bool retrying;
  final double side;
  final bool autofocus;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 12, side, 12),
      child: Wrap(
        spacing: 14,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(text),
          OutlinedButton(
            autofocus: autofocus,
            onPressed: () {
              if (!retrying) onRetry();
            },
            child: Text(retrying ? 'Nouvel essai…' : 'Réessayer'),
          ),
        ],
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
                autofocus: true,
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
