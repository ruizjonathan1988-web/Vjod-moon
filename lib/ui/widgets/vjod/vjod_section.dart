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
/// de l'écran. Un dégradé fixe, rien à calculer en défilant. Les autres thèmes
/// gardent leur fond.
class VjodSectionGlow extends StatelessWidget {
  final VjodSection section;
  const VjodSectionGlow(this.section, {super.key});

  @override
  Widget build(BuildContext context) {
    if (ThemeRegistry.active.id != ThemeRegistry.vjodId) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.2, 0.42, 0.64],
            colors: [
              section.tint,
              section.tint.withValues(alpha: 0.7),
              section.tint.withValues(alpha: 0.24),
              section.tint.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}
