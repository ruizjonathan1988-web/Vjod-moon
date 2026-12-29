import 'package:flutter/material.dart';

import 'vjod_widgets.dart';

/// Une action de la fiche : son id (rendu par [showVjodActionSheet]), son
/// icône et son texte. [accent] la met en rouge (Enregistrer, Regarder).
class VjodSheetAction {
  final String id;
  final IconData icon;
  final String label;
  final bool accent;

  const VjodSheetAction(this.id, this.icon, this.label, {this.accent = false});
}

/// VJOD 5.38 : la même fiche partout (Direct, Sport, guide, enregistrements)
/// pour un programme, un match ou un replay : un titre, une ligne, et les
/// actions (Regarder, Enregistrer, Me prévenir, Suivre…). La première a le
/// focus, ou celle de [current], déjà choisie ; Retour ferme. Rend l'id choisi,
/// ou null.
Future<String?> showVjodActionSheet(
  BuildContext context, {
  required String title,
  String subtitle = '',
  required List<VjodSheetAction> actions,
  String? current,
}) {
  final start = actions.indexWhere((a) => a.id == current);
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: vjodPage,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) => SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title.toUpperCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: vjodDisplay(28),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 15),
                  ),
                ],
                const SizedBox(height: 12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final (i, a) in actions.indexed)
                        Semantics(
                          selected: current == null ? null : a.id == current,
                          child: VjodFocusable(
                          autofocus: i == (start < 0 ? 0 : start),
                          onTap: () => Navigator.of(sheetContext).pop(a.id),
                          builder: (context, focused) => Container(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              decoration: BoxDecoration(
                                color: focused ? vjodInk : vjodButton,
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: vjodFocusRing(1, on: focused),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    a.icon,
                                    size: 24,
                                    color: focused ? vjodPage : (a.accent ? vjodRed : vjodInk),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Text(
                                      a.label,
                                      style: TextStyle(
                                        color: focused ? vjodPage : vjodInk,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
