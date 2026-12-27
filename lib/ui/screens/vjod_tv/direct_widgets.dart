// Direct dans le nouveau design : la chaîne choisie en grand à gauche, les
// chaînes à droite, puis des rangées d'images larges.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/offline_aware_image.dart';
import '../../widgets/vjod/vjod_wide_card.dart';
import '../../widgets/vjod/vjod_widgets.dart';

/// Le programme en cours de [c] à [now], ou null.
MaTvProgram? directOnNow(MaTvChannel c, DateTime now) {
  final p = c.now;
  if (p == null || p.title.trim().isEmpty) return null;
  return now.isBefore(p.start) || !now.isBefore(p.end) ? null : p;
}

/// La chaîne choisie en grand et la liste des chaînes : descendre dans la
/// liste change la grande image. C'est une image fixe, pas la chaîne en
/// marche : une vidéo dans un cadre ferait ramer une petite box.
class DirectStage extends StatefulWidget {
  final List<MaTvChannel> channels;
  final DateTime now;
  final double scale;
  final double left;

  /// L'un sous l'autre, sur un écran étroit.
  final bool stacked;

  /// La première chaîne prend la sélection à l'ouverture.
  final bool autofocus;

  /// La dernière chaîne regardée : « Reprendre ».
  final String last;
  final ValueChanged<int> onPlay;

  const DirectStage({
    super.key,
    required this.channels,
    required this.now,
    required this.scale,
    required this.left,
    required this.onPlay,
    this.stacked = false,
    this.autofocus = false,
    this.last = '',
  });

  @override
  State<DirectStage> createState() => _DirectStageState();
}

class _DirectStageState extends State<DirectStage> {
  final _nodes = <FocusNode>[];
  int _at = 0;

  @override
  void initState() {
    super.initState();
    _fitNodes();
  }

  void _fitNodes() {
    while (_nodes.length < widget.channels.length) {
      _nodes.add(FocusNode(debugLabel: 'direct-chaine-${_nodes.length}'));
    }
  }

  @override
  void didUpdateWidget(DirectStage old) {
    super.didUpdateWidget(old);
    _fitNodes();
    final before = old.channels.elementAtOrNull(_at)?.id;
    final had = _nodes.elementAtOrNull(_at)?.hasFocus ?? false;
    // La liste a pu changer d'ordre ou raccourcir : la sélection suit sa
    // chaîne, sinon elle garde sa place.
    var to = widget.channels.indexWhere((c) => c.id == before);
    if (to < 0) to = _at.clamp(0, widget.channels.isEmpty ? 0 : widget.channels.length - 1);
    if (to == _at) return;
    _at = to;
    if (had) _nodes[to].requestFocus();
  }

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _picked(int i) {
    if (i != _at) setState(() => _at = i);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    if (widget.channels.isEmpty) return const SizedBox.shrink();
    final at = _at.clamp(0, widget.channels.length - 1);
    final post = _Post(
      channel: widget.channels[at],
      now: widget.now,
      scale: s,
      onTap: () => widget.onPlay(at),
      // Revenir à droite retrouve la chaîne montrée, pas la plus proche.
      onRight: widget.stacked ? null : () => _nodes[at].requestFocus(),
    );
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in widget.channels.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 12 * s),
            child: _ChannelLine(
              channel: c,
              now: widget.now,
              scale: s,
              node: _nodes[i],
              autofocus: widget.autofocus && i == 0,
              resume: widget.last.isNotEmpty && c.id == widget.last,
              onFocus: () => _picked(i),
              onTap: () {
                _picked(i);
                widget.onPlay(i);
              },
            ),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(widget.left, 6 * s, widget.left, 0),
      child: widget.stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [post, SizedBox(height: 16 * s), list],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: post),
                SizedBox(width: 40 * s),
                Expanded(child: list),
              ],
            ),
    );
  }
}

/// La grande image de la chaîne, son nom et son programme dessous.
class _Post extends StatelessWidget {
  final MaTvChannel channel;
  final DateTime now;
  final double scale;
  final VoidCallback onTap;
  final VoidCallback? onRight;

  const _Post({
    required this.channel,
    required this.now,
    required this.scale,
    required this.onTap,
    this.onRight,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final on = directOnNow(channel, now);
    final image = on?.image ?? '';
    final radius = BorderRadius.circular(12 * s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: 'Regarder ${channel.name}',
          onTap: onTap,
          excludeSemantics: true,
          child: VjodFocusable(
            onTap: onTap,
            onKeyEvent: (_, event) {
              final right = onRight;
              if (right == null || !event.isActionable || !event.logicalKey.isRightKey) {
                return KeyEventResult.ignored;
              }
              right();
              return KeyEventResult.handled;
            },
            builder: (context, focused) => AspectRatio(
              aspectRatio: 16 / 9,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                decoration: BoxDecoration(
                  color: const Color(0xFF17181D),
                  borderRadius: radius,
                  boxShadow: vjodFocusRing(s, on: focused),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: vjodInk.withValues(alpha: 0.14)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (image.isNotEmpty)
                      OfflineAwareImage(
                        imageUrl: image,
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => _logo(s),
                      )
                    else
                      _logo(s),
                    if (on != null)
                      Positioned(left: 14 * s, top: 14 * s, child: DirectLiveTag(scale: s)),
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: 12 * s),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: channel.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              TextSpan(
                text: '   ${on?.title ?? 'Programme non annoncé'}',
                style: TextStyle(color: vjodInk.withValues(alpha: 0.72)),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: vjodInk, fontSize: 18 * s, height: 1.3),
        ),
      ],
    );
  }

  Widget _logo(double s) {
    final name = Center(
      child: Padding(
        padding: EdgeInsets.all(20 * s),
        child: Text(
          channel.name.toUpperCase(),
          maxLines: 2,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: vjodDisplay(44 * s),
        ),
      ),
    );
    if (channel.logo.isEmpty) return name;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 90 * s, vertical: 56 * s),
      child: OfflineAwareImage(
        imageUrl: channel.logo,
        fit: BoxFit.contain,
        errorWidget: (_, _, _) => name,
      ),
    );
  }
}

/// « DIRECT », sombre avec son point rouge, lisible sur toute image.
class DirectLiveTag extends StatelessWidget {
  final double scale;
  const DirectLiveTag({super.key, required this.scale});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 4 * s),
      decoration: BoxDecoration(
        color: const Color(0xC708090D),
        borderRadius: BorderRadius.circular(7 * s),
        border: Border.all(color: Colors.white.withValues(alpha: 0.34)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8 * s,
            height: 8 * s,
            decoration: const BoxDecoration(color: Color(0xFFE5303A), shape: BoxShape.circle),
          ),
          SizedBox(width: 7 * s),
          Text(
            'DIRECT',
            style: TextStyle(color: Colors.white, fontSize: 16 * s, height: 1.2, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Une chaîne de la liste : son programme, son numéro, et l'avancement.
class _ChannelLine extends StatelessWidget {
  final MaTvChannel channel;
  final DateTime now;
  final double scale;
  final FocusNode node;
  final bool autofocus;
  final bool resume;
  final VoidCallback onFocus;
  final VoidCallback onTap;

  const _ChannelLine({
    required this.channel,
    required this.now,
    required this.scale,
    required this.node,
    required this.autofocus,
    required this.resume,
    required this.onFocus,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final on = directOnNow(channel, now);
    // À la télécommande, le temps restant ne s'écrit que sur la chaîne
    // choisie : la liste se lit d'un coup d'œil.
    final always = PlatformDetection.useMobileUi;
    return VjodFocusable(
      focusNode: node,
      autofocus: autofocus,
      onTap: onTap,
      onFocusChange: (f) {
        if (!f) return;
        onFocus();
        unawaited(Scrollable.ensureVisible(
          context,
          alignment: 0.5,
          duration: const Duration(milliseconds: 160),
        ));
      },
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: EdgeInsets.fromLTRB(17 * s, 10 * s, 17 * s, 13 * s),
        decoration: BoxDecoration(
          color: const Color(0xDB181920),
          borderRadius: BorderRadius.circular(10 * s),
          border: Border.all(color: vjodInk.withValues(alpha: 0.11)),
          boxShadow: vjodFocusRing(s, on: focused),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (on?.title ?? 'Programme non annoncé').toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: vjodInk.withValues(alpha: on == null ? 0.6 : 1),
                fontSize: 17 * s,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              [
                '${channel.number} · ${channel.name}',
                if (resume) 'dernière regardée',
                if (on != null && (focused || always)) directRemaining(on, now),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: vjodInk.withValues(alpha: 0.72), fontSize: 16 * s, height: 1.3),
            ),
            SizedBox(height: 7 * s),
            _Progress(value: on == null ? 0 : directProgress(on, now), scale: s),
          ],
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  final double value;
  final double scale;
  const _Progress({required this.value, required this.scale});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(2 * scale),
    child: SizedBox(
      height: 4 * scale,
      width: double.infinity,
      child: ColoredBox(
        color: const Color(0x38EDEBE6),
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: value.clamp(0.0, 1.0),
          child: const ColoredBox(color: VjodWideFace.progressColor),
        ),
      ),
    ),
  );
}

/// Une image large à choisir dans une rangée de Direct.
class DirectCard extends StatelessWidget {
  final double width;
  final double scale;
  final bool autofocus;
  final String title;
  final String line;
  final IconData? lineIcon;
  final Color? lineColor;
  final String image;
  final String logo;
  final double? progress;
  final VoidCallback onTap;

  const DirectCard({
    super.key,
    required this.width,
    required this.scale,
    required this.title,
    required this.line,
    required this.onTap,
    this.autofocus = false,
    this.lineIcon,
    this.lineColor,
    this.image = '',
    this.logo = '',
    this.progress,
  });

  @override
  Widget build(BuildContext context) => VjodFocusable(
    autofocus: autofocus,
    onTap: onTap,
    onFocusChange: (f) {
      if (!f) return;
      unawaited(Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 160),
      ));
    },
    builder: (context, focused) => VjodWideFace(
      width: width,
      scale: scale,
      title: title,
      line: line,
      lineIcon: lineIcon,
      lineColor: lineColor,
      image: image,
      logo: logo,
      progress: progress,
      focused: focused,
    ),
  );
}

/// Une rangée de [DirectCard] : seules les cartes qu'on approche existent.
class DirectRow extends StatelessWidget {
  final String? title;
  final double scale;
  final double left;
  final double cardWidth;
  final int count;
  final Widget Function(int index) card;

  const DirectRow({
    super.key,
    required this.scale,
    required this.left,
    required this.cardWidth,
    required this.count,
    required this.card,
    this.title,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    // La place de l'anneau de sélection, au-dessus et au-dessous.
    final edge = 8 * s;
    final extent = cardWidth + 18 * s;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) DirectRowTitle(title!, scale: s, left: left),
        SizedBox(
          height: VjodWideFace.heightFor(cardWidth) + 2 * edge,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.symmetric(horizontal: left, vertical: edge),
            itemExtent: extent,
            // Quelques cartes d'avance, pour la touche « droite » maintenue.
            scrollCacheExtent: ScrollCacheExtent.pixels(extent * 3),
            itemCount: count,
            itemBuilder: (context, i) => Align(
              alignment: AlignmentDirectional.topStart,
              child: card(i),
            ),
          ),
        ),
      ],
    );
  }
}

class DirectRowTitle extends StatelessWidget {
  final String title;
  final double scale;
  final double left;
  const DirectRowTitle(this.title, {super.key, required this.scale, required this.left});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(left, 24 * scale, left, 6 * scale),
    child: Text(
      title,
      style: TextStyle(color: vjodInk, fontSize: 26 * scale, fontWeight: FontWeight.w700),
    ),
  );
}
