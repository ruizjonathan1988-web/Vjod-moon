import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/input_mode_tracker.dart';
import '../../../util/platform_detection.dart';

/// Le bouton « Demander » de VJOD, dessiné comme sur la fiche d'un film
/// (bouton Seerr de item_detail_screen.dart, style VJOD) : un mot dans un
/// bloc gris foncé (ou ivoire pour le bouton principal), et un anneau ivoire
/// quand il a le focus. Sert là où ce bouton ne peut pas être repris tel
/// quel (demandes de jeux), pour que « Demander » ait partout la même tête.
class VjodRequestButton extends StatefulWidget {
  const VjodRequestButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.autofocus = false,
    this.compact = false,
    this.primary = false,
    this.icon,
    this.focusNode,
  });

  final String label;

  /// Null : bouton grisé (demande en cours d'envoi).
  final VoidCallback? onPressed;
  final bool autofocus;

  /// Plus bas, pour tenir dans une ligne de liste.
  final bool compact;

  /// Bouton principal de la fiche : bloc ivoire avec son icône, comme
  /// « Demander » sur la fiche d'un film qui n'est pas encore là.
  final bool primary;
  final IconData? icon;
  final FocusNode? focusNode;

  @override
  State<VjodRequestButton> createState() => _VjodRequestButtonState();
}

class _VjodRequestButtonState extends State<VjodRequestButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isMobile =
        !PlatformDetection.isTV &&
        (PlatformDetection.useMobileUi ||
            MediaQuery.sizeOf(context).width < 600);
    final width = MediaQuery.sizeOf(context).width;
    final u = isMobile ? 1.0 : (width / 1334).clamp(0.55, 1.4);
    final baseHeight = isMobile ? 48.0 : 50.0 * u;
    final height = widget.compact ? baseHeight * 0.8 : baseHeight;
    final fontSize = (isMobile ? 16.0 : 19.0 * u) * (widget.compact ? 0.9 : 1);
    final iconSize = isMobile ? 20.0 : 20.0 * u;

    final enabled = widget.onPressed != null;
    final showHighlight =
        enabled &&
        (_hovered || InputModeTracker.showFocusVisuals(context, _focused));
    final ink = AppColorScheme.onSurface;
    final page = AppColorScheme.background;
    final light = widget.primary || showHighlight;
    final fill = light ? ink : AppColorScheme.buttonNormal;
    final fg = (light ? page : ink).withValues(alpha: enabled ? 1 : 0.5);
    final showIcon = widget.primary && widget.icon != null;

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: enabled,
      onFocusChange: (value) => setState(() => _focused = value),
      onKeyEvent: (_, event) {
        if (enabled && isActivateKey(event)) {
          widget.onPressed!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: height,
            padding: EdgeInsets.symmetric(horizontal: (isMobile ? 16 : 28) * u),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(6 * u),
              boxShadow: showHighlight
                  ? [
                      BoxShadow(color: page, spreadRadius: 2.5 * u),
                      BoxShadow(color: ink, spreadRadius: 5 * u),
                    ]
                  : null,
            ),
            // Pas d'« alignment » : il étirerait le bouton sur toute la
            // largeur disponible. La rangée le garde à sa taille.
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showIcon) ...[
                  Icon(widget.icon, color: fg, size: iconSize),
                  SizedBox(width: 10 * u),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: TextStyle(
                      color: fg,
                      fontWeight: FontWeight.w700,
                      fontSize: fontSize,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
