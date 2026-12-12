import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/requestz/requestz_client.dart';
import '../../../data/services/requestz/requestz_models.dart';
import '../../../preference/requestz_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../widgets/seerr/seerr_status_dot.dart';
import '../../widgets/vjod/vjod_request_button.dart';

/// La fiche d'un jeu à demander, sur le modèle de la fiche d'un film Seerr
/// dans VJOD : capture en grand fond, titre, année · note · plateformes,
/// le bouton « Demander » en bloc ivoire, le résumé et les captures.
class GameRequestDetailScreen extends StatefulWidget {
  const GameRequestDetailScreen({
    super.key,
    required this.game,
    required this.client,
    this.prefs,
  });

  /// Ce qu'on sait déjà du jeu (rangée ou recherche) : la fiche s'affiche
  /// tout de suite et se complète quand G.G. Requestz répond.
  final RequestzGame game;
  final RequestzClient client;
  final RequestzPreferences? prefs;

  @override
  State<GameRequestDetailScreen> createState() =>
      _GameRequestDetailScreenState();
}

class _GameRequestDetailScreenState extends State<GameRequestDetailScreen> {
  late RequestzGame _game = widget.game;
  RequestzRequest? _request;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    // La fiche complète et l'état de la demande, chacun de son côté : si l'un
    // échoue, la fiche reste utilisable avec ce qu'on a.
    await Future.wait([_loadGame(), _loadRequest()]);
  }

  Future<void> _loadGame() async {
    try {
      final full = await widget.client.game(_game.igdbId);
      if (mounted) setState(() => _game = full);
    } on RequestzException {
      // On garde ce qu'on a déjà.
    }
  }

  Future<void> _loadRequest() async {
    try {
      final list = await widget.client.myRequests();
      final key = requestzTitleKey(_game.title);
      RequestzRequest? found;
      for (final request in list) {
        if (request.status == RequestzStatus.cancelled) continue;
        if (requestzTitleKey(request.title) == key) {
          found = request;
          break;
        }
      }
      if (mounted) setState(() => _request = found);
    } on RequestzException {
      // Sans la liste, on propose « Demander » : un doublon est refusé
      // proprement par G.G. Requestz.
    }
  }

  Future<void> _ask() async {
    if (_sending) return;
    setState(() => _sending = true);
    String message;
    try {
      final created = await widget.client.request(_game);
      unawaited(
        widget.prefs
                ?.rememberGames([
                  (
                    title: _game.title,
                    igdbId: _game.igdbId,
                    coverUrl: _game.posterUrl,
                  ),
                ])
                .catchError((Object _) {}) ??
            Future<void>.value(),
      );
      if (mounted) setState(() => _request = created);
      message = created.status == RequestzStatus.approved
          ? '« ${_game.title} » est accepté et part au téléchargement.'
          : '« ${_game.title} » est demandé.';
    } on RequestzException catch (error) {
      message = error.message;
      if (error.alreadyRequested) unawaited(_loadRequest());
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _say(message);
  }

  Future<void> _cancel() async {
    final request = _request;
    if (request == null || _sending) return;
    setState(() => _sending = true);
    String message;
    try {
      await widget.client.cancel(request.id);
      if (mounted) setState(() => _request = null);
      message = 'Demande de « ${_game.title} » retirée.';
    } on RequestzException catch (error) {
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
            Expanded(child: _buildHeader()),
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

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildTitleBlock(),
        const SizedBox(height: 24),
        _buildActions(),
      ],
    );
  }

  Widget _buildTitleBlock() {
    final theme = Theme.of(context);
    final secondary = AppColorScheme.onSurface.withValues(alpha: 0.7);
    final meta = [
      if (_game.year != null) '${_game.year}',
      if (_game.platforms.isNotEmpty) _game.platforms.take(4).join(', '),
    ].join('   ·   ');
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
            if (meta.isNotEmpty)
              Text(
                meta,
                style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
              ),
            if (_request?.status.seerrMediaStatus != null)
              SeerrStatusTag(status: _request!.status.seerrMediaStatus),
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
    if (request == null) {
      return VjodRequestButton(
        label: 'Demander',
        icon: Icons.add,
        primary: true,
        autofocus: true,
        onPressed: _sending ? null : _ask,
      );
    }
    final note = switch (request.status) {
      RequestzStatus.fulfilled =>
        'Disponible : il est dans la bibliothèque Jeux.',
      RequestzStatus.approved =>
        'Accepté : le serveur le récupère, il arrivera tout seul dans '
            'la bibliothèque Jeux.',
      RequestzStatus.pending => 'Demandé : en attente d’accord.',
      RequestzStatus.rejected => 'Demande refusée.',
      _ => request.status.label,
    };
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (request.status.canCancel)
          VjodRequestButton(
            label: 'Retirer la demande',
            autofocus: true,
            onPressed: _sending ? null : _cancel,
          ),
        Text(
          note,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: AppColorScheme.onSurface.withValues(alpha: 0.85),
          ),
        ),
      ],
    );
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
