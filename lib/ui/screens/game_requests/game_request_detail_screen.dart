import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/game_requests/game_request_models.dart';
import '../../../data/services/game_requests/seerrng_games_client.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_log.dart' show redactIptvSecrets;
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../widgets/overlay_sheet.dart';
import '../../widgets/seerr/seerr_status_dot.dart';
import '../../widgets/vjod/vjod_request_button.dart';

/// La fiche d'un jeu à demander, sur le modèle de la fiche d'un film Seerr
/// dans VJOD : capture en grand fond, titre, année · note · plateformes,
/// le bouton « Demander » en bloc ivoire, le résumé et les captures. La
/// demande vaut pour la console [system].
class GameRequestDetailScreen extends StatefulWidget {
  const GameRequestDetailScreen({
    super.key,
    required this.game,
    required this.system,
    required this.client,
  });

  /// Ce qu'on sait déjà du jeu (rangée ou recherche) : la fiche s'affiche
  /// tout de suite et se complète quand SeerrNG répond.
  final CatalogGame game;
  final GameSystem system;
  final SeerrngGamesClient client;

  @override
  State<GameRequestDetailScreen> createState() =>
      _GameRequestDetailScreenState();
}

class _GameRequestDetailScreenState extends State<GameRequestDetailScreen> {
  late CatalogGame _game = widget.game;
  GameRequest? _request;
  bool _sending = false;

  /// La dernière lecture des demandes a raté : l'état affiché date.
  bool _outOfDate = false;

  /// Change à chaque demande ou retrait : une lecture partie avant ne compte
  /// plus.
  int _generation = 0;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(Future.wait([_loadGame(), _loadRequest()]));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _loadGame() async {
    try {
      final full = await widget.client.game(_game.igdbId, widget.system);
      if (mounted) setState(() => _game = full);
    } on GameRequestsException {
      // On garde ce qu'on a déjà.
    }
  }

  Future<void> _loadRequest() async {
    final generation = _generation;
    try {
      final list = await widget.client.requests();
      if (!mounted || generation != _generation) return;
      setState(() {
        _outOfDate = false;
        _request = followedRequestFor(list, _game, widget.system);
      });
    } on GameRequestsException {
      // Sans la liste, on propose « Demander » : un doublon est refusé
      // proprement par SeerrNG. Un état déjà connu reste, et la lecture
      // reprend toute seule.
      if (!mounted || generation != _generation) return;
      setState(() => _outOfDate = true);
    }
    _schedulePoll();
  }

  /// Tant que le jeu est en route, ou que SeerrNG n'a pas répondu, l'état se
  /// met à jour tout seul.
  void _schedulePoll() {
    _poll?.cancel();
    if (!mounted) return;
    if (!_outOfDate && !(_request?.status.isOpen ?? false)) return;
    _poll = Timer(const Duration(seconds: 15), () {
      // VJOD caché : un téléchargement dure des heures, on attend le retour.
      final life = WidgetsBinding.instance.lifecycleState;
      if (life == AppLifecycleState.hidden || life == AppLifecycleState.paused) {
        _schedulePoll();
      } else {
        unawaited(_loadRequest());
      }
    });
  }

  Future<void> _ask() async {
    if (_sending) return;
    setState(() => _sending = true);
    String message;
    try {
      final created = await widget.client.request(_game, widget.system);
      _generation++;
      _outOfDate = false;
      if (mounted) setState(() => _request = created);
      _schedulePoll();
      message = created.status == GameRequestStatus.pending
          ? '« ${_game.title} » est demandé.'
          : '« ${_game.title} » est accepté et part au téléchargement.';
    } on GameRequestsException catch (error) {
      message = error.message;
      if (error.alreadyRequested) unawaited(_loadRequest());
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _say(message);
  }

  /// Le bouton prend le focus dès que l'état arrive : sans question, l'appui
  /// destiné à « Demander » arrêterait le jeu qu'un autre attend.
  Future<bool> _confirmCancel(GameRequest request) async {
    final who = request.requestedBy ?? '';
    final yes = await showFocusRestoringDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          request.canWithdraw
              ? 'Retirer la demande ?'
              : 'Arrêter le téléchargement ?',
        ),
        content: Text(
          [
            '« ${_game.title} » n’arrivera pas dans la bibliothèque Jeux.',
            if (who.isNotEmpty) 'Demandé par $who.',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Garder'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(request.canWithdraw ? 'Retirer' : 'Arrêter'),
          ),
        ],
      ),
    );
    return yes == true;
  }

  Future<void> _cancel() async {
    final asked = _request;
    if (asked == null || _sending) return;
    if (!await _confirmCancel(asked) || !mounted || _sending) return;
    // L'état a pu avancer pendant la question : arrivé, plus rien à arrêter.
    final request = _request ?? asked;
    if (!request.canWithdraw && !request.canCancel) return;
    setState(() => _sending = true);
    String message;
    try {
      await widget.client.cancel(request);
      _generation++;
      _poll?.cancel();
      if (mounted) setState(() => _request = null);
      message = request.canWithdraw
          ? 'Demande de « ${_game.title} » retirée.'
          : 'Téléchargement de « ${_game.title} » arrêté.';
    } on GameRequestsException catch (error) {
      message = error.message;
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _say(message);
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  bool get _compact =>
      !PlatformDetection.isTV &&
      (PlatformDetection.useMobileUi || MediaQuery.sizeOf(context).width < 600);

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final side = _compact ? 16.0 : 48.0;
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          FullscreenBackdropSwitcher(
            imageUrl: _game.backdropUrl,
            duration: const Duration(milliseconds: 600),
            fadeInDuration: Duration.zero,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppColorScheme.scrim.withValues(alpha: 0.55),
                  AppColorScheme.scrim.withValues(alpha: 0.35),
                  AppColorScheme.background.withValues(alpha: 0.96),
                ],
                stops: const [0.0, 0.3, 0.75],
              ),
            ),
            child: const SizedBox.expand(),
          ),
          SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(side, top + 16, side, 40),
            child: _compact ? _buildCompact() : _buildWide(),
          ),
        ],
      ),
    );
  }

  Widget _buildWide() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _Poster(url: _game.posterUrl, width: 200),
            const SizedBox(width: 32),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTitleBlock(),
                  const SizedBox(height: 24),
                  _buildActions(),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        _buildBody(),
      ],
    );
  }

  Widget _buildCompact() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 80),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _Poster(url: _game.posterUrl, width: 110),
            const SizedBox(width: 16),
            Expanded(child: _buildTitleBlock()),
          ],
        ),
        const SizedBox(height: 20),
        _buildActions(),
        const SizedBox(height: 24),
        _buildBody(),
      ],
    );
  }

  Widget _buildTitleBlock() {
    final theme = Theme.of(context);
    final secondary = AppColorScheme.onSurface.withValues(alpha: 0.7);
    final meta = [
      if (_game.year != null) '${_game.year}',
      widget.system.name,
    ].join('   ·   ');
    final seerrStatus = _request?.status.seerrMediaStatus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _game.title,
          style:
              (_compact
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.headlineMedium)
                  ?.copyWith(
                    color: AppColorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                  ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_game.rating != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star, size: 16, color: AppColors.orange500),
                  const SizedBox(width: 4),
                  Text(
                    _game.rating!.toStringAsFixed(1),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: secondary,
                    ),
                  ),
                ],
              ),
            Text(
              meta,
              style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
            ),
            if (seerrStatus != null) SeerrStatusTag(status: seerrStatus),
          ],
        ),
        if (_game.genres.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            _game.genres.take(4).join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildActions() {
    final request = _request;
    final theme = Theme.of(context);
    final noteStyle = theme.textTheme.bodyMedium?.copyWith(
      color: AppColorScheme.onSurface.withValues(alpha: 0.85),
    );
    if (request == null || request.status.isRefusal) {
      return Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          VjodRequestButton(
            label: request == null ? 'Demander' : 'Redemander',
            icon: Icons.add,
            primary: true,
            autofocus: true,
            onPressed: _sending ? null : _ask,
          ),
          if (request != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Text(_refusalText(request), style: noteStyle),
            ),
        ],
      );
    }
    final note = switch (request.status) {
      GameRequestStatus.available =>
        'Disponible : il est dans la bibliothèque Jeux (RomM).',
      GameRequestStatus.pending => 'Demandé : en attente d’accord.',
      GameRequestStatus.downloading => '${request.statusText} : il arrivera '
          'tout seul dans la bibliothèque Jeux.',
      _ => '${request.statusText} : il arrivera tout seul dans la '
          'bibliothèque Jeux.',
    };
    final canStop = request.canWithdraw || request.canCancel;
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (canStop)
          VjodRequestButton(
            label: request.canWithdraw
                ? 'Retirer la demande'
                : 'Arrêter le téléchargement',
            autofocus: true,
            onPressed: _sending ? null : _cancel,
          ),
        Text(note, style: noteStyle),
        if (_outOfDate)
          Text(
            'SeerrNG ne répond pas : dernier état connu.',
            style: noteStyle,
          ),
      ],
    );
  }

  /// Pourquoi le jeu n'arrive pas, avec l'explication de SeerrNG s'il y en a
  /// une.
  static String _refusalText(GameRequest request) {
    final what = request.status == GameRequestStatus.declined
        ? 'La demande a été refusée.'
        : 'La demande a échoué.';
    final why = request.message;
    return why == null ? what : '$what Explication de SeerrNG : ${redactIptvSecrets(why)}';
  }

  Widget _buildBody() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_game.summary.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Text(
              _game.summary,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: AppColorScheme.onSurface.withValues(alpha: 0.85),
                height: 1.45,
              ),
            ),
          ),
        if (_game.screenshots.isNotEmpty) ...[
          const SizedBox(height: 28),
          Text(
            'Captures',
            style: theme.textTheme.titleMedium?.copyWith(
              color: AppColorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: _compact ? 120 : 160,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _game.screenshots.length.clamp(0, 10),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) => ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: CachedNetworkImage(
                    imageUrl: igdbSize(
                      _game.screenshots[index],
                      't_screenshot_med',
                    ),
                    fit: BoxFit.cover,
                    memCacheWidth: 600,
                    errorWidget: (_, _, _) =>
                        ColoredBox(color: AppColorScheme.buttonNormal),
                    placeholder: (_, _) =>
                        ColoredBox(color: AppColorScheme.buttonNormal),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url, required this.width});

  final String? url;
  final double width;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: AppColorScheme.buttonNormal,
      child: Center(
        child: Icon(
          Icons.sports_esports_outlined,
          size: width / 3,
          color: AppColorScheme.onSurface.withValues(alpha: 0.5),
        ),
      ),
    );
    final src = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: width * 3 / 2,
        child: src == null
            ? placeholder
            : CachedNetworkImage(
                imageUrl: src,
                fit: BoxFit.cover,
                memCacheWidth: (width * 2).round(),
                errorWidget: (_, _, _) => placeholder,
                placeholder: (_, _) => placeholder,
              ),
      ),
    );
  }
}
