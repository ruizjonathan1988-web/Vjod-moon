// VJOD 5.45 : l'onglet Jeux présente ses jeux comme Films et Séries, en
// rangées de jaquettes (une par console), au lieu d'une carte « RomM » et de
// tuiles de consoles à ouvrir une à une. Les jeux de RomM et ceux du serveur
// se suivent ; « Tout voir » ouvre la console entière.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/games/local_game_thumbnails.dart';
import '../../../data/services/games/local_games.dart';
import '../../../util/games/game_ready.dart';
import '../../../util/games/game_search.dart';
import '../../../util/games/merged_game_library.dart';
import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../../util/focus/dpad_keys.dart';
import '../game/game_poster_card.dart';
import '../game/retro_artwork_shape.dart';
import '../vjod/vjod_widgets.dart';

/// Une source de jeux : une bibliothèque et l'API qui la sert.
///
/// [systems] : les consoles déjà lues par l'écran (pas de second appel).
typedef VjodGameSource = ({String libraryId, GamesApi api, List<GameSystem>? systems});

/// Un jeu prêt à afficher, avec l'adresse de sa jaquette (vide si aucune).
typedef VjodShelfGame = ({GameSummary game, String cover});

/// Une rangée : une console d'une bibliothèque et ses premiers jeux.
class VjodGameShelf {
  final String libraryId;
  final GameSystem system;
  final List<VjodShelfGame> games;

  const VjodGameShelf({required this.libraryId, required this.system, required this.games});
}

/// Les consoles d'une source à montrer en rangées : celles qui ont des jeux,
/// les mieux fournies d'abord, [maxRows] au plus (toutes en pratique : RomM
/// en a une vingtaine, et la PS1 tombait au-delà de 12). Pur, testé.
List<GameSystem> vjodShelfSystems(List<GameSystem> systems, {int maxRows = 40}) {
  final withGames = [for (final s in systems) if (s.gameCount > 0) s]
    ..sort((a, b) {
      final byCount = b.gameCount.compareTo(a.gameCount);
      return byCount != 0 ? byCount : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return withGames.length > maxRows ? withGames.sublist(0, maxRows) : withGames;
}

/// Le nom affiché d'une console : celui de RomM (« Sega Mega Drive/Genesis »)
/// tel quel ; un nom de dossier du serveur (« dc », « gba ») devient celui de
/// sa console (« Dreamcast »). Pur, testé.
String vjodShelfTitle(GameSystem s) {
  if (s.name.contains(' ')) return s.name;
  return libretroThumbnailSystem(s.core)?.label ?? libretroThumbnailSystem(s.id)?.label ?? s.name;
}

/// Les clés d'une console pour repérer un doublon : même nom (sans
/// ponctuation), ou même émulateur et même nombre de jeux. RomM et le serveur
/// lisent souvent le même dossier, et RomM garde parfois deux plateformes
/// pour la même console. Pur, testé.
Set<String> vjodShelfKeys(GameSystem s) => {
  'nom:${s.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}',
  if (s.core.isNotEmpty) 'emu:${s.core.toLowerCase()}#${s.gameCount}',
};

/// Retire d'une liste les consoles déjà montrées ([seen] est complété).
List<GameSystem> vjodShelfDedupe(List<GameSystem> systems, Set<String> seen) {
  final out = <GameSystem>[];
  for (final s in systems) {
    final keys = vjodShelfKeys(s);
    if (keys.any(seen.contains)) continue;
    seen.addAll(keys);
    out.add(s);
  }
  return out;
}

/// Les jeux d'une rangée : avec jaquette d'abord (la rangée a de l'allure),
/// l'ordre de la source gardé sinon, [perRow] au plus. Pur, testé.
List<VjodShelfGame> vjodShelfGames(List<VjodShelfGame> games, {int perRow = 24}) {
  final withCover = [for (final g in games) if (g.cover.isNotEmpty) g];
  final without = [for (final g in games) if (g.cover.isEmpty) g];
  final all = [...withCover, ...without];
  return all.length > perRow ? all.sublist(0, perRow) : all;
}

/// Charge les rangées des sources, gardées 10 minutes le temps de la
/// session : revenir sur Jeux ne recharge pas tout.
class VjodGameShelvesLoader {
  static final Map<String, ({DateTime at, List<VjodGameShelf> shelves, List<GameSearchItem> all})>
      _cache = {};

  static List<VjodGameShelf>? cached(List<VjodGameSource> sources) => _hit(sources)?.shelves;

  static ({DateTime at, List<VjodGameShelf> shelves, List<GameSearchItem> all})? _hit(
    List<VjodGameSource> sources,
  ) {
    final hit = _cache[_key(sources)];
    if (hit == null || DateTime.now().difference(hit.at) > const Duration(minutes: 10)) return null;
    return hit;
  }

  /// Tous les jeux des sources (pas seulement les 24 d'une rangée), pour la
  /// recherche : lus en même temps que les rangées, donc rien de plus à
  /// télécharger quand on revient de l'écran Jeux.
  static Future<List<GameSearchItem>> searchItems(List<VjodGameSource> sources) async {
    final hit = _hit(sources);
    if (hit != null) return hit.all;
    await load(sources);
    return _hit(sources)?.all ?? const [];
  }

  static String _key(List<VjodGameSource> sources) => sources.map((s) => s.libraryId).join('|');

  static Future<List<VjodGameShelf>> load(List<VjodGameSource> sources) async {
    final hit = cached(sources);
    if (hit != null) return hit;
    final out = <VjodGameShelf>[];
    final all = <GameSearchItem>[];
    final seen = <String>{};
    for (final source in sources) {
      List<GameSystem> systems;
      try {
        systems = source.systems ??
            await source.api.getSystems(source.libraryId).timeout(const Duration(seconds: 12));
      } catch (e) {
        debugPrint('[Jeux] consoles de ${source.libraryId} : $e');
        continue;
      }
      final picked = vjodShelfDedupe(vjodShelfSystems(systems), seen);
      final rows = await Future.wait([
        for (final system in picked)
          Future.sync(() => source.api.getGames(source.libraryId, system: system.id))
              .timeout(const Duration(seconds: 15))
              .then<VjodGameShelf?>((games) {
                final systemName = vjodShelfTitle(system);
                for (final g in games) {
                  all.add(GameSearchItem(
                    libraryId: source.libraryId,
                    systemName: systemName,
                    game: g,
                    cover: source.api.thumbUrl(libraryId: source.libraryId, gameId: g.id),
                  ));
                }
                final shown = vjodShelfGames([
                  for (final g in games)
                    (
                      game: g,
                      cover: source.api.thumbUrl(libraryId: source.libraryId, gameId: g.id),
                    ),
                ]);
                if (shown.isEmpty) return null;
                return VjodGameShelf(libraryId: source.libraryId, system: system, games: shown);
              })
              .catchError((Object e) {
                debugPrint('[Jeux] ${system.name} : $e');
                return null;
              }),
      ]);
      out.addAll(rows.whereType<VjodGameShelf>());
    }
    _cache[_key(sources)] = (at: DateTime.now(), shelves: out, all: all);
    return out;
  }
}

/// Les rangées de jaquettes, au style de Films et Séries (titre Anton).
///
/// À la télécommande : Haut depuis une jaquette va sur « Tout voir » de sa
/// rangée, Bas depuis « Tout voir » revient sur cette jaquette. Sans ça, le
/// bouton, tout à droite, n'était sous aucune jaquette (chacune se centre à
/// l'écran) et Haut sautait directement à la rangée du dessus.
class VjodGameShelves extends StatefulWidget {
  final List<VjodGameShelf> shelves;
  final double scale;
  final double side;
  final void Function(VjodGameShelf shelf, GameSummary game) onOpenGame;
  final void Function(VjodGameShelf shelf) onOpenSystem;
  final bool autofocusFirst;

  const VjodGameShelves({
    super.key,
    required this.shelves,
    required this.onOpenGame,
    required this.onOpenSystem,
    this.scale = 1,
    this.side = 16,
    this.autofocusFirst = false,
  });

  @override
  State<VjodGameShelves> createState() => _VjodGameShelvesState();
}

class _VjodGameShelvesState extends State<VjodGameShelves> {
  /// Le bouton « Tout voir » de chaque rangée.
  final List<FocusNode> _seeAll = [];

  /// La dernière jaquette quittée vers « Tout voir », par rangée.
  final Map<int, FocusNode> _cameFrom = {};

  FocusNode _seeAllNode(int r) {
    while (_seeAll.length <= r) {
      _seeAll.add(FocusNode(debugLabel: 'tout-voir-${_seeAll.length}'));
    }
    return _seeAll[r];
  }

  @override
  void dispose() {
    for (final n in _seeAll) {
      n.dispose();
    }
    super.dispose();
  }

  KeyEventResult _cardKey(int r, FocusNode card, KeyEvent event) {
    if (!event.isActionable || !event.logicalKey.isUpKey) return KeyEventResult.ignored;
    _cameFrom[r] = card;
    _seeAllNode(r).requestFocus();
    return KeyEventResult.handled;
  }

  KeyEventResult _seeAllKey(int r, KeyEvent event) {
    if (!event.isActionable || !event.logicalKey.isDownKey) return KeyEventResult.ignored;
    final back = _cameFrom[r];
    if (back == null || back.context == null || !back.canRequestFocus) return KeyEventResult.ignored;
    back.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final shelves = widget.shelves;
    final s = widget.scale;
    final side = widget.side;
    final cardW = 128 * s;
    final imageH = cardW * RetroArtworkShape.portraitHeightRatio;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final rowH = imageH * 1.1 + 6 + 42 * textScale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var r = 0; r < shelves.length; r++) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(side, 22 * s, side, 8 * s),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: vjodShelfTitle(shelves[r].system).toUpperCase(), style: vjodDisplay(24 * s)),
                      TextSpan(
                        text: '   ${shelves[r].system.gameCount} jeux',
                        style: TextStyle(color: vjodInk.withValues(alpha: 0.55), fontSize: 14 * s, fontWeight: FontWeight.w600),
                      ),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Builder(
                  builder: (buttonContext) => VjodFocusable(
                    key: ValueKey('tout-voir-${shelves[r].libraryId}-${shelves[r].system.id}'),
                    focusNode: _seeAllNode(r),
                    onTap: () => widget.onOpenSystem(shelves[r]),
                    onKeyEvent: (_, event) => _seeAllKey(r, event),
                    onFocusChange: (f) {
                      if (!f) return;
                      Scrollable.ensureVisible(
                        buttonContext,
                        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                        duration: const Duration(milliseconds: 200),
                      );
                    },
                    builder: (context, focused) => VjodButton(
                      label: 'Tout voir',
                      compact: true,
                      ringed: focused,
                      scale: s,
                      onTap: () => widget.onOpenSystem(shelves[r]),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: rowH,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.fromLTRB(side, imageH * 0.05, side, 0),
              itemCount: shelves[r].games.length,
              separatorBuilder: (_, _) => SizedBox(width: 14 * s),
              itemBuilder: (context, i) {
                final g = shelves[r].games[i];
                return GamePosterCard(
                  key: ValueKey('shelf-${shelves[r].libraryId}-${g.game.id}'),
                  imageUrl: g.cover.isEmpty ? null : g.cover,
                  loadArtwork: g.cover.isNotEmpty,
                  // VJOD 5.50 : déjà sur l'appareil, part tout de suite.
                  badge: GameReady.knownReady(g.game.id) ? const VjodReadyBadge() : null,
                  title: g.game.title,
                  fileName: g.game.fileName,
                  seed: g.game.id,
                  width: cardW,
                  imageHeight: imageH,
                  autofocus: widget.autofocusFirst && r == 0 && i == 0,
                  onKeyEvent: (node, event) => _cardKey(r, node, event),
                  onTap: () => widget.onOpenGame(shelves[r], g.game),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// La pastille « Prêt » d'un jeu déjà sur l'appareil, au même endroit et du
/// même style que les autres pastilles des jaquettes.
class VjodReadyBadge extends StatelessWidget {
  const VjodReadyBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xE6101012),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Text(
          'PRÊT',
          style: TextStyle(color: Color(0xFFF2EDE4), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6),
        ),
      );
}

/// Tous les jeux que VJOD connaît (RomM, serveur, appareil), pour les
/// demander à la voix sans passer par l'écran Jeux.
Future<List<GameSearchItem>> loadAllGameItems() async {
  final sources = <VjodGameSource>[];
  await RommStore.preload();
  final romm = RommStore.configured ? RommStore.api : null;
  if (romm != null) sources.add((libraryId: rommLibraryId, api: romm, systems: null));
  final server = GetIt.instance.isRegistered<MediaServerClient>()
      ? GetIt.instance<MediaServerClient>().gamesApi
      : null;
  if (server != null) {
    try {
      for (final library in await server.getLibraries()) {
        sources.add((libraryId: library.id, api: server, systems: null));
      }
    } catch (e) {
      debugPrint('[Jeux] bibliothèques du serveur : $e');
    }
  }
  return [
    if (sources.isNotEmpty) ...await VjodGameShelvesLoader.searchItems(sources),
    ...await loadLocalGameItems(),
  ];
}

/// Les jeux de l'appareil.
Future<List<GameSearchItem>> loadLocalGameItems() async {
  final store = LocalGamesStore.instance;
  await store.load();
  return [
    for (final g in store.games)
      GameSearchItem(
        libraryId: localGamesLibraryId,
        systemName: libretroThumbnailSystem(g.system)?.label ?? g.system,
        game: GameSummary(id: g.id, title: g.title, system: g.system, core: '', fileName: g.fileName),
        local: g,
      ),
  ];
}
