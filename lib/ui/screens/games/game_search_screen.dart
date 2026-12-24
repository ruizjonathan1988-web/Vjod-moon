// VJOD : la loupe de l'écran Jeux, comme celle de Direct. On tape quelques
// lettres et les jeux de toutes les consoles apparaissent (RomM, serveur et
// appareil), avec leur console sous la jaquette ; un appui ouvre la fiche.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';

import '../../../util/game_cores.dart';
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
  const GameSearchScreen({super.key, required this.libraryId, this.pick = false});

  /// VJOD 5.89 : on choisit le jeu d'un tournoi. Un appui rend le jeu au lieu
  /// d'ouvrir sa fiche ; ceux de l'appareil, que les autres n'ont pas, sont
  /// laissés de côté.
  final bool pick;

  /// La bibliothèque d'où l'on vient (voir [gameSearchScope]).
  final String libraryId;

  @override
  State<GameSearchScreen> createState() => _GameSearchScreenState();
}

class _GameSearchScreenState extends State<GameSearchScreen> {
  final _field = TextEditingController();

  /// Les jeux lus jusqu'ici, null avant les premiers.
  List<GameSearchItem>? _all;

  /// Les consoles pas encore lues, et si certaines n'ont pas répondu.
  int _left = 0;
  bool _missing = false;

  /// « Réessayer » relit ; il reste à l'écran jusqu'à la réponse : effacé sous
  /// la télécommande, il renverrait au champ et rouvrirait le clavier.
  bool _retrying = false;
  final _retryFocus = FocusNode(debugLabel: 'recherche-reessayer');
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
    _retryFocus.dispose();
    _field.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final scope = gameSearchScope(rommLibrary: _romm, localLibrary: _localOnly);
    final device = scope.device && !widget.pick
        ? await loadLocalGameItems()
        : const <GameSearchItem>[];
    void show(List<GameSearchItem> items, {int left = 0, bool missing = false}) {
      if (!mounted) return;
      if (_retrying && (left > 0 || missing)) {
        // Pas encore : ce qui était déjà lu ne quitte pas l'écran.
        missing = true;
        if (items.length + device.length < (_all?.length ?? 0)) {
          return setState(() => _left = left);
        }
      }
      // Le bouton va partir : la sélection passe aux jeux trouvés.
      if (!missing && _retryFocus.hasFocus) {
        _retryFocus.focusInDirection(TraversalDirection.down);
      }
      setState(() {
        _all = [
          for (final item in items)
            if (!widget.pick || gameCoreSupported(item.game.core)) item,
          ...device,
        ];
        _left = left;
        _missing = missing;
      });
    }

    // Mêmes sources, dans le même ordre, que les rangées de l'écran Jeux :
    // ce qu'elles ont déjà lu resservira ici.
    final sources = <VjodGameSource>[];
    if (scope.romm) {
      await RommStore.preload();
      final romm = RommStore.configured ? RommStore.api : null;
      if (romm != null) {
        sources.add((libraryId: rommLibraryId, api: romm, systems: null));
      }
    }
    if (scope.server) {
      final server = gamesApiForLibrary(widget.libraryId);
      if (server != null) {
        sources.add((libraryId: widget.libraryId, api: server, systems: null));
      }
    }
    if (sources.isEmpty) return show(const []);
    // Chaque console s'ajoute dès qu'elle est lue : on peut chercher avant que
    // la plus lente ait répondu.
    final read = await VjodGameShelvesLoader.searchItems(
      sources,
      // La dernière console finie n'est pas la fin : seul le retour dit s'il en
      // manque. Le prendre pour une réussite retirait « Réessayer » un instant
      // et envoyait la sélection sur les jeux après un nouvel échec.
      onProgress: (items, left) {
        if (left > 0) show(items, left: left);
      },
    );
    show(read.items, missing: read.missing);
  }

  void _retry() {
    if (_retrying) return;
    setState(() => _retrying = true);
    RommStore.forgetMaTvProbe();
    unawaited(
      _load().whenComplete(() {
        if (mounted) setState(() => _retrying = false);
      }),
    );
  }

  void _open(GameSearchItem item) {
    if (widget.pick) {
      context.pop(item);
      return;
    }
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
                    child: Text(widget.pick ? 'LE JEU DU TOURNOI' : 'CHERCHER UN JEU', style: vjodDisplay(mobile ? 28 : 40)),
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
                  if (list.length == 1 && _left == 0) _open(list.first);
                },
              ),
              const SizedBox(height: 14),
              if (_left > 0 || _missing) _status(),
              Expanded(child: _results(all, found, mobile)),
            ],
          ),
        ),
      ),
    );
  }

  /// Ce qui manque encore à la liste.
  Widget _status() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          spacing: 14,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _retrying
                  ? 'Nouvel essai…'
                  : _missing
                  ? (RommStore.silent || RommStore.refused
                        ? RommStore.failure
                        : 'Certaines consoles n\'ont pas répondu.')
                  : _left == 1
                  ? 'Encore une console à lire…'
                  : 'Encore $_left consoles à lire…',
              style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 15),
            ),
            if (_missing)
              VjodFocusable(
                focusNode: _retryFocus,
                onTap: _retry,
                builder: (context, focused) =>
                    VjodButton(label: 'Réessayer', compact: true, ringed: focused, onTap: _retry),
              ),
          ],
        ),
      );

  Widget _message(String text) => Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16),
        ),
      );

  static String _keyOf(GameSearchItem item) => 'trouve-${item.libraryId}-${item.game.id}';

  Widget _results(List<GameSearchItem>? all, List<GameSearchItem> found, bool mobile) {
    if (all == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (all.isEmpty) {
      return _left > 0 || _retrying
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          // Ce qui manque est déjà dit au-dessus.
          : _missing
          ? const SizedBox.shrink()
          : _message('Aucun jeu à chercher pour l’instant.');
    }
    if (_query.trim().isEmpty) {
      return _message('Tape quelques lettres.\n${all.length} jeux ${_left > 0 || _missing ? 'pour l’instant' : 'en tout'}.');
    }
    if (found.isEmpty) {
      return _message(_left > 0 || _missing ? 'Aucun jeu trouvé pour l’instant.' : 'Aucun jeu trouvé.');
    }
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
      // Une console lue plus tard s'insère dans la liste : la jaquette choisie
      // à la télécommande la suit au lieu de perdre la sélection.
      findChildIndexCallback: (key) {
        final at = found.indexWhere((item) => ValueKey(_keyOf(item)) == key);
        return at < 0 ? null : at;
      },
      itemBuilder: (context, i) {
        final item = found[i];
        final local = item.local;
        return Column(
          key: ValueKey(_keyOf(item)),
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
