// Le tri par console, sous les groupes : une ligne qui défile, chaque console
// avec son icône.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/focus/dpad_keys.dart';
import '../../../util/games/vjod_consoles.dart';
import '../vjod/vjod_widgets.dart';
import 'vjod_recent_games.dart';

class VjodConsoleBar extends StatelessWidget {
  final List<VjodConsole> consoles;

  /// La console choisie, null pour toutes.
  final String? selected;
  final ValueChanged<String> onSelect;
  final double scale;
  final double side;

  const VjodConsoleBar({
    super.key,
    required this.consoles,
    required this.selected,
    required this.onSelect,
    this.scale = 1,
    this.side = 16,
  });

  /// Bas mène à la rangée juste dessous, même quand elle est trop courte pour
  /// passer sous la console choisie : sinon la sélection la sautait.
  static KeyEventResult _down(FocusNode node, KeyEvent event) {
    if (!event.isActionable || !event.logicalKey.isDownKey) return KeyEventResult.ignored;
    final from = node.rect;
    FocusNode? best;
    for (final n in node.nearestScope?.traversalDescendants ?? const <FocusNode>[]) {
      if (n.rect.top < from.bottom - 1 || _isSeeAll(n) || !_onPage(n, node)) continue;
      if (best == null) {
        best = n;
        continue;
      }
      final higher = best.rect.top - n.rect.top;
      final nearer =
          (best.rect.center.dx - from.center.dx).abs() - (n.rect.center.dx - from.center.dx).abs();
      if (higher > 24 || (higher > -24 && nearer > 0)) best = n;
    }
    if (best == null) return KeyEventResult.ignored;
    best.requestFocus();
    return KeyEventResult.handled;
  }

  /// Dans la page de Jeux, pas dans le menu posé à gauche.
  static bool _onPage(FocusNode n, FocusNode bar) {
    final page = bar.context?.findAncestorWidgetOfExactType<VjodConsoleBarPage>();
    return page == null ||
        identical(n.context?.findAncestorWidgetOfExactType<VjodConsoleBarPage>(), page);
  }

  /// « Tout voir » est au-dessus de sa rangée : les jeux d'abord.
  static bool _isSeeAll(FocusNode n) => n.debugLabel == 'tout-voir';

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      // La place de l'anneau de sélection.
      padding: EdgeInsets.symmetric(horizontal: side, vertical: 5 * s),
      child: Row(
        children: [
          for (final (i, c) in consoles.indexed)
            Padding(
              // Une console qui arrive avant elle ne lui prend pas la sélection.
              key: ValueKey(c.key),
              padding: EdgeInsets.only(left: i == 0 ? 0 : 9 * s),
              child: Builder(
                builder: (chip) => Semantics(
                  button: true,
                  selected: c.key == selected,
                  child: VjodFocusable(
                    key: ValueKey('console-${c.key}'),
                    touchTarget: true,
                    onTap: () => onSelect(c.key),
                    onKeyEvent: _down,
                    onFocusChange: (f) {
                      if (!f) return;
                      Scrollable.ensureVisible(
                        chip,
                        alignment: 0.5,
                        duration: const Duration(milliseconds: 200),
                      );
                    },
                    builder: (context, focused) => _chip(c, c.key == selected, focused, s),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip(VjodConsole c, bool on, bool focused, double s) => AnimatedContainer(
    duration: const Duration(milliseconds: 120),
    padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 6 * s),
    decoration: BoxDecoration(
      color: on ? vjodInk : AppColorScheme.surface,
      borderRadius: BorderRadius.circular(999),
      boxShadow: vjodFocusRing(s * 0.6, on: focused),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GameConsoleIcon(c, height: 20 * s),
        SizedBox(width: 8 * s),
        Text(
          c.label,
          style: TextStyle(
            color: on ? vjodPage : vjodInk,
            fontSize: 15 * s,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

/// La page que trie la ligne des consoles : Bas y reste.
class VjodConsoleBarPage extends StatelessWidget {
  final Widget child;
  const VjodConsoleBarPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) => child;
}
