import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../../data/services/vjod/arena/arena.dart';
import '../../../navigation/destinations.dart';
import '../../../widgets/vjod/vjod_widgets.dart';
import 'arena_new.dart';
import 'arena_widgets.dart';

/// VJOD 5.89 : l'accueil de VJOD Arena. Les matchs en direct, les tournois,
/// le palmarès.
class ArenaHomeScreen extends StatefulWidget {
  const ArenaHomeScreen({super.key, required this.libraryId, this.api});

  /// La bibliothèque de jeux d'où l'on vient, pour choisir le jeu.
  final String libraryId;
  final ArenaApi? api;

  @override
  State<ArenaHomeScreen> createState() => _ArenaHomeScreenState();
}

class _ArenaHomeScreenState extends State<ArenaHomeScreen> {
  late final ArenaApi _api = widget.api ?? ArenaApi();
  ArenaHome? _home;
  String _error = '';
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _tick = Timer.periodic(const Duration(seconds: 10), (_) {
      final life = WidgetsBinding.instance.lifecycleState;
      if (life == AppLifecycleState.hidden || life == AppLifecycleState.paused) return;
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _api.close();
    super.dispose();
  }

  Future<void> _load() async {
    final reply = await _api.home();
    if (!mounted) return;
    setState(() {
      _home = reply.value ?? _home;
      _error = reply.error;
    });
  }

  Future<void> _go(Future<void> Function() open) async {
    await open();
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = arenaScale(context);
    final side = arenaSide(context, s);
    return Scaffold(
      backgroundColor: vjodPage,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side - 8, 14 * s, side, 6 * s),
              child: ArenaHeader(title: 'VJOD Arena', subtitle: 'Les tournois entre potes', scale: s),
            ),
            Expanded(child: _body(s, side)),
          ],
        ),
      ),
    );
  }

  Widget _body(double s, double side) {
    final home = _home;
    if (home == null) {
      if (_error.isEmpty) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Padding(
          padding: EdgeInsets.all(side),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error,
                textAlign: TextAlign.center,
                style: TextStyle(color: vjodInk.withValues(alpha: 0.75), fontSize: 18 * s),
              ),
              SizedBox(height: 16 * s),
              ArenaButton(label: 'Réessayer', autofocus: true, scale: s, onTap: () => unawaited(_load())),
            ],
          ),
        ),
      );
    }
    Widget title(String text) => Padding(
      padding: EdgeInsets.only(top: 26 * s, bottom: 12 * s),
      child: Text(text, style: vjodDisplay(26 * s)),
    );
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 10 * s, side, 40 * s),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ArenaButton(
            label: 'Nouveau tournoi',
            icon: Icons.add_rounded,
            lead: true,
            autofocus: true,
            scale: s,
            onTap: () => unawaited(_go(() => startArenaCupFromSearch(context, widget.libraryId))),
          ),
        ),
        if (home.lives.isNotEmpty) ...[
          title('EN DIRECT SUR ARENA'),
          for (final l in home.lives)
            _Line(
              key: ValueKey('direct-${l.cup}-${l.match}'),
              scale: s,
              icon: Icons.sensors_rounded,
              color: vjodRed,
              title: '${l.a} contre ${l.b}',
              subtitle: '${l.roundName} · ${l.title}',
              onTap: () => unawaited(_go(() => context.push(Destinations.arenaChannelOf(cup: l.cup, match: l.match)))),
            ),
        ],
        title('TOURNOIS'),
        if (home.cups.isEmpty)
          PopBubble(text: 'L’arène est vide… Choisis un jeu et invite tes potes !', scale: s),
        // Une clé : un match qui passe en direct pousse les lignes, la
        // sélection de la télécommande suit la sienne.
        for (final c in home.cups)
          _Line(
            key: ValueKey('tournoi-${c.id}'),
            scale: s,
            icon: c.phase == ArenaPhase.finished ? Icons.emoji_events_rounded : Icons.sports_esports_rounded,
            color: c.phase == ArenaPhase.finished ? arenaGold : vjodInk,
            title: c.title,
            subtitle: arenaCupLine(c),
            onTap: () => unawaited(_go(() => context.push(Destinations.arenaCupOf(c.id)))),
          ),
        if (home.honours.isNotEmpty) ...[
          title('PALMARÈS'),
          Align(
            alignment: Alignment.centerLeft,
            child: ArenaRankTable(ranks: home.honours.take(20).toList(), crowns: true, scale: s),
          ),
        ],
      ],
    );
  }
}

/// La ligne sous le nom d'un tournoi.
String arenaCupLine(ArenaCup c) {
  final n = c.players.length;
  final who = n == 0 ? 'personne encore' : '$n joueur${n > 1 ? 's' : ''}';
  return switch (c.phase) {
    ArenaPhase.signUp => 'Inscriptions ouvertes par ${c.owner} · $who',
    ArenaPhase.playing => c.live ? 'En cours, match en direct · $who' : 'En cours · $who',
    ArenaPhase.finished => 'Remporté par ${c.champion ?? '?'} · $who',
  };
}

class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.scale,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final double scale;
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Padding(
      padding: EdgeInsets.only(bottom: 12 * s),
      child: VjodFocusable(
        onTap: onTap,
        builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 14 * s),
          decoration: BoxDecoration(
            color: AppColorScheme.surface,
            borderRadius: BorderRadius.circular(10 * s),
            boxShadow: vjodFocusRing(s, on: focused),
          ),
          child: Row(
            children: [
              Icon(icon, color: color, size: 28 * s),
              SizedBox(width: 14 * s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: vjodInk, fontSize: 19 * s, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 15 * s),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: vjodInk.withValues(alpha: 0.6), size: 26 * s),
            ],
          ),
        ),
      ),
    );
  }
}
