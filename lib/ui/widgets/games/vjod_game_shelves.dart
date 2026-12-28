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
import '../../../util/games/game_lists.dart';
import '../../../util/games/game_ready.dart';
import '../../../util/games/game_search.dart';
import '../../../util/games/merged_game_library.dart';
import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../../util/focus/dpad_keys.dart';
import '../game/game_poster_card.dart';
import '../vjod/vjod_widgets.dart';
import 'game_cartridge.dart';
import 'vjod_recent_games.dart';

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

/// Une console à lire, et sa source.
typedef _ShelfRow = ({VjodGameSource source, GameSystem system});

/// Lit les rangées des sources. Les listes restent en mémoire ([GameLists]) :
/// revenir sur Jeux ne recharge rien, et ce qui a échoué est redemandé.
class VjodGameShelvesLoader {
  /// Trois consoles à la fois : toutes ensemble, elles étouffaient une petite
  /// box, et RomM avec.
  static const int _readers = 3;

  /// Les rangées si tout est déjà en mémoire, sans rien demander, sinon null.
  static List<VjodGameShelf>? cached(List<VjodGameSource> sources) {
    final systems = <List<GameSystem>>[];
    for (final source in sources) {
      final known =
          source.systems ?? GameLists.knownSystems(source.api, source.libraryId);
      if (known == null) return null;
      systems.add(known);
    }
    final out = <VjodGameShelf>[];
    for (final row in _rowsOf(sources, systems)) {
      final games = GameLists.knownFirst(
        row.source.api,
        row.source.libraryId,
        row.system.id,
        count: row.system.gameCount,
      );
      if (games == null) return null;
      final shelf = _shelfOf(row, games);
      if (shelf != null) out.add(shelf);
    }
    return out;
  }

  /// Les rangées, lues dans l'ordre où elles s'affichent. [onProgress] reçoit
  /// celles du haut dès qu'elles sont prêtes : la suite s'ajoute dessous, rien
  /// ne bouge sous la télécommande. [missing] : des consoles n'ont pas
  /// répondu.
  static Future<({List<VjodGameShelf> shelves, bool missing})> load(
    List<VjodGameSource> sources, {
    void Function(List<VjodGameShelf> shelves)? onProgress,
  }) async {
    final systems = await _systemsOf(sources);
    final rows = _rowsOf(sources, [for (final s in systems) s ?? const []]);
    final shelves = <int, VjodGameShelf>{};
    final finished = <int>{};
    var top = 0;
    List<VjodGameShelf> until(int end) => [
      for (var i = 0; i < end; i++)
        if (shelves[i] case final shelf?) shelf,
    ];
    final complete = await _readEach(
      rows,
      (i) async {
        final (:source, :system) = rows[i];
        final shelf = _shelfOf(
          rows[i],
          await GameLists.first(
            source.api,
            source.libraryId,
            system.id,
            count: system.gameCount,
          ),
        );
        if (shelf != null) shelves[i] = shelf;
      },
      (i) {
        finished.add(i);
        final before = top;
        while (finished.contains(top)) {
          top++;
        }
        if (top > before) onProgress?.call(until(top));
      },
    );
    return (
      shelves: until(rows.length),
      missing: !complete || systems.contains(null),
    );
  }

  /// Tous les jeux des sources (pas seulement ceux des rangées), pour la
  /// recherche. [onProgress] : ceux lus jusqu'ici, et le nombre de consoles
  /// qui restent.
  static Future<({List<GameSearchItem> items, bool missing})> searchItems(
    List<VjodGameSource> sources, {
    void Function(List<GameSearchItem> items, int left)? onProgress,
  }) async {
    final systems = await _systemsOf(sources);
    final rows = _rowsOf(sources, [for (final s in systems) s ?? const []]);
    final found = <int, List<GameSearchItem>>{};
    List<GameSearchItem> all() => [
      for (var i = 0; i < rows.length; i++) ...?found[i],
    ];
    var left = rows.length;
    final complete = await _readEach(
      rows,
      (i) async {
        final (:source, :system) = rows[i];
        final games = await GameLists.all(
          source.api,
          source.libraryId,
          system.id,
          count: system.gameCount,
        );
        found[i] = _indexed[games] ??= [
          for (final game in games)
            GameSearchItem(
              libraryId: source.libraryId,
              systemName: vjodShelfTitle(system),
              game: game,
              cover: source.api.thumbUrl(
                libraryId: source.libraryId,
                gameId: game.id,
              ),
            ),
        ];
      },
      (i) {
        left--;
        onProgress?.call(all(), left);
      },
    );
    return (items: all(), missing: !complete || systems.contains(null));
  }

  /// Les titres déjà préparés pour la recherche, tant que [GameLists] garde
  /// la liste.
  static final Expando<List<GameSearchItem>> _indexed = Expando();

  /// Les consoles de chaque source, null pour celle qui ne répond pas.
  static Future<List<List<GameSystem>?>> _systemsOf(
    List<VjodGameSource> sources,
  ) => Future.wait([
    for (final source in sources)
      if (source.systems case final known?)
        Future<List<GameSystem>?>.value(known)
      else
        GameLists.systems(source.api, source.libraryId)
            .timeout(const Duration(seconds: 12))
            .then<List<GameSystem>?>(
              (systems) => systems,
              onError: (Object e) {
                debugPrint('[Jeux] consoles de ${source.libraryId} : $e');
                return null;
              },
            ),
  ]);

  static List<_ShelfRow> _rowsOf(
    List<VjodGameSource> sources,
    List<List<GameSystem>> systems,
  ) {
    final seen = <String>{};
    return [
      for (var i = 0; i < sources.length; i++)
        for (final system in vjodShelfDedupe(vjodShelfSystems(systems[i]), seen))
          (source: sources[i], system: system),
    ];
  }

  /// Appelle [read] pour chaque rangée, puis [done]. Rend faux s'il en manque.
  static Future<bool> _readEach(
    List<_ShelfRow> rows,
    Future<void> Function(int row) read,
    void Function(int row) done,
  ) async {
    var complete = true;
    var next = 0;
    // Les échecs de suite d'une source : après trois, elle est coupée, et
    // attendre chaque console prendrait des minutes.
    final failures = <String, int>{};
    Future<void> reader() async {
      while (next < rows.length) {
        final i = next++;
        final (:source, :system) = rows[i];
        final failed = failures[source.libraryId] ?? 0;
        if (failed >= 3) {
          complete = false;
        } else {
          try {
            await read(i).timeout(const Duration(seconds: 45));
            failures[source.libraryId] = 0;
          } catch (e) {
            debugPrint('[Jeux] ${system.name} : $e');
            failures[source.libraryId] = failed + 1;
            complete = false;
          }
        }
        done(i);
      }
    }

    await Future.wait([for (var k = 0; k < _readers; k++) reader()]);
    return complete;
  }

  static VjodGameShelf? _shelfOf(_ShelfRow row, List<GameSummary> games) {
    final (:source, :system) = row;
    final shown = <VjodShelfGame>[];
    var covers = 0;
    for (final game in games) {
      final cover = source.api.thumbUrl(
        libraryId: source.libraryId,
        gameId: game.id,
      );
      shown.add((game: game, cover: cover));
      // La rangée est pleine de jaquettes : la suite n'y changerait rien.
      if (cover.isNotEmpty && ++covers >= 24) break;
    }
    if (shown.isEmpty) return null;
    return VjodGameShelf(
      libraryId: source.libraryId,
      system: system,
      games: vjodShelfGames(shown),
    );
  }
}

/// Une rangée de jeux, en cartouches de leur console.
///
/// À la télécommande : Haut depuis une jaquette va sur « Tout voir » de sa
/// rangée, Bas depuis « Tout voir » revient sur cette jaquette. Sans ça, le
/// bouton, tout à droite, n'était sous aucune jaquette (chacune se centre à
/// l'écran) et Haut sautait directement à la rangée du dessus.
///
/// Une rangée par élément de la liste de l'écran : seules celles qu'on voit
/// (et leurs voisines) se construisent et demandent leurs jaquettes.
class VjodGameShelfRow extends StatefulWidget {
  final VjodGameShelf shelf;
  final double scale;
  final double side;
  final void Function(VjodGameShelf shelf, GameSummary game) onOpenGame;
  final void Function(VjodGameShelf shelf) onOpenSystem;

  /// Le premier jeu prend le focus (la première rangée, sur la TV).
  final bool autofocus;

  VjodGameShelfRow({
    required this.shelf,
    required this.onOpenGame,
    required this.onOpenSystem,
    this.scale = 1,
    this.side = 16,
    this.autofocus = false,
  }) : super(key: ValueKey('rangee-${shelf.libraryId}-${shelf.system.id}'));

  @override
  State<VjodGameShelfRow> createState() => _VjodGameShelfRowState();
}

class _VjodGameShelfRowState extends State<VjodGameShelfRow> {
  final FocusNode _seeAll = FocusNode(debugLabel: 'tout-voir');

  /// La dernière jaquette quittée vers « Tout voir ».
  FocusNode? _cameFrom;

  @override
  void dispose() {
    _seeAll.dispose();
    super.dispose();
  }

  KeyEventResult _cardKey(FocusNode card, KeyEvent event) {
    if (!event.isActionable || !event.logicalKey.isUpKey) return KeyEventResult.ignored;
    _cameFrom = card;
    _seeAll.requestFocus();
    return KeyEventResult.handled;
  }

  KeyEventResult _seeAllKey(KeyEvent event) {
    if (!event.isActionable || !event.logicalKey.isDownKey) return KeyEventResult.ignored;
    final back = _cameFrom;
    if (back == null || back.context == null || !back.canRequestFocus) return KeyEventResult.ignored;
    back.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final shelf = widget.shelf;
    final s = widget.scale;
    final side = widget.side;
    final fit = GameShelfFit.of(MediaQuery.sizeOf(context).width, scale: s, side: side);
    final console = vjodConsoleOfSystem(shelf.system);
    final shells = [
      for (final g in shelf.games)
        gameShellOf(console, system: shelf.system.name, fileName: g.game.fileName),
    ];
    final slot = fit.slotOf(shells);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 22 * s, side, 8 * s),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    if (console != null)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: EdgeInsets.only(right: 10 * s),
                          child: GameConsoleIcon(console, height: 26 * s),
                        ),
                      ),
                    TextSpan(
                      text: vjodShelfTitle(shelf.system),
                      style: TextStyle(color: vjodInk, fontSize: 24 * s, fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: '   ${shelf.system.gameCount} jeux',
                      style: TextStyle(color: vjodInk.withValues(alpha: 0.55), fontSize: 16 * s),
                    ),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Builder(
                builder: (buttonContext) => VjodFocusable(
                  key: ValueKey('tout-voir-${shelf.libraryId}-${shelf.system.id}'),
                  focusNode: _seeAll,
                  onTap: () => widget.onOpenSystem(shelf),
                  onKeyEvent: (_, event) => _seeAllKey(event),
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
                    onTap: () => widget.onOpenSystem(shelf),
                  ),
                ),
              ),
            ],
          ),
        ),
        VjodCartridgeRow(
          // Retrouve sa place quand on remonte jusqu'à elle.
          listKey: PageStorageKey<String>('jeux-${shelf.libraryId}-${shelf.system.id}'),
          count: shelf.games.length,
          scale: s,
          side: side,
          fit: fit,
          slot: slot,
          card: (i) {
              final g = shelf.games[i];
              final size = fit.sizeOf(shells[i]);
              return GamePosterCard(
                key: ValueKey('shelf-${shelf.libraryId}-${g.game.id}'),
                imageUrl: g.cover.isEmpty ? null : g.cover,
                loadArtwork: g.cover.isNotEmpty,
                // VJOD 5.50 : déjà sur l'appareil, part tout de suite.
                badge: GameReady.knownReady(g.game.id) ? const VjodReadyBadge() : null,
                title: g.game.title,
                fileName: g.game.fileName,
                seed: g.game.id,
                width: size.width,
                imageHeight: size.height,
                artworkSlotHeight: slot,
                textWidth: fit.pitch - 14 * s,
                autofocus: widget.autofocus && i == 0,
                onKeyEvent: _cardKey,
                shell: shells[i],
                shelfScale: s,
                onTap: () => widget.onOpenGame(shelf, g.game),
              );
          },
        ),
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
    if (sources.isNotEmpty)
      ...(await VjodGameShelvesLoader.searchItems(sources)).items,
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
