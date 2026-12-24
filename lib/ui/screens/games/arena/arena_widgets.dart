import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../auth/repositories/user_repository.dart';
import '../../../../data/services/vjod/arena/arena.dart';
import '../../../../util/platform_detection.dart';
import '../../../navigation/destinations.dart';
import '../../../widgets/vjod/vjod_widgets.dart';

/// VJOD 5.89 : les morceaux des écrans de VJOD Arena, au style du reste de
/// VJOD (titres Anton, cartes sombres, anneau ivoire).

const arenaGold = Color(0xFFF7D154);

/// Le profil qui joue sur cet appareil.
String arenaMe() {
  try {
    final getIt = GetIt.instance;
    final name = getIt.isRegistered<UserRepository>() ? getIt<UserRepository>().currentUser?.name : null;
    if (name != null && name.trim().isNotEmpty) return arenaName(name);
  } catch (_) {}
  return 'Joueur';
}

double arenaScale(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return width < 600 ? 0.8 : (width / 1280).clamp(0.6, 1.2);
}

double arenaSide(BuildContext context, double s) => MediaQuery.sizeOf(context).width < 600 ? 16 : 48 * s;

void arenaSay(BuildContext context, String message) {
  if (message.isEmpty) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 4)));
}

/// La voix de Pop : allumée sur la télé, coupée ailleurs tant qu'on ne la
/// demande pas (sinon tous les téléphones du salon parlent en même temps).
class ArenaVoice {
  ArenaVoice._();

  static const _key = 'vjod_arena_voix';

  static Future<bool> read() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_key) ?? PlatformDetection.isTV;
    } catch (_) {
      return false;
    }
  }

  static Future<void> write(bool on) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_key, on);
    } catch (_) {}
  }
}

/// Un bouton VJOD qui prend le focus.
class ArenaButton extends StatelessWidget {
  const ArenaButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.scale = 1,
    this.autofocus = false,
    this.lead = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final double scale;
  final bool autofocus;

  /// Le bouton principal de l'écran : ivoire même sans le focus.
  final bool lead;

  @override
  Widget build(BuildContext context) => VjodFocusable(
    autofocus: autofocus,
    onTap: onTap,
    builder: (context, focused) => VjodButton(
      label: label,
      icon: icon,
      light: lead || focused,
      ringed: focused,
      compact: true,
      scale: scale,
      onTap: onTap,
    ),
  );
}

/// Le haut des écrans Arena : retour, titre, et ce qui va à droite.
class ArenaHeader extends StatelessWidget {
  const ArenaHeader({super.key, required this.title, required this.scale, this.subtitle = '', this.trailing});

  final String title;
  final String subtitle;
  final double scale;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      BackButton(color: vjodInk, onPressed: () => context.popOrHome()),
      SizedBox(width: 8 * scale),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: vjodDisplay(40 * scale),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16 * scale),
              ),
          ],
        ),
      ),
      ?trailing,
    ],
  );
}

/// Pop et sa bulle.
class PopBubble extends StatelessWidget {
  const PopBubble({super.key, required this.text, this.scale = 1});

  final String text;
  final double scale;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Container(
        width: 64 * scale,
        height: 64 * scale,
        padding: EdgeInsets.all(7 * scale),
        decoration: const BoxDecoration(color: arenaGold, shape: BoxShape.circle),
        child: Image.asset('assets/images/vjod_pop.webp', fit: BoxFit.contain, excludeFromSemantics: true),
      ),
      SizedBox(width: 12 * scale),
      Flexible(
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 16 * scale, vertical: 12 * scale),
          decoration: BoxDecoration(
            color: AppColorScheme.surface,
            borderRadius: BorderRadius.circular(16 * scale),
          ),
          child: Text(
            text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: vjodInk, fontSize: 18 * scale, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    ],
  );
}

/// Un match du tableau : les deux noms, le gagnant en clair, l'état.
class ArenaMatchCard extends StatelessWidget {
  const ArenaMatchCard({
    super.key,
    required this.match,
    required this.me,
    required this.onTap,
    this.scale = 1,
    this.autofocus = false,
    this.showRound = false,
  });

  static const double width = 250;
  static const double height = 104;

  final ArenaMatch match;
  final String me;
  final VoidCallback? onTap;
  final double scale;
  final bool autofocus;
  final bool showRound;

  String get _label {
    final prefix = showRound ? '${match.roundName} · ' : '';
    return prefix +
        switch (match.state) {
          ArenaMatchState.waiting => 'À venir',
          ArenaMatchState.bye => 'Passe au tour suivant',
          ArenaMatchState.ready => match.has(me) ? 'À toi de jouer' : 'Prêt',
          ArenaMatchState.playing => _playing,
          ArenaMatchState.done => 'Terminé',
        };
  }

  String get _playing {
    if (match.awaits(me)) {
      if (match.online && match.room.isNotEmpty) return '${match.host} t’attend';
      if (match.openingAt(DateTime.now())) return '${match.host} ouvre la partie…';
    }
    return match.live ? 'En direct' : 'En cours';
  }

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final hot = match.state == ArenaMatchState.playing;
    final mine = match.state == ArenaMatchState.ready && match.has(me);
    final card = Container(
      width: width * s,
      height: height * s,
      padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 8 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              if (hot) ...[
                Container(
                  width: 9 * s,
                  height: 9 * s,
                  decoration: BoxDecoration(color: vjodRed, shape: BoxShape.circle),
                ),
                SizedBox(width: 6 * s),
              ],
              Expanded(
                child: Text(
                  _label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: mine ? arenaGold : vjodInk.withValues(alpha: hot ? 0.95 : 0.55),
                    fontSize: 13 * s,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          _name(match.a, s),
          _name(match.b, s),
        ],
      ),
    );
    BoxDecoration box(bool focused) => BoxDecoration(
      color: AppColorScheme.surface,
      borderRadius: BorderRadius.circular(10 * s),
      border: Border.all(
        color: hot ? vjodRed : (mine ? arenaGold : Colors.transparent),
        width: 2,
      ),
      boxShadow: vjodFocusRing(s, on: focused),
    );
    // Même sans rien à y faire, la télécommande passe dessus : c'est elle qui
    // fait défiler un tableau plus grand que l'écran.
    return Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: VjodFocusable(
        autofocus: autofocus,
        onTap: onTap,
        onFocusChange: (on) {
          // Choisi d'office à l'ouverture, un match plus bas ne se voyait pas.
          if (on) {
            Scrollable.ensureVisible(
              context,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          }
        },
        builder: (context, focused) => DecoratedBox(decoration: box(focused), child: card),
      ),
    );
  }

  Widget _name(String? name, double s) {
    final won = match.winner != null && name == match.winner && match.state != ArenaMatchState.bye;
    final lost = match.state == ArenaMatchState.done && !won;
    final empty = match.state == ArenaMatchState.bye ? '' : '?';
    return Row(
      children: [
        Expanded(
          child: Text(
            name ?? empty,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: vjodInk.withValues(alpha: lost || name == null ? 0.4 : 1),
              fontSize: 18 * s,
              height: 1.15,
              fontWeight: won ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
        if (won) Icon(Icons.check_rounded, color: arenaGold, size: 20 * s),
      ],
    );
  }
}

/// Le tableau d'une élimination directe : un tour par colonne, reliés.
class ArenaBracket extends StatelessWidget {
  const ArenaBracket({
    super.key,
    required this.rounds,
    required this.me,
    required this.onTap,
    this.scale = 1,
    this.focusMatch,
    this.side = 0,
  });

  final List<List<ArenaMatch>> rounds;
  final String me;

  /// Null pour un match dont il n'y a rien à faire.
  final VoidCallback? Function(ArenaMatch match) onTap;
  final double scale;
  final String? focusMatch;
  final double side;

  @override
  Widget build(BuildContext context) {
    if (rounds.isEmpty) return const SizedBox.shrink();
    final s = scale;
    final height = rounds.first.length * (ArenaMatchCard.height + 16) * s;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: EdgeInsets.symmetric(horizontal: side, vertical: 8 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (final (i, round) in rounds.indexed) ...[
                if (i > 0) SizedBox(width: 36 * s),
                SizedBox(
                  width: ArenaMatchCard.width * s,
                  child: Text(
                    round.first.roundName.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: vjodDisplay(20 * s, color: vjodInk.withValues(alpha: 0.7)),
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: 8 * s),
          SizedBox(
            height: height,
            child: Row(
              children: [
                for (final (i, round) in rounds.indexed) ...[
                  if (i > 0)
                    CustomPaint(
                      size: Size(36 * s, height),
                      painter: _Links(count: rounds[i - 1].length, color: vjodInk.withValues(alpha: 0.25)),
                    ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      for (final m in round)
                        ArenaMatchCard(
                          key: ValueKey('arena-${m.id}'),
                          match: m,
                          me: me,
                          scale: s,
                          autofocus: m.id == focusMatch,
                          onTap: onTap(m),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Les traits entre deux tours : chaque paire de matchs mène au suivant.
class _Links extends CustomPainter {
  _Links({required this.count, required this.color});

  final int count;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final step = size.height / count;
    final mid = size.width / 2;
    for (var i = 0; i + 1 < count; i += 2) {
      final y1 = step * (i + 0.5), y2 = step * (i + 1.5), y = (y1 + y2) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(0, y1)
          ..lineTo(mid, y1)
          ..lineTo(mid, y2)
          ..lineTo(0, y2)
          ..moveTo(mid, y)
          ..lineTo(size.width, y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Links old) => old.count != count || old.color != color;
}

/// Classement d'une poule, ou palmarès ([crowns]).
class ArenaRankTable extends StatelessWidget {
  const ArenaRankTable({super.key, required this.ranks, this.crowns = false, this.scale = 1});

  final List<ArenaRank> ranks;
  final bool crowns;
  final double scale;

  /// Une étape pour la télécommande : sans elle, un classement plus bas que
  /// l'écran ne se voyait jamais sur la télé.
  @override
  Widget build(BuildContext context) => VjodFocusable(builder: _table);

  Widget _table(BuildContext context, bool focused) {
    final s = scale;
    return Container(
      constraints: BoxConstraints(maxWidth: 620 * s),
      padding: EdgeInsets.symmetric(horizontal: 16 * s, vertical: 8 * s),
      decoration: BoxDecoration(
        color: AppColorScheme.surface,
        borderRadius: BorderRadius.circular(10 * s),
        boxShadow: vjodFocusRing(s, on: focused),
      ),
      child: Column(
        children: [
          for (final (i, r) in ranks.indexed)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 7 * s),
              child: Row(
                children: [
                  SizedBox(
                    width: 34 * s,
                    child: Text(
                      '${i + 1}',
                      style: vjodDisplay(20 * s, color: i == 0 ? arenaGold : vjodInk.withValues(alpha: 0.6)),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      r.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: vjodInk, fontSize: 18 * s, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (crowns && r.crowns > 0) ...[
                    Icon(Icons.emoji_events_rounded, color: arenaGold, size: 20 * s),
                    SizedBox(width: 4 * s),
                    Text(
                      '${r.crowns}',
                      style: TextStyle(color: vjodInk, fontSize: 18 * s, fontWeight: FontWeight.w800),
                    ),
                    SizedBox(width: 16 * s),
                  ],
                  Text(
                    arenaWins(r),
                    style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 15 * s),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// « 3 victoires sur 5 ».
String arenaWins(ArenaRank r) => '${r.won} victoire${r.won > 1 ? 's' : ''} sur ${r.played}';
