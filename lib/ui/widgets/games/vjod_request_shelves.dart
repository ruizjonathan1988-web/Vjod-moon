// VJOD 5.51 : sous les rangées de tes consoles, les jeux populaires que tu
// n'as pas, en jaquettes « À demander », comme le filtre À demander des
// Films. Un appui ouvre la fiche SeerrNG ; « Demander » lance ROMarrNG, et
// le jeu rejoint la rangée normale une fois rangé dans RomM.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/game_requests/game_request_models.dart' as req;
import '../../../data/services/game_requests/seerrng_games_client.dart';
import '../../screens/game_requests/game_request_detail_screen.dart';
import '../game/game_poster_card.dart';
import '../game/retro_artwork_shape.dart';
import '../vjod/vjod_widgets.dart';
import 'vjod_game_shelves.dart';

/// Un titre réduit à ses lettres et chiffres, pour comparer. Pur, testé.
String vjodRequestKey(String title) =>
    title.toLowerCase().replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), '').replaceAll(RegExp(r'[^a-z0-9]'), '');

/// La console SeerrNG d'une rangée : même identifiant, ou même nom. Pur, testé.
req.GameSystem? vjodRequestSystemFor(List<req.GameSystem> systems, {required String id, required String title}) {
  final k = vjodRequestKey(title);
  for (final s in systems) {
    if (s.slug.toLowerCase() == id.toLowerCase()) return s;
  }
  for (final s in systems) {
    final n = vjodRequestKey(s.name);
    if (n.isNotEmpty && (n == k || (k.length > 3 && (n.contains(k) || k.contains(n))))) return s;
  }
  return null;
}

/// Les jeux à proposer : ni déjà dans la rangée, ni en double. Pur, testé.
List<req.CatalogGame> vjodRequestable(List<req.CatalogGame> popular, Set<String> owned, {int max = 15}) {
  final seen = <String>{};
  return [
    for (final g in popular)
      if (!owned.contains(vjodRequestKey(g.title)) && seen.add(vjodRequestKey(g.title))) g,
  ].take(max).toList();
}

typedef _RequestShelf = ({String title, req.GameSystem system, List<req.CatalogGame> games});

class VjodRequestShelves extends StatefulWidget {
  const VjodRequestShelves({super.key, required this.shelves, this.scale = 1, this.side = 16, this.maxRows = 4});

  final List<VjodGameShelf> shelves;
  final double scale;
  final double side;
  final int maxRows;

  @override
  State<VjodRequestShelves> createState() => _VjodRequestShelvesState();
}

class _VjodRequestShelvesState extends State<VjodRequestShelves> {
  static List<_RequestShelf>? _cache;
  static DateTime? _cacheAt;
  static String _cacheKey = '';

  List<_RequestShelf> _rows = const [];
  SeerrngGamesClient? _client;

  @override
  void initState() {
    super.initState();
    if (GetIt.instance.isRegistered<SeerrngGamesClient>()) {
      final c = GetIt.instance<SeerrngGamesClient>();
      if (c.isConfigured) {
        _client = c;
        unawaited(_load());
      }
    }
  }

  @override
  void didUpdateWidget(VjodRequestShelves old) {
    super.didUpdateWidget(old);
    if (_client != null && _keyOf(old.shelves) != _keyOf(widget.shelves)) unawaited(_load());
  }

  static String _keyOf(List<VjodGameShelf> shelves) => [for (final s in shelves) s.system.id].join('|');

  Future<void> _load() async {
    final client = _client!;
    final key = _keyOf(widget.shelves);
    final at = _cacheAt;
    if (_cache != null && _cacheKey == key && at != null && DateTime.now().difference(at) < const Duration(minutes: 10)) {
      setState(() => _rows = _cache!);
      return;
    }
    try {
      final systems = await client.systems();
      final rows = <_RequestShelf>[];
      final used = <String>{};
      for (final shelf in widget.shelves) {
        if (rows.length >= widget.maxRows) break;
        final title = vjodShelfTitle(shelf.system);
        final system = vjodRequestSystemFor(systems, id: shelf.system.id, title: title);
        if (system == null || !used.add(system.slug)) continue;
        final owned = {for (final g in shelf.games) vjodRequestKey(g.game.title)};
        final games = vjodRequestable(await client.popular(system, limit: 30), owned);
        if (games.isNotEmpty) rows.add((title: title, system: system, games: games));
      }
      _cache = rows;
      _cacheAt = DateTime.now();
      _cacheKey = key;
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      debugPrint('[À demander] $e');
    }
  }

  void _open(_RequestShelf row, req.CatalogGame game) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GameRequestDetailScreen(game: game, system: row.system, client: _client!),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty) return const SizedBox.shrink();
    final s = widget.scale;
    final cardW = 128 * s;
    final imageH = cardW * RetroArtworkShape.portraitHeightRatio;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final rowH = imageH * 1.1 + 6 + 42 * textScale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final row in _rows) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(widget.side, 22 * s, widget.side, 8 * s),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: 'À DEMANDER · ${row.title.toUpperCase()}', style: vjodDisplay(24 * s)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            height: rowH,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.fromLTRB(widget.side, imageH * 0.05, widget.side, 0),
              itemCount: row.games.length,
              separatorBuilder: (_, _) => SizedBox(width: 14 * s),
              itemBuilder: (context, i) {
                final g = row.games[i];
                return Opacity(
                  opacity: 0.62,
                  child: GamePosterCard(
                    key: ValueKey('ask-${row.system.slug}-${g.igdbId}'),
                    imageUrl: g.coverUrl,
                    loadArtwork: g.coverUrl != null,
                    title: g.title,
                    fileName: '',
                    seed: '${g.igdbId}',
                    width: cardW,
                    imageHeight: imageH,
                    badge: const _AskBadge(),
                    onTap: () => _open(row, g),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// « À DEMANDER », au même endroit et du même style que « PRÊT ».
class _AskBadge extends StatelessWidget {
  const _AskBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xE6101012), borderRadius: BorderRadius.circular(4)),
        child: const Text(
          'À DEMANDER',
          style: TextStyle(color: Color(0xFFF2EDE4), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6),
        ),
      );
}
