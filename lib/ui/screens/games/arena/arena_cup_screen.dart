import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../data/services/vjod/arena/arena.dart';
import '../../../../playback/arena/arena_native.dart';
import '../../../../playback/game_netplay.dart';
import '../../../../util/game_cores.dart';
import '../../../navigation/destinations.dart';
import '../../../widgets/vjod/vjod_action_sheet.dart';
import '../../../widgets/vjod/vjod_widgets.dart';
import 'arena_widgets.dart';

/// VJOD 5.89 : un tournoi. Les inscriptions, puis le tableau (ou la poule),
/// puis le vainqueur. La page se relit toute seule : on peut la laisser sur
/// la télé pendant que les autres jouent.
class ArenaCupScreen extends StatefulWidget {
  const ArenaCupScreen({super.key, required this.cupId, this.api, this.me});

  final String cupId;
  final ArenaApi? api;
  final String? me;

  @override
  State<ArenaCupScreen> createState() => _ArenaCupScreenState();
}

class _ArenaCupScreenState extends State<ArenaCupScreen> {
  static const _native = ArenaNative();

  late final ArenaApi _api = widget.api ?? ArenaApi();
  late final String _me = widget.me ?? arenaMe();
  final _pop = ArenaCommentary();
  ArenaCup? _cup;
  String _error = '';
  bool _voice = false;
  bool _busy = false;
  bool _loading = false;
  Timer? _tick;

  /// Ceux qui ont déjà joué dans l'Arena, à inscrire d'un appui.
  List<String> _known = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadKnown());
    unawaited(ArenaVoice.read().then((on) {
      if (mounted) setState(() => _voice = on);
    }));
    _tick = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_visible) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _api.close();
    unawaited(_native.hush());
    super.dispose();
  }

  /// La page est à l'écran, pas cachée par un jeu ni en arrière-plan.
  bool get _visible {
    if (!mounted) return false;
    final life = WidgetsBinding.instance.lifecycleState;
    return (life == null || life == AppLifecycleState.resumed) && (ModalRoute.of(context)?.isCurrent ?? true);
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    final reply = await _api.cup(widget.cupId);
    _loading = false;
    if (mounted && !_busy) _show(reply);
  }

  Future<void> _loadKnown() async {
    final names = [for (final r in (await _api.home()).value?.honours ?? const <ArenaRank>[]) r.name];
    if (mounted && names.isNotEmpty) setState(() => _known = names);
  }

  void _show(ArenaReply<ArenaCup> reply) {
    final cup = reply.value;
    setState(() {
      _cup = cup ?? _cup;
      _error = reply.error;
    });
    if (cup == null) return;
    final fresh = _pop.fresh(cup);
    if (_voice && _visible) {
      for (final line in fresh) {
        unawaited(_native.speak(line.text));
      }
    }
  }

  /// Un geste, puis la page à jour. Faux (et la raison à l'écran) si refusé.
  Future<bool> _act(String action, [Map<String, Object?> more = const {}]) async {
    if (_busy) return false;
    _busy = true;
    final reply = await _api.act(_me, widget.cupId, action, more);
    _busy = false;
    if (!mounted) return false;
    if (reply.value == null) {
      arenaSay(context, reply.error);
      unawaited(_load());
      return false;
    }
    _show(reply);
    return true;
  }

  // ------------------------------------------------------------- les matchs

  List<ArenaAction> _actionsOf(ArenaCup cup, ArenaMatch m) {
    final canPlay = nativeGameCanStart(cup.game.core);
    return arenaActions(
      cup,
      m,
      _me,
      canPlay: canPlay,
      canOnline: canPlay && netplaySupportedFor(cup.game.core),
    );
  }

  Future<void> _open(ArenaCup cup, ArenaMatch m) async {
    final actions = _actionsOf(cup, m);
    if (actions.isEmpty) return;
    final id = await showVjodActionSheet(
      context,
      title: '${m.a} contre ${m.b}',
      subtitle: m.awaits(_me) && m.openingAt(DateTime.now())
          ? '${m.host} ouvre la partie : « Rejoindre » arrive ici dans un instant.'
          : '${m.roundName} · ${cup.game.title}',
      actions: [
        for (final a in actions)
          switch (a) {
            ArenaAction.join => VjodSheetAction(a.name, Icons.login_rounded, 'Rejoindre la partie', accent: true),
            ArenaAction.playOnline => VjodSheetAction(a.name, Icons.public_rounded, 'Jouer en ligne, chacun chez soi'),
            ArenaAction.playHere => VjodSheetAction(a.name, Icons.sports_esports_rounded, 'Jouer à deux sur cet appareil'),
            ArenaAction.watch => VjodSheetAction(a.name, Icons.sensors_rounded, 'Regarder en direct', accent: true),
            ArenaAction.result => VjodSheetAction(a.name, Icons.emoji_events_rounded, 'Dire qui a gagné'),
            ArenaAction.fix => VjodSheetAction(a.name, Icons.undo_rounded, 'Corriger le résultat'),
          },
      ],
    );
    if (id == null || !mounted) return;
    switch (ArenaAction.values.byName(id)) {
      case ArenaAction.join:
        await _launch(cup, m, NetplaySetup.joinViaMaTv(m.room).toQuery());
      case ArenaAction.playOnline:
        if (await _act('debut', {'match': m.id, 'enligne': true})) {
          await _launch(cup, m, const NetplaySetup.hostViaMaTv().toQuery());
        }
      case ArenaAction.playHere:
        if (await _act('debut', {'match': m.id})) await _launch(cup, m, const {});
      case ArenaAction.watch:
        await context.push(Destinations.arenaChannelOf(cup: cup.id, match: m.id));
      case ArenaAction.result:
        await _askWinner(m);
      case ArenaAction.fix:
        await _act('corriger', {'match': m.id});
    }
  }

  /// Ouvre le jeu ; au retour, demande qui a gagné.
  Future<void> _launch(ArenaCup cup, ArenaMatch m, Map<String, String> netplay) async {
    final route = ArenaMatchRef(cup.id, m.id).playRoute(cup.game.route, netplay: netplay);
    if (route.isEmpty || !mounted) return;
    unawaited(_native.hush());
    await context.push(route);
    if (!mounted) return;
    _show(await _api.cup(widget.cupId));
    if (!mounted) return;
    final now = _cup?.match(m.id);
    if (now != null && now.state == ArenaMatchState.playing) await _askWinner(now);
  }

  Future<void> _askWinner(ArenaMatch m) async {
    final id = await showVjodActionSheet(
      context,
      title: 'Qui a gagné ?',
      subtitle: '${m.a} contre ${m.b}',
      actions: [
        VjodSheetAction('a', Icons.emoji_events_rounded, m.a ?? ''),
        VjodSheetAction('b', Icons.emoji_events_rounded, m.b ?? ''),
        const VjodSheetAction('non', Icons.more_time_rounded, 'Le match n’est pas fini'),
      ],
    );
    if (!mounted || id == null || id == 'non') return;
    await _act('resultat', {'match': m.id, 'gagnant': id == 'a' ? m.a : m.b});
  }

  // -------------------------------------------------------- les inscriptions

  Future<void> _addPlayer() async {
    final field = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Ajouter un joueur'),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLength: arenaNameMax,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(labelText: 'Son prénom, ou son profil VJOD'),
          onSubmitted: (text) => Navigator.of(dialog).pop(text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(dialog).pop(field.text), child: const Text('Ajouter')),
        ],
      ),
    );
    if (name == null || arenaName(name).isEmpty || !mounted) return;
    await _act('inscrire', {'nom': arenaName(name)});
  }

  /// Une fois lancé, plus personne ne peut entrer : ça se confirme.
  Future<void> _start(ArenaCup cup) async {
    final id = await showVjodActionSheet(
      context,
      title: 'Lancer avec ${cup.players.length} joueurs ?',
      subtitle: 'Plus personne ne pourra s’inscrire ensuite.',
      actions: const [
        VjodSheetAction('oui', Icons.play_arrow_rounded, 'Lancer', accent: true),
        VjodSheetAction('non', Icons.more_time_rounded, 'Attendre encore'),
      ],
    );
    if (id == 'oui' && mounted) await _act('lancer');
  }

  Future<void> _removePlayer(String name) async {
    final id = await showVjodActionSheet(
      context,
      title: name,
      actions: [
        const VjodSheetAction('retirer', Icons.person_remove_rounded, 'Retirer du tournoi'),
        const VjodSheetAction('non', Icons.close_rounded, 'Garder'),
      ],
    );
    if (id == 'retirer' && mounted) await _act('retirer', {'nom': name});
  }

  Future<void> _menu(ArenaCup cup) async {
    final id = await showVjodActionSheet(
      context,
      title: cup.title,
      actions: [
        if (ArenaNative.supported)
          VjodSheetAction(
            'voix',
            _voice ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            _voice ? 'Couper la voix de Pop' : 'Entendre la voix de Pop',
          ),
        if (cup.isOwner(_me)) const VjodSheetAction('annuler', Icons.delete_outline_rounded, 'Supprimer le tournoi'),
        const VjodSheetAction('non', Icons.close_rounded, 'Fermer'),
      ],
    );
    if (!mounted) return;
    if (id == 'voix') {
      setState(() => _voice = !_voice);
      unawaited(ArenaVoice.write(_voice));
      unawaited(_voice ? _native.speak('Pop est à l’antenne !') : _native.hush());
    } else if (id == 'annuler') {
      final sure = await showVjodActionSheet(
        context,
        title: 'Supprimer ce tournoi ?',
        subtitle: 'Pour tout le monde. Un tournoi terminé garde sa place au palmarès.',
        actions: const [
          VjodSheetAction('non', Icons.close_rounded, 'Garder'),
          VjodSheetAction('oui', Icons.delete_outline_rounded, 'Supprimer', accent: true),
        ],
      );
      if (sure != 'oui' || !mounted) return;
      final error = await _api.delete(_me, cup.id);
      if (!mounted) return;
      if (error.isEmpty) {
        context.pop();
      } else {
        arenaSay(context, error);
      }
    }
  }

  // --------------------------------------------------------------- l'écran

  @override
  Widget build(BuildContext context) {
    final s = arenaScale(context);
    final side = arenaSide(context, s);
    final cup = _cup;
    return Scaffold(
      backgroundColor: vjodPage,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side - 8, 14 * s, side, 6 * s),
              child: ArenaHeader(
                title: cup?.title ?? 'VJOD Arena',
                subtitle: cup == null
                    ? ''
                    : '${cup.game.title} · ${cup.pool ? 'tout le monde se rencontre' : 'élimination directe'}',
                scale: s,
                trailing: cup == null
                    ? null
                    : VjodRoundButton(
                        size: 46 * s,
                        background: vjodButton,
                        scale: s,
                        semanticLabel: 'Options du tournoi',
                        onTap: () => unawaited(_menu(cup)),
                        child: Icon(Icons.more_vert_rounded, color: vjodInk, size: 24 * s),
                      ),
              ),
            ),
            Expanded(
              child: cup == null
                  ? Center(
                      child: _error.isEmpty
                          ? const CircularProgressIndicator()
                          : Text(_error, style: TextStyle(color: vjodInk.withValues(alpha: 0.75), fontSize: 18 * s)),
                    )
                  : ListView(
                      padding: EdgeInsets.only(top: 8 * s, bottom: 40 * s),
                      children: [
                        if (cup.lines.isNotEmpty)
                          Padding(
                            padding: EdgeInsets.fromLTRB(side, 0, side, 16 * s),
                            child: PopBubble(text: cup.lines.last.text, scale: s),
                          ),
                        if (cup.phase == ArenaPhase.signUp)
                          ..._signUp(cup, s, side)
                        else
                          ..._matches(cup, s, side),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _signUp(ArenaCup cup, double s, double side) {
    final owner = cup.isOwner(_me);
    final missing = cup.minPlayers - cup.players.length;
    final known = [for (final n in _known) if (!cup.isPlayer(n)) n].take(8).toList();
    Widget chips(List<Widget> children) => Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, 18 * s),
      child: Wrap(spacing: 12 * s, runSpacing: 12 * s, children: children),
    );
    return [
      chips([
        if (!cup.isPlayer(_me) && !cup.isFull)
          ArenaButton(
            label: 'M’inscrire',
            icon: Icons.how_to_reg_rounded,
            lead: true,
            autofocus: true,
            scale: s,
            onTap: () => unawaited(_act('inscrire')),
          ),
        if (!cup.isFull)
          ArenaButton(
            label: 'Ajouter un joueur',
            icon: Icons.person_add_alt_1_rounded,
            autofocus: missing > 0 && cup.isPlayer(_me),
            scale: s,
            onTap: () => unawaited(_addPlayer()),
          ),
        // En dernier, et à lui : il apparaît au deuxième inscrit, et prenait la
        // place d'« Ajouter un joueur » sous le doigt ou la télécommande.
        if (owner && missing <= 0)
          ArenaButton(
            key: const ValueKey('lancer'),
            label: 'Lancer le tournoi',
            icon: Icons.play_arrow_rounded,
            lead: true,
            autofocus: true,
            scale: s,
            onTap: () => unawaited(_start(cup)),
          ),
      ]),
      Padding(
        padding: EdgeInsets.fromLTRB(side, 0, side, 12 * s),
        child: Text(
          'JOUEURS (${cup.players.length} SUR ${cup.maxPlayers})',
          style: vjodDisplay(24 * s),
        ),
      ),
      chips([
        for (final name in cup.players)
          ArenaButton(
            label: name,
            scale: s,
            onTap: () {
              if (owner || arenaSameName(name, _me)) unawaited(_removePlayer(name));
            },
          ),
      ]),
      Padding(
        padding: EdgeInsets.fromLTRB(side, 0, side, 18 * s),
        child: Text(
          missing > 0
              ? 'Encore $missing joueur${missing > 1 ? 's' : ''} pour pouvoir commencer. '
                    'Tes potes s’inscrivent aussi de chez eux : Jeux, puis VJOD Arena.'
              : owner
              ? 'Tout le monde est là ? Le tableau est tiré au sort au lancement.'
              : '${cup.owner} lancera le tournoi quand tout le monde sera là.',
          style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 16 * s),
        ),
      ),
      if (known.isNotEmpty && !cup.isFull) ...[
        Padding(
          padding: EdgeInsets.fromLTRB(side, 0, side, 12 * s),
          child: Text('DÉJÀ VENUS DANS L’ARÈNE', style: vjodDisplay(24 * s)),
        ),
        chips([
          for (final name in known)
            ArenaButton(
              label: name,
              icon: Icons.add_rounded,
              scale: s,
              onTap: () => unawaited(_act('inscrire', {'nom': name})),
            ),
        ]),
      ],
    ];
  }

  List<Widget> _matches(ArenaCup cup, double s, double side) {
    VoidCallback? tap(ArenaMatch m) => _actionsOf(cup, m).isEmpty ? null : () => unawaited(_open(cup, m));
    // La télécommande arrive sur ce qu'il y a à faire : son match, sinon le prochain.
    final open = [
      for (final m in cup.matches)
        if (m.state == ArenaMatchState.playing || m.state == ArenaMatchState.ready)
          if (tap(m) != null) m,
    ];
    final focus = (open.where((m) => m.has(_me)).firstOrNull ?? open.firstOrNull)?.id;
    final champion = cup.champion;
    return [
      if (cup.phase == ArenaPhase.finished && champion != null)
        Padding(
          padding: EdgeInsets.fromLTRB(side, 4 * s, side, 20 * s),
          child: Row(
            children: [
              Icon(Icons.emoji_events_rounded, color: arenaGold, size: 72 * s),
              SizedBox(width: 16 * s),
              Expanded(
                child: Text(
                  champion.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: vjodDisplay(64 * s, color: arenaGold),
                ),
              ),
            ],
          ),
        ),
      if (!cup.pool)
        ArenaBracket(rounds: cup.rounds, me: _me, scale: s, side: side, focusMatch: focus, onTap: tap)
      else ...[
        Padding(
          padding: EdgeInsets.fromLTRB(side, 0, side, 20 * s),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ArenaRankTable(ranks: cup.standings, scale: s),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: side),
          child: Wrap(
            spacing: 16 * s,
            runSpacing: 16 * s,
            children: [
              for (final m in cup.matches)
                ArenaMatchCard(
                  key: ValueKey('arena-${m.id}'),
                  match: m,
                  me: _me,
                  scale: s,
                  showRound: true,
                  autofocus: m.id == focus,
                  onTap: tap(m),
                ),
            ],
          ),
        ),
      ],
    ];
  }
}
