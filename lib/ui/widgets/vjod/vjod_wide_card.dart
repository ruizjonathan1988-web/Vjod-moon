// VJOD 5.33 : la carte large de Direct, aussi utilisée par « Télé et
// replay » dans Films et Séries : l'image, un repère en coin, la barre de
// progression, puis le point de couleur et le titre, comme sous les affiches.
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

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
