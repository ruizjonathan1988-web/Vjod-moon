// VJOD 5.33 : la carte large de Direct, aussi utilisée par « Télé et
// replay » dans Films et Séries : l'image, un repère en coin, la barre de
// progression, puis le point de couleur et le titre, comme sous les affiches.
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../offline_aware_image.dart';
import 'vjod_title_kind.dart';
import 'vjod_widgets.dart';

/// A wide card: the picture (or the channel's logo, or its name in VJOD's
/// face), a corner label, a progress bar for what is on, then a coloured dot
/// with what it is and the title, as under Films' posters.
class VjodWideCard extends StatelessWidget {
  final double width;
  final double scale;
  final bool autofocus;
  final String? image;
  final String? logo;
  final String fallback;
  final String? corner;
  final bool live;
  final double? progress;
  final String status;
  final Color statusColor;
  final String title;
  final VoidCallback onTap;

  const VjodWideCard({
    super.key,
    required this.width,
    required this.scale,
    this.autofocus = false,
    this.image,
    this.logo,
    required this.fallback,
    this.corner,
    this.live = false,
    this.progress,
    required this.status,
    required this.statusColor,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    Widget picture;
    // VJOD 5.40 : l'image est décodée à la taille de la carte, pas en
    // 1920 px : moins de mémoire et de saccades sur TV et téléphone.
    final decodeW = (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 1280);
    if (image != null) {
      picture = Image.network(image!, fit: BoxFit.cover, cacheWidth: decodeW, errorBuilder: (_, _, _) => _name(s));
    } else if (logo != null && logo!.isNotEmpty) {
      picture = Padding(
        padding: EdgeInsets.all(24 * s),
        child: Image.network(logo!, fit: BoxFit.contain, errorBuilder: (_, _, _) => _name(s)),
      );
    } else {
      picture = _name(s);
    }
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      onFocusChange: (f) {
        if (f) {
          Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 160));
        }
      },
      builder: (context, focused) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: width * 9 / 16,
              decoration: BoxDecoration(
                color: AppColorScheme.surface,
                borderRadius: BorderRadius.circular(4),
                boxShadow: vjodFocusRing(s, on: focused),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  picture,
                  if (corner != null)
                    Positioned(
                      left: 8 * s,
                      top: 8 * s,
                      child: Container(
                        padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
                        decoration: BoxDecoration(
                          color: live ? const Color(0xFFE5303A) : const Color(0xD90B0B0D),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          corner!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: 13 * s, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  if (progress != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 5 * s,
                      child: LinearProgressIndicator(
                        value: progress,
                        backgroundColor: Colors.white24,
                        color: const Color(0xFFE5303A),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: 7 * s),
            Row(
              children: [
                Container(
                  width: 7 * s,
                  height: 7 * s,
                  decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                ),
                SizedBox(width: 6 * s),
                Flexible(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: statusColor, fontSize: 15 * s, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: vjodInk.withValues(alpha: 0.75), fontSize: 15 * s),
            ),
          ],
        ),
      ),
    );
  }

  Widget _name(double s) => Container(
    color: AppColorScheme.surfaceVariant,
    alignment: Alignment.bottomLeft,
    padding: EdgeInsets.all(12 * s),
    child: Text(fallback.toUpperCase(), maxLines: 3, overflow: TextOverflow.ellipsis, style: vjodDisplay(26 * s)),
  );
}

/// L'image large d'un titre, d'une émission ou d'une partie : le titre et sa
/// ligne sont écrits dans le bas, déjà assombri, et la barre d'avancement
/// ambre passe dessous. Le même dessin sert à « Reprendre », « Aussi pour ce
/// soir », « En ce moment » et Direct.
class VjodWideFace extends StatelessWidget {
  final double width;
  final double scale;
  final String title;

  /// Sous le titre : « S1 É4 · reste 19 min », « À demander ».
  final String? line;
  final IconData? lineIcon;
  final Color? lineColor;

  final String? image;

  /// L'image est une affiche debout : elle se pose à droite, entière.
  final bool upright;

  /// Le logo d'une chaîne, quand l'émission n'a pas d'image.
  final String? logo;
  final double? progress;
  final bool focused;

  /// Ce qu'est le titre : son contour et sa ligne prennent sa couleur une
  /// fois choisi. Null : ivoire, comme une chaîne.
  final VjodTitleKind? kind;

  /// À la place de l'image : la coque d'un jeu.
  final Widget? art;

  const VjodWideFace({
    super.key,
    required this.width,
    required this.scale,
    required this.title,
    this.line,
    this.lineIcon,
    this.lineColor,
    this.image,
    this.upright = false,
    this.logo,
    this.progress,
    this.focused = false,
    this.kind,
    this.art,
  });

  /// L'ambre de ce qui avance : la même partout.
  static const progressColor = Color(0xFFE9A83F);

  static double heightFor(double width) => width * 9 / 16;

  bool _filled(String? url) => url != null && url.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final height = heightFor(width);
    final decode = (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 1280);
    // Une image absente ou en panne laisse le fond : le titre est déjà écrit.
    Widget load(String url, BoxFit fit, {int? cacheWidth}) => OfflineAwareImage(
      imageUrl: url,
      fit: fit,
      memCacheWidth: cacheWidth ?? decode,
      errorWidget: (_, _, _) => const SizedBox.shrink(),
    );
    final Widget? picture =
        art ??
        (_filled(image)
            ? upright
                  ? Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        width: height * 2 / 3,
                        height: height,
                        child: load(image!, BoxFit.cover, cacheWidth: (decode * 0.4).round().clamp(64, 1280)),
                      ),
                    )
                  : load(image!, BoxFit.cover)
            : _filled(logo)
            ? Padding(
                padding: EdgeInsets.fromLTRB(28 * s, 18 * s, 28 * s, height * 0.42),
                child: load(logo!, BoxFit.contain),
              )
            : null);
    final radius = BorderRadius.circular(10 * s);
    final face = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF17181D),
        borderRadius: radius,
        boxShadow: vjodFocusRing(s, on: focused, color: kind?.color),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: vjodInk.withValues(alpha: 0.14)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ?picture,
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xE6050609), Color(0x99050609), Color(0x00050609)],
                stops: [0, 0.35, 0.8],
              ),
            ),
          ),
          Positioned(
            left: 15 * s,
            right: 15 * s,
            bottom: (progress == null ? 12 : 11) * s,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: vjodInk, fontSize: 18 * s, height: 1.3, fontWeight: FontWeight.w600),
                ),
                if (_filled(line))
                  Row(
                    children: [
                      if (lineIcon != null) ...[
                        Icon(lineIcon, size: 18 * s, color: lineColor ?? vjodInk),
                        SizedBox(width: 6 * s),
                      ],
                      Flexible(
                        child: Text(
                          line!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: focused && lineIcon == null && kind != null
                                ? kind!.textColor
                                : vjodInk.withValues(alpha: lineIcon == null ? 0.72 : 1),
                            fontSize: 16 * s,
                            height: 1.3,
                            fontWeight: lineIcon == null ? FontWeight.w400 : FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                if (progress case final p?) ...[
                  SizedBox(height: 7 * s),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2 * s),
                    child: SizedBox(
                      height: 4 * s,
                      child: ColoredBox(
                        color: const Color(0x59EDEBE6),
                        child: FractionallySizedBox(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: p.clamp(0.0, 1.0),
                          child: const ColoredBox(color: progressColor),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    if (kind == null) return face;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Des clés fixes : la lumière vient et part sans recharger l'image.
        if (focused)
          Positioned(
            key: const ValueKey('halo'),
            left: -VjodTitleHalo.reach,
            top: -VjodTitleHalo.reach,
            right: -VjodTitleHalo.reach,
            bottom: -VjodTitleHalo.reach,
            child: IgnorePointer(child: VjodTitleHalo(kind!)),
          ),
        KeyedSubtree(key: const ValueKey('carte'), child: face),
      ],
    );
  }
}
