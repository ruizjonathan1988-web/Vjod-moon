// Une page sans rien à montrer : un dessin, un titre, une phrase, et de quoi
// repartir. Jamais une page vide sans explication.
import 'package:flutter/material.dart';

import 'vjod_widgets.dart';

/// Les dessins des pages vides, au trait et transparents.
enum VjodEmptyArt {
  direct('direct'),
  sport('sport'),
  route('route'),
  games('jeux-filtre'),
  server('serveur'),
  film('film'),
  serie('serie'),
  update('maj');

  const VjodEmptyArt(this.file);
  final String file;

  String get asset => 'assets/vides/$file.webp';
}

class VjodEmpty extends StatelessWidget {
  final VjodEmptyArt art;
  final String title;
  final String message;

  /// Le bouton pour repartir, s'il y en a un.
  final String? action;
  final IconData? icon;
  final VoidCallback? onAction;
  final double scale;
  final bool autofocus;
  final FocusNode? focusNode;

  const VjodEmpty({
    super.key,
    required this.art,
    required this.title,
    required this.message,
    this.action,
    this.icon,
    this.onAction,
    this.scale = 1,
    this.autofocus = false,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    // Sur une petite télé en grandes lettres, tout peut dépasser : ça défile.
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: 24 * s, vertical: 14 * s),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 560 * s),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                art.asset,
                height: 136 * s,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
              ),
              SizedBox(height: 14 * s),
              Text(
                title.toUpperCase(),
                textAlign: TextAlign.center,
                style: vjodDisplay(32 * s, height: 1.15),
              ),
              SizedBox(height: 8 * s),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: vjodInk.withValues(alpha: 0.8),
                  fontSize: 18 * s,
                  height: 1.35,
                ),
              ),
              if ((action, onAction) case (final action?, final onAction?)) ...[
                SizedBox(height: 16 * s),
                VjodFocusable(
                  touchTarget: true,
                  focusNode: focusNode,
                  autofocus: autofocus,
                  onTap: onAction,
                  builder: (context, focused) => VjodButton(
                    label: action,
                    icon: icon,
                    light: true,
                    compact: true,
                    ringed: focused,
                    scale: s,
                    onTap: onAction,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
