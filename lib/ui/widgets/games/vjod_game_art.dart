// Un jeu parmi les films et les séries de l'Accueil : sa coque, comme dans
// Jeux.
import 'package:flutter/material.dart';

import '../../../data/services/games/local_games.dart';
import '../../../util/game_library.dart';
import '../offline_aware_image.dart';
import '../vjod/vjod_title_kind.dart';
import 'game_cartridge.dart';
import 'local_game_cover.dart';
import 'vjod_recent_games.dart';

class VjodGameArt extends StatelessWidget {
  /// Ce que garde sa carte : `route`, `system`, `poster`.
  final Map<dynamic, dynamic> game;

  /// La carte est large : la coque se range à droite, sur sa jaquette
  /// assombrie. Sinon elle se pose en bas d'une place d'affiche.
  final bool wide;
  final bool lit;

  const VjodGameArt({super.key, required this.game, this.wide = false, this.lit = false});

  String _text(String key) => '${game[key] ?? ''}';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // La liste des jeux de l'appareil peut finir de se lire après l'Accueil.
    listenable: LocalGamesStore.instance,
    builder: (context, _) => LayoutBuilder(builder: _build),
  );

  Widget _build(BuildContext context, BoxConstraints box) {
    final ids = recentGameIds(_text('route'));
    final local = ids == null ? null : LocalGamesStore.instance.byId(ids.gameId);
    // Une partie gardée d'une ancienne version ne dit pas sa console.
    final system = _text('system').isNotEmpty ? _text('system') : local?.system ?? '';
    final shell = gameShellOf(
      vjodConsoleOf(name: system, core: system),
      system: system,
      fileName: local?.fileName ?? '',
    );
    final maxWidth = box.maxWidth * (wide ? 0.44 : 1);
    final maxHeight = box.maxHeight * (wide ? 0.62 : 1);
    final width = maxHeight * shell.ratio < maxWidth ? maxHeight * shell.ratio : maxWidth;
    // Sans adresse sur la carte, le serveur de jeux peut répondre depuis.
    final poster = _text('poster').isNotEmpty || ids == null || local != null
        ? _text('poster')
        : gamesApiForLibrary(ids.libraryId)
                  ?.thumbUrl(libraryId: ids.libraryId, gameId: ids.gameId) ??
              '';
    final decode = (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 640);
    Widget cover() => SizedBox.expand(
      child: local != null
          ? LocalGameCover(
              system: local.system,
              title: local.title,
              fileName: local.fileName,
              localImagePath: local.imagePath,
            )
          : poster.isEmpty
          ? const _NoCover()
          : OfflineAwareImage(
              imageUrl: poster,
              fit: BoxFit.cover,
              memCacheWidth: decode,
              errorWidget: (_, _, _) => const _NoCover(),
            ),
    );
    final cartridge = SizedBox(
      width: width,
      height: width / shell.ratio,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          if (lit)
            const Positioned(
              key: ValueKey('halo'),
              left: -VjodTitleHalo.reach,
              top: -VjodTitleHalo.reach,
              right: -VjodTitleHalo.reach,
              bottom: -VjodTitleHalo.reach,
              child: IgnorePointer(child: VjodTitleHalo(VjodTitleKind.game)),
            ),
          GameCartridge(key: const ValueKey('cartouche'), shell: shell, label: cover(), lit: lit),
        ],
      ),
    );
    if (!wide) return Align(alignment: Alignment.bottomCenter, child: cartridge);
    final edge = box.maxHeight * 0.1;
    return Stack(
      fit: StackFit.expand,
      children: [
        cover(),
        const ColoredBox(color: Color(0xB80C0B1C)),
        Positioned(top: edge, right: edge, child: cartridge),
      ],
    );
  }
}

/// Une jaquette absente : le titre est écrit sur la carte.
class _NoCover extends StatelessWidget {
  const _NoCover();

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Color(0xFF24233A));
}
