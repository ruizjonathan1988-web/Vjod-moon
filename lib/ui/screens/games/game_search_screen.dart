// VJOD : la loupe de l'écran Jeux, comme celle de Direct. On tape quelques
// lettres et les jeux de toutes les consoles apparaissent (RomM, serveur et
// appareil), avec leur console sous la jaquette ; un appui ouvre la fiche.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/games/local_game_thumbnails.dart';
import '../../../data/services/games/local_games.dart';
import '../../../util/game_library.dart';
import '../../../util/games/game_search.dart';
import '../../../util/games/merged_game_library.dart';
import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../navigation/destinations.dart';
import '../../widgets/game/game_poster_card.dart';
import '../../widgets/game/retro_artwork_shape.dart';
import '../../widgets/games/local_game_cover.dart';
import '../../widgets/games/vjod_game_shelves.dart';
import '../../widgets/vjod/vjod_widgets.dart';

class GameSearchScreen extends StatefulWidget {
  const GameSearchScreen({super.key, required this.libraryId});

  /// La bibliothèque d'où l'on vient : la bibliothèque RomM ne cherche que
  /// dans RomM, celle de l'appareil que sur l'appareil, les autres partout.
  final String libraryId;

  @override
  State<GameSearchScreen> createState() => _GameSearchScreenState();
}

class _GameSearchScreenState extends State<GameSearchScreen> {
  final _field = TextEditingController();
  List<GameSearchItem>? _all;
  String _query = '';
  Timer? _debounce;

  bool get _romm => isRommLibrary(widget.libraryId);
  bool get _localOnly => isLocalGamesLibrary(widget.libraryId);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final items = <GameSearchItem>[];
    if (!_localOnly) {
      await RommStore.preload();
      // Mêmes sources, dans le même ordre, que les rangées de l'écran Jeux :
      // ce qu'elles ont déjà lu resservira ici.
      final sources = <VjodGameSource>[];
      final romm = RommStore.configured ? RommStore.api : null;
      if (romm != null) {
        sources.add((libraryId: rommLibraryId, api: romm, systems: null));
      }
      if (!_romm) {
        final server = gamesApiForLibrary(widget.libraryId);
        if (server != null) {
          sources.add((libraryId: widget.libraryId, api: server, systems: null));
        }
      }
      if (sources.isNotEmpty) {
        items.addAll(await VjodGameShelvesLoader.searchItems(sources));
      }
    }
    if (!_romm) {
      final store = LocalGamesStore.instance;
      await store.load();
      for (final g in store.games) {
        items.add(GameSearchItem(
          libraryId: localGamesLibraryId,
          systemName: libretroThumbnailSystem(g.system)?.label ?? g.system,
          game: GameSummary(id: g.id, title: g.title, system: g.system, core: '', fileName: g.fileName),
          local: g,
        ));
      }
    }
    if (mounted) setState(() => _all = items);
  }

  void _open(GameSearchItem item) {
    context.push(Destinations.gameDetailOf(item.libraryId, item.game.id));
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final found = all == null ? const <GameSearchItem>[] : searchGameItems(all, _query);
    final mobile = MediaQuery.sizeOf(context).width < 600;
    final side = mobile ? 16.0 : 28.0;
    return Scaffold(
      backgroundColor: vjodPage,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 12, side, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  BackButton(color: vjodInk, onPressed: () => context.pop()),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('CHERCHER UN JEU', style: vjodDisplay(mobile ? 28 : 40)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _field,
                autofocus: true,
                style: TextStyle(color: vjodInk, fontSize: mobile ? 22 : 28, fontWeight: FontWeight.w600),
                cursorColor: vjodRed,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Titre du jeu (ex. « Sonic », « Mario Kart »)',
                  hintStyle: TextStyle(color: vjodInk.withValues(alpha: 0.5), fontSize: mobile ? 17 : 20),
                  prefixIcon: Icon(Icons.search_rounded, color: vjodInk, size: 30),
                  filled: true,
                  fillColor: vjodButton,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
                ),
                onChanged: (text) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 200), () {
                    if (mounted) setState(() => _query = text);
                  });
                },
                onSubmitted: (text) {
                  setState(() => _query = text);
                  final list = all == null ? const <GameSearchItem>[] : searchGameItems(all, text);
                  if (list.length == 1) _open(list.first);
                },
              ),
              const SizedBox(height: 14),
              Expanded(child: _results(all, found, mobile)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _message(String text) => Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16),
        ),
      );

  Widget _results(List<GameSearchItem>? all, List<GameSearchItem> found, bool mobile) {
    if (all == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (all.isEmpty) return _message('Aucun jeu à chercher pour l’instant.');
    if (_query.trim().isEmpty) return _message('Tape quelques lettres.\n${all.length} jeux en tout.');
    if (found.isEmpty) return _message('Aucun jeu trouvé.');
    final cardW = mobile ? 108.0 : 150.0;
    final imageH = cardW * RetroArtworkShape.portraitHeightRatio;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: cardW + 14,
        mainAxisSpacing: 10,
        crossAxisSpacing: 14,
        mainAxisExtent: imageH * 1.1 + 6 + 62 * textScale,
      ),
      itemCount: found.length,
      itemBuilder: (context, i) {
        final item = found[i];
        final local = item.local;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: imageH * 1.1 + 6 + 42 * textScale,
              child: GamePosterCard(
                key: ValueKey('search-${item.libraryId}-${item.game.id}'),
                imageUrl: item.cover.isEmpty ? null : item.cover,
                loadArtwork: item.cover.isNotEmpty,
                artwork: local == null
                    ? null
                    : LocalGameCover(
                        system: local.system,
                        title: local.title,
                        fileName: local.fileName,
                        width: cardW,
                        height: imageH,
                        localImagePath: local.imagePath,
                      ),
                title: item.game.title,
                fileName: item.game.fileName,
                seed: item.game.id,
                width: cardW,
                imageHeight: imageH,
                onTap: () => _open(item),
              ),
            ),
            Text(
              item.systemName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: vjodInk.withValues(alpha: 0.55), fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        );
      },
    );
  }
}
