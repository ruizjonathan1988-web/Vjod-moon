import 'vjod_widgets.dart';

/// VJOD 5.36 : sur téléphone, la barre du bas garde quatre onglets
/// (Accueil, Films, Séries, Direct) et un cinquième « Plus » qui ouvre le
/// reste (Sport, Jeux, Explorer, Bientôt, En route).
///
/// [main] liste les libellés qui restent dans la barre ; [dropped] ceux qui
/// n'apparaissent nulle part (le Replay vit dans Direct).
({List<VjodNavItem> bar, List<VjodNavItem> more}) splitPhoneTabs(
  List<VjodNavItem> tabs, {
  required Set<String> main,
  Set<String> dropped = const {},
}) {
  final bar = <VjodNavItem>[];
  final more = <VjodNavItem>[];
  for (final t in tabs) {
    if (dropped.contains(t.label)) continue;
    (main.contains(t.label) ? bar : more).add(t);
  }
  // Un seul onglet en trop n'a pas besoin de « Plus » : il garde sa place.
  if (more.length == 1) {
    bar.add(more.single);
    more.clear();
  }
  return (bar: bar, more: more);
}
