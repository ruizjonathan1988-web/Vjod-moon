// VJOD 5.51 : sous les rangées de tes consoles, les jeux populaires que tu
// n'as pas, en jaquettes « À demander », comme le filtre À demander des
// Films. Un appui ouvre la fiche SeerrNG ; « Demander » lance ROMarrNG, et
// le jeu rejoint la rangée normale une fois rangé dans RomM.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/game_requests/game_request_models.dart' as req;
import '../../../data/services/game_requests/seerrng_games_client.dart';
import '../../../util/game_library.dart';
import '../../../util/games/game_lists.dart';
import '../../../util/games/romm_service.dart';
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

/// Les jeux à proposer : ni déjà à la maison, ni en double. Pur, testé.
List<req.CatalogGame> vjodRequestable(List<req.CatalogGame> popular, Set<String> owned, {int max = 15}) {
  final seen = <String>{};
  return [
    for (final g in popular)
      if (!owned.contains(vjodRequestKey(g.title)) && seen.add(vjodRequestKey(g.title))) g,
  ].take(max).toList();
}

typedef _RequestShelf = ({String title, req.GameSystem system, List<req.CatalogGame> games});

/// Les rangées lues, et la panne s'il en manque (null : tout est là).
typedef _RequestRead = ({List<_RequestShelf> rows, String? failure});

class VjodRequestShelves extends StatefulWidget {
  const VjodRequestShelves({super.key, required this.shelves, this.scale = 1, this.side = 16});

  final List<VjodGameShelf> shelves;
  final double scale;
  final double side;

  /// Cherche les jeux dès que les rangées des consoles sont là, sans attendre
  /// qu'on arrive en bas : des rangées qui surgissent alors décaleraient ce
  /// qu'on regarde.
  static void prepare(List<VjodGameShelf> shelves) {
    if (shelves.isNotEmpty) unawaited(_VjodRequestShelvesState._read(shelves));
  }

  @override
  State<VjodRequestShelves> createState() => _VjodRequestShelvesState();
}

class _VjodRequestShelvesState extends State<VjodRequestShelves> {
  static const int _maxRows = 4;

  /// Après tant de consoles de suite sans réponse, on n'interroge pas les
  /// autres : chacune ferait attendre le message de panne.
  static const int _maxSilent = 2;

  /// La dernière lecture (en cours ou finie), et ce qu'elle a donné.
  static Future<_RequestRead>? _reading;
  static List<_RequestShelf>? _ready;
  static DateTime? _readyAt;
  static String _readKey = '';

  List<_RequestShelf> _rows = const [];

  /// Pourquoi il manque des jeux à demander, et si on réessaie en ce moment.
  String? _failure;
  bool _retrying = false;

  /// Les demandes déjà faites : leur jaquette dit où elles en sont.
  List<req.GameRequest> _asked = const [];
  int _askedSeq = 0;

  static SeerrngGamesClient? get _client {
    if (!GetIt.instance.isRegistered<SeerrngGamesClient>()) return null;
    final client = GetIt.instance<SeerrngGamesClient>();
    return client.isConfigured ? client : null;
  }

  @override
  void initState() {
    super.initState();
    if (_readKey == _keyOf(widget.shelves)) _rows = _ready ?? const [];
    unawaited(_load());
  }

  @override
  void didUpdateWidget(VjodRequestShelves old) {
    super.didUpdateWidget(old);
    if (_keyOf(old.shelves) == _keyOf(widget.shelves)) return;
    // D'autres consoles : les rangées et la panne d'avant ne valent plus.
    _rows = const [];
    _failure = null;
    _retrying = false;
    unawaited(_load());
  }

  static String _keyOf(List<VjodGameShelf> shelves) =>
      [for (final s in shelves) '${s.libraryId}/${s.system.id}'].join('|');

  Future<void> _load() async {
    final key = _keyOf(widget.shelves);
    final read = await _read(widget.shelves);
    if (!mounted || key != _keyOf(widget.shelves)) return;
    setState(() {
      _rows = read.failure == null ? read.rows : _withKept(read.rows);
      _failure = read.failure != null && read.rows.isEmpty && _rows.isNotEmpty ? _partial : read.failure;
      _retrying = false;
    });
    if (_rows.isNotEmpty) await _refreshAsked();
  }

  /// Un essai raté, même en partie, ne retire pas les rangées déjà à l'écran.
  List<_RequestShelf> _withKept(List<_RequestShelf> fresh) {
    final bySlug = {
      for (final r in _rows) r.system.slug: r,
      for (final r in fresh) r.system.slug: r,
    };
    final order = [for (final s in widget.shelves) vjodShelfTitle(s.system)];
    return (bySlug.values.toList()
          ..sort((a, b) => order.indexOf(a.title).compareTo(order.indexOf(b.title))))
        .take(_maxRows)
        .toList();
  }

  void _retry() {
    if (_retrying) return;
    setState(() => _retrying = true);
    unawaited(_load());
  }

  /// Relues à part : les rangées, elles, sont gardées dix minutes.
  Future<void> _refreshAsked() async {
    final client = _client;
    if (client == null) return;
    final seq = ++_askedSeq;
    try {
      final asked = await client.requests();
      if (mounted && seq == _askedSeq) setState(() => _asked = asked);
    } catch (e) {
      // On garde ce qu'on savait.
      debugPrint('[À demander] Demandes : $e');
    }
  }

  static Future<_RequestRead> _read(List<VjodGameShelf> shelves) {
    final client = _client;
    if (client == null) return Future.value((rows: const <_RequestShelf>[], failure: null));
    final key = _keyOf(shelves);
    final at = _readyAt;
    final running = _reading;
    if (running != null &&
        _readKey == key &&
        (at == null || DateTime.now().difference(at) < const Duration(minutes: 10))) {
      return running;
    }
    _readKey = key;
    _ready = null;
    _readyAt = null;
    return _reading = _ask(client, shelves).then((read) {
      if (_readKey == key) {
        _ready = read.rows;
        _readyAt = DateTime.now();
        // Une console sans réponse sera redemandée à la prochaine visite.
        if (read.failure != null) _reading = null;
      }
      return read;
    });
  }

  static Future<_RequestRead> _ask(
    SeerrngGamesClient client,
    List<VjodGameShelf> shelves,
  ) async {
    final rows = <_RequestShelf>[];
    try {
      final systems = await client.systems();
      final used = <String>{};
      Object? missing;
      var silent = 0;
      for (final shelf in shelves) {
        if (rows.length >= _maxRows) break;
        final title = vjodShelfTitle(shelf.system);
        final system = vjodRequestSystemFor(systems, id: shelf.system.id, title: title);
        final api = gamesApiForLibrary(shelf.libraryId);
        if (system == null || api == null || !used.add(system.slug)) continue;
        try {
          final popular = await client.popular(system, limit: 30);
          silent = 0;
          // Cherchés dans toute la console, pas dans les 24 jeux de sa
          // rangée : sinon on propose des jeux qu'on a déjà.
          final owned = api is RommGamesApi
              ? await api.findGames(shelf.system.id, [for (final g in popular) g.title])
              : await GameLists.all(
                  api,
                  shelf.libraryId,
                  shelf.system.id,
                  count: shelf.system.gameCount,
                );
          final games = vjodRequestable(popular, {for (final g in owned) vjodRequestKey(g.title)});
          if (games.isNotEmpty) rows.add((title: title, system: system, games: games));
        } catch (e) {
          debugPrint('[À demander] $title : $e');
          missing ??= e;
          if (e is GameRequestsException && ++silent >= _maxSilent) break;
        }
      }
      if (missing == null) return (rows: rows, failure: null);
      return (
        rows: rows,
        failure: rows.isEmpty ? _failureOf(missing) : _partial,
      );
    } catch (e) {
      debugPrint('[À demander] $e');
      return (rows: rows, failure: _failureOf(e));
    }
  }

  static const _partial = 'Certains jeux à demander n’ont pas pu être chargés.';

  static String _failureOf(Object error) {
    const text = 'Impossible de charger les jeux à demander.';
    return error is GameRequestsException ? '$text ${error.message}' : text;
  }

  Future<void> _open(_RequestShelf row, req.CatalogGame game) async {
    final client = _client;
    if (client == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GameRequestDetailScreen(game: game, system: row.system, client: client),
    ));
    // Demandé (ou retiré) depuis la fiche : la jaquette doit le dire.
    if (mounted) await _refreshAsked();
  }

  @override
  Widget build(BuildContext context) {
    final failure = _failure;
    if (_rows.isEmpty && failure == null) return const SizedBox.shrink();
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
                return GamePosterCard(
                  key: ValueKey('ask-${row.system.slug}-${g.igdbId}'),
                  imageUrl: g.coverUrl,
                  loadArtwork: g.coverUrl != null,
                  dimmed: true,
                  title: g.title,
                  fileName: '',
                  seed: '${g.igdbId}',
                  width: cardW,
                  imageHeight: imageH,
                  badge: _AskBadge(req.followedRequestFor(_asked, g, row.system)?.status),
                  onTap: () => unawaited(_open(row, g)),
                );
              },
            ),
          ),
        ],
        if (failure != null) _notice(failure, s),
      ],
    );
  }

  /// La panne, avec de quoi réessayer. Le bouton reste en place pendant
  /// l'essai, pour ne pas perdre la sélection de la télécommande.
  Widget _notice(String text, double s) => Padding(
        padding: EdgeInsets.fromLTRB(widget.side, 18 * s, widget.side, 0),
        child: Wrap(
          spacing: 14 * s,
          runSpacing: 8 * s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(text, style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 16 * s)),
            VjodFocusable(
              onTap: _retry,
              builder: (context, focused) => VjodButton(
                label: _retrying ? 'Nouvel essai…' : 'Réessayer',
                compact: true,
                ringed: focused,
                scale: s,
                onTap: _retry,
              ),
            ),
          ],
        ),
      );
}

/// « À DEMANDER », au même endroit et du même style que « PRÊT » ; une fois le
/// jeu demandé, les mêmes mots que dans « Demander un jeu ».
class _AskBadge extends StatelessWidget {
  const _AskBadge(this.status);

  /// L'état de la demande, null si personne n'a demandé ce jeu.
  final req.GameRequestStatus? status;

  /// Refusée ou échouée : le jeu se redemande.
  String get _label => switch (status?.seerrMediaStatus) {
        2 => 'DEMANDÉ',
        3 => 'EN ROUTE',
        5 => 'PRÊT',
        _ => 'À DEMANDER',
      };

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xE6101012), borderRadius: BorderRadius.circular(4)),
        child: Text(
          _label,
          style: const TextStyle(color: Color(0xFFF2EDE4), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6),
        ),
      );
}
