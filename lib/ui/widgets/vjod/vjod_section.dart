import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

/// Les rubriques de VJOD : chacune a sa couleur, son fond et sa lumière, déjà
/// peinte floue pour que l'écran ne calcule aucun flou.
enum VjodSection {
  accueil(Color(0xFF2C0D0D), Color(0xFFE27D7B)),
  films(Color(0xFF2A0C18), Color(0xFFDC7C9E)),
  series(Color(0xFF260E22), Color(0xFFCC80C0)),
  direct(Color(0xFF1F112A), Color(0xFFB488DA)),
  jeux(Color(0xFF16142F), Color(0xFF9593E9)),
  sport(Color(0xFF0A1830), Color(0xFF719EEC)),
  explorer(Color(0xFF001B2B), Color(0xFF43A9E2)),
  route(Color(0xFF001D21), Color(0xFF01B2C8));

  const VjodSection(this.tint, this.color);

  /// Le haut de la page.
  final Color tint;

  /// Ce qui est allumé : l'onglet ouvert, la rangée choisie.
  final Color color;

  String get halo => 'assets/halos/halo-$name.webp';
}

/// Le fond d'une rubrique : sa couleur en haut, qui s'éteint avant le milieu
/// de l'écran. Une image déjà peinte, teintée puis étirée : le même dégradé,
/// calculé point par point, prenait un cinquième du dessin de Jeux à chaque
/// image. Les autres thèmes gardent leur fond.
class VjodSectionGlow extends StatelessWidget {
  final VjodSection section;
  const VjodSectionGlow(this.section, {super.key});

  static const asset = 'assets/halos/fond-rubrique.webp';

  @override
  Widget build(BuildContext context) {
    if (ThemeRegistry.active.id != ThemeRegistry.vjodId) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: FractionallySizedBox(
          widthFactor: 1,
          // Plus bas, le fond est déjà éteint : rien à dessiner.
          heightFactor: 0.64,
          child: Image.asset(
            asset,
            fit: BoxFit.fill,
            color: section.tint,
            colorBlendMode: BlendMode.srcIn,
            filterQuality: FilterQuality.low,
            excludeFromSemantics: true,
          ),
        ),
      ),
    );
  }
}

/// Une page sur le fond de sa rubrique. Le menu prend la même couleur : sans
/// ce fond, il se découpait en rectangle sur le noir.
class VjodSectionPage extends StatelessWidget {
  /// Sans rubrique, la page garde son fond.
  final VjodSection? section;
  final Widget child;
  const VjodSectionPage(this.section, {super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [if (section case final s?) VjodSectionGlow(s), child],
  );
}
