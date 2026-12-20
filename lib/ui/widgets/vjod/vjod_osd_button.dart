// Un bouton des commandes du lecteur, dessiné comme ceux du lecteur du
// serveur : une icône (ou un court texte) sur un disque, un anneau blanc quand
// la télécommande est dessus. Le lecteur Ma TV s'en sert pour avoir la même
// allure que le lecteur du serveur, sans toucher à ce dernier.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Les couleurs du lecteur VJOD : ivoire pour Lecture, voile pour le reste.
const vjodOsdIvory = Color(0xFFEDEBE6);
const vjodOsdInk = Color(0xFF0B0B0D);
const vjodOsdVeil = Color(0x1FEDEBE6);

class VjodOsdButton extends StatefulWidget {
  final IconData? icon;

  /// Un texte à la place de l'icône (la vitesse : « 1x »).
  final String? text;
  final VoidCallback onPressed;
  final String? tooltip;
  final FocusNode? focusNode;
  final double size;
  final double extent;
  final Color? fill;
  final Color iconColor;

  const VjodOsdButton({
    super.key,
    this.icon,
    this.text,
    required this.onPressed,
    this.tooltip,
    this.focusNode,
    this.size = 24,
    this.extent = 48,
    this.fill,
    this.iconColor = Colors.white,
  });

  @override
  State<VjodOsdButton> createState() => _VjodOsdButtonState();
}

class _VjodOsdButtonState extends State<VjodOsdButton> {
  FocusNode? _own;
  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());
  bool _focused = false;

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glyph = widget.text != null
        ? Text(widget.text!, style: TextStyle(color: widget.iconColor, fontSize: widget.size * 0.62, fontWeight: FontWeight.w600))
        : Icon(widget.icon, color: widget.iconColor, size: widget.size);
    final disc = widget.fill == null
        ? glyph
        : Container(
            width: widget.extent * 0.86,
            height: widget.extent * 0.86,
            decoration: BoxDecoration(color: widget.fill, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: glyph,
          );
    final button = Focus(
      focusNode: _node,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
          widget.onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: widget.extent,
          height: widget.extent,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _focused ? Colors.white.withValues(alpha: 0.22) : Colors.transparent,
            border: _focused ? Border.all(color: Colors.white, width: 2) : null,
          ),
          child: disc,
        ),
      ),
    );
    final tip = widget.tooltip;
    return tip == null || tip.isEmpty ? button : Tooltip(message: tip, child: button);
  }
}
