import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../playback/game_netplay.dart';
import '../../navigation/local_game_navigation.dart';
import 'netplay_sheet.dart';
import '../../../data/services/games/local_game_thumbnails.dart';
import '../../../data/services/games/local_games.dart';
import '../../../util/game_library.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/focus/focusable_button.dart';
import '../../widgets/games/game_origin_badge.dart';
import '../../widgets/games/local_game_cover.dart';
import 'local_game_open.dart';
import '../../../util/games/recent_games.dart';

/// Page of a game stored on the device: cover, title, system, gamelist
/// description, size and where the file is, with Jouer. When the server has
/// the same game ([serverGameId]), « Jouer la version du serveur » opens the
/// server copy, whose saves are kept on the server.
///
/// Same layout as the server game page (poster on the left, title, pills,
/// actions, then details), without the server-only parts (save check, core
/// choice, related games).
class LocalGameDetailScreen extends StatefulWidget {
  const LocalGameDetailScreen({
    super.key,
    required this.libraryId,
    required this.gameId,
    this.serverGameId,
    this.autoPlay = false,
    @visibleForTesting this.store,
  });

  final String libraryId;
  final String gameId;
  final String? serverGameId;

  /// Demandé à la voix : la partie se lance dès que le jeu est lu.
  final bool autoPlay;

  /// Defaults to [LocalGamesStore.instance]. Tests pass their own.
  @visibleForTesting
  final LocalGamesStore? store;

  @override
  State<LocalGameDetailScreen> createState() => _LocalGameDetailScreenState();
}

class _LocalGameDetailScreenState extends State<LocalGameDetailScreen> {
  bool _loading = true;
  LocalGame? _game;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final store = widget.store ?? LocalGamesStore.instance;
    try {
      await store.load();
    } catch (_) {
      // An unreadable list shows the « not found » message below.
    }
    if (!mounted) return;
    setState(() {
      _game = store.byId(widget.gameId);
      _loading = false;
    });
    if (widget.autoPlay) unawaited(_play());
  }

  Future<void> _play() async {
    final game = _game;
    if (game == null) return;
    unawaited(rememberGame(RecentGame(
      route: Destinations.gameDetailOf(widget.libraryId, game.id, serverGameId: widget.serverGameId),
      title: game.title,
      system: game.system,
    )));
    await localGameOpener(context, game);
  }

  Future<void> _playTogether() async {
    final game = _game;
    if (game == null) return;
    final setup = await showNetplaySheet(context);
    if (setup == null || !mounted) return;
    await openLocalGame(context, game, netplay: setup);
  }

  void _playServerCopy() {
    final serverId = widget.serverGameId;
    if (serverId == null || serverId.isEmpty) return;
    context.push(Destinations.gameDetailOf(widget.libraryId, serverId));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: Colors.white,
        leading: const Focus(
          canRequestFocus: false,
          skipTraversal: true,
          child: BackButton(),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final game = _game;
    if (game == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Ce jeu n\'est plus sur l\'appareil. Relancez la recherche des '
            'jeux dans les réglages.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final hasServerCopy = (widget.serverGameId ?? '').isNotEmpty;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tv = PlatformDetection.isTV;
        final landscape = tv || constraints.maxWidth >= 720;
        final posterWidth = landscape ? (tv ? 168.0 : 150.0) : 104.0;
        final poster = ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: LocalGameCover(
            system: game.system,
            title: game.title,
            fileName: game.fileName,
            width: posterWidth,
            height: posterWidth * 1.4,
            localImagePath: game.imagePath,
          ),
        );
        final heading = _LocalHeroTitle(game: game, large: landscape);
        final actions = _LocalActionRow(
          tv: tv,
          fullWidthPrimary: !landscape,
          hasServerCopy: hasServerCopy,
          onPlay: _play,
          onPlayServer: _playServerCopy,
        );
        final below = <Widget>[
          const SizedBox(height: 16),
          _LocalPills(game: game, hasServerCopy: hasServerCopy),
          const SizedBox(height: 20),
          actions,
          if (netplaySupportedFor(game.system)) ...[
            const SizedBox(height: 12),
            NetplayButton(onPressed: _playTogether),
          ],
          if ((game.description ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 22),
            _LocalSection(
              title: 'Résumé',
              child: Text(
                game.description!.trim(),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
            ),
          ],
          const SizedBox(height: 22),
          _LocalSection(title: 'Détails', child: _LocalDetails(game: game)),
        ];
        final background = DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                gameFallbackColor(game.fileName),
                const Color(0xFF0B0D12),
              ],
            ),
          ),
        );
        if (!landscape) {
          return Stack(
            fit: StackFit.expand,
            children: [
              background,
              SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 56, 18, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          poster,
                          const SizedBox(width: 14),
                          Expanded(child: heading),
                        ],
                      ),
                      ...below,
                    ],
                  ),
                ),
              ),
            ],
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            background,
            SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(40, 56, 40, 32),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    poster,
                    const SizedBox(width: 26),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 620),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [heading, ...below],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LocalHeroTitle extends StatelessWidget {
  const _LocalHeroTitle({required this.game, required this.large});

  final LocalGame game;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          gameDisplayTitle(game.title, game.fileName),
          style: TextStyle(
            color: Colors.white,
            fontSize: large ? 30 : 20,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          localGameSystemLabel(game.system),
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
      ],
    );
  }
}

class _LocalPills extends StatelessWidget {
  const _LocalPills({required this.game, required this.hasServerCopy});

  final LocalGame game;
  final bool hasServerCopy;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const GameOriginBadge(origin: GameOrigin.device),
        if (hasServerCopy) const GameOriginBadge(origin: GameOrigin.server),
        if (game.sizeBytes > 0) _LocalPill(text: formatGameSize(game.sizeBytes)),
        if (game.biosPaths.isNotEmpty)
          _LocalPill(
            text: game.biosPaths.length == 1
                ? '1 fichier BIOS'
                : '${game.biosPaths.length} fichiers BIOS',
          ),
      ],
    );
  }
}

class _LocalPill extends StatelessWidget {
  const _LocalPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0x1AFFFFFF),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x24FFFFFF)),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}

class _LocalActionRow extends StatelessWidget {
  const _LocalActionRow({
    required this.tv,
    required this.fullWidthPrimary,
    required this.hasServerCopy,
    required this.onPlay,
    required this.onPlayServer,
  });

  final bool tv;
  final bool fullWidthPrimary;
  final bool hasServerCopy;
  final VoidCallback onPlay;
  final VoidCallback onPlayServer;

  static const _playLabel = 'Jouer';
  static const _serverLabel = 'Jouer la version du serveur';

  @override
  Widget build(BuildContext context) {
    if (tv) {
      final accent = Theme.of(context).colorScheme.primary;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          FocusableButton(
            autofocus: true,
            focusColor: accent,
            autoScroll: true,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
            onPressed: onPlay,
            child: const _LocalActionLabel(
              icon: Icons.play_arrow,
              label: _playLabel,
            ),
          ),
          if (hasServerCopy)
            FocusableButton(
              autoScroll: true,
              padding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 14,
              ),
              onPressed: onPlayServer,
              child: const _LocalActionLabel(
                icon: Icons.dns_rounded,
                label: _serverLabel,
              ),
            ),
        ],
      );
    }
    final primary = FilledButton.icon(
      autofocus: true,
      onPressed: onPlay,
      icon: const Icon(Icons.play_arrow),
      label: const Text(_playLabel),
    );
    final server = OutlinedButton.icon(
      onPressed: onPlayServer,
      icon: const Icon(Icons.dns_rounded),
      label: const Text(_serverLabel),
    );
    if (fullWidthPrimary) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          primary,
          if (hasServerCopy) ...[const SizedBox(height: 10), server],
        ],
      );
    }
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [primary, if (hasServerCopy) server],
    );
  }
}

class _LocalActionLabel extends StatelessWidget {
  const _LocalActionLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Colors.white, size: 20),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _LocalSection extends StatelessWidget {
  const _LocalSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _LocalDetails extends StatelessWidget {
  const _LocalDetails({required this.game});

  final LocalGame game;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      ('Système', localGameSystemLabel(game.system)),
      ('Fichier', game.fileName),
      if (game.sizeBytes > 0) ('Taille', formatGameSize(game.sizeBytes)),
      ('Emplacement', game.path),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 120,
                  child: Text(
                    label,
                    style: const TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// [bytes] in French units: « 512 o », « 3,2 Mo », « 1,4 Go ».
String formatGameSize(int bytes) {
  if (bytes < 1024) return '$bytes o';
  const units = ['Ko', 'Mo', 'Go', 'To'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1).replaceAll('.', ',');
  return '$text ${units[unit]}';
}
