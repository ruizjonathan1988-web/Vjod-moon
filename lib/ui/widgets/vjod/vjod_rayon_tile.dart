import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../offline_aware_image.dart';
import 'vjod_widgets.dart';

/// Les dessins et la lueur sont ceux du thème VJOD : les autres thèmes gardent
/// les images du serveur et leur fond.
bool get vjodRayonsDrawn => ThemeRegistry.active.id == ThemeRegistry.vjodId;

/// La lueur bleu nuit derrière Explorer et les genres : la couleur de la
/// rubrique, en haut de l'écran seulement. Un dégradé fixe, sans flou ni
/// animation. Les autres thèmes gardent leur fond.
class VjodExplorerGlow extends StatelessWidget {
  const VjodExplorerGlow({super.key});

  static const _teinte = Color(0xFF001B2B);

  @override
  Widget build(BuildContext context) {
    if (!vjodRayonsDrawn) return const SizedBox.shrink();
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.2, 0.42, 0.64],
            colors: [
              _teinte,
              _teinte.withValues(alpha: 0.7),
              _teinte.withValues(alpha: 0.24),
              _teinte.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un rayon d'Explorer : un dessin et son nom, ou le logo d'une plateforme.
///
/// L'anneau de sélection tient dans la taille donnée : une rangée qui défile
/// ne le coupe jamais.
class VjodRayonTile extends StatelessWidget {
  /// La place de l'anneau, de chaque côté.
  static double ringOf(double scale) => 6 * scale;

  final double width;
  final double height;
  final double scale;
  final String title;

  /// Une ligne sous le nom, sur le grand rayon.
  final String? subtitle;

  /// Un dessin livré avec l'appli.
  final String? art;

  /// Le logo d'une plateforme ou d'un studio, à la place du nom.
  final String? logoUrl;

  /// Au milieu d'une tuile sans dessin.
  final IconData? icon;

  /// Combien de titres sont prêts, à droite du nom (« 15 », « 15+ »).
  final String? ready;

  /// Le même nombre, lu à voix haute : « 15 titres prêts ».
  final String? readyLabel;

  /// Le grand rayon du moment : titre en Anton.
  final bool large;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  const VjodRayonTile({
    super.key,
    required this.width,
    required this.height,
    required this.scale,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.art,
    this.logoUrl,
    this.icon,
    this.ready,
    this.readyLabel,
    this.large = false,
    this.autofocus = false,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final radius = BorderRadius.circular(8 * s);
    final logo = logoUrl;
    return Semantics(
      button: true,
      label: [title, ?readyLabel].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: VjodFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        onTap: onTap,
        builder: (context, focused) => Padding(
          padding: EdgeInsets.all(ringOf(s)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: vjodFocusRing(s, on: focused),
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: SizedBox(
                width: width - 2 * ringOf(s),
                height: height - 2 * ringOf(s),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: vjodInk.withValues(alpha: 0.12)),
                  ),
                  child: ColoredBox(
                    color: Color.alphaBlend(
                      vjodInk.withValues(alpha: 0.06),
                      vjodPage,
                    ),
                    child: logo == null
                        ? _picture(context)
                        : Padding(
                            padding: EdgeInsets.all(22 * s),
                            child: OfflineAwareImage(
                              imageUrl: logo,
                              fit: BoxFit.contain,
                              placeholder: (_, _) => Align(
                                alignment: Alignment.bottomLeft,
                                child: _name(),
                              ),
                              errorWidget: (_, _, _) => Align(
                                alignment: Alignment.bottomLeft,
                                child: _name(),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _picture(BuildContext context) {
    final s = scale;
    final dessin = art;
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Stack(
      fit: StackFit.expand,
      children: [
        if (dessin != null)
          Image.asset(
            dessin,
            fit: BoxFit.cover,
            cacheWidth: pixels > 864 ? null : pixels,
            errorBuilder: (_, e, _) {
              debugPrint('[Explorer] Dessin illisible $dessin : $e');
              return const SizedBox.shrink();
            },
          )
        else if (icon != null)
          Align(
            alignment: const Alignment(0, -0.35),
            child: Icon(icon, size: 34 * s, color: vjodInk.withValues(alpha: 0.6)),
          ),
        // Le nom reste lisible sur un dessin clair.
        if (dessin != null)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                stops: const [0, 0.55],
                colors: [
                  vjodPage.withValues(alpha: 0.85),
                  vjodPage.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.all(12 * s),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ready == null
                ? _name()
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(child: _name()),
                      SizedBox(width: 8 * s),
                      Icon(Icons.play_arrow_rounded, size: 18 * s, color: AppColorScheme.statusAvailable),
                      Text(
                        ready!,
                        style: TextStyle(
                          color: AppColorScheme.statusAvailable,
                          fontSize: 16 * s,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _name() {
    final s = scale;
    final ligne = subtitle;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: Text(
            large ? title.toUpperCase() : title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: large
                ? vjodDisplay(32 * s, height: 1.1)
                : TextStyle(
                    color: vjodInk,
                    fontSize: 17 * s,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
                  ),
          ),
        ),
        if (ligne != null)
          Padding(
            padding: EdgeInsets.only(top: 4 * s),
            child: Text(
              ligne,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: vjodInk.withValues(alpha: 0.75),
                fontSize: 16 * s,
              ),
            ),
          ),
      ],
    );
  }
}
