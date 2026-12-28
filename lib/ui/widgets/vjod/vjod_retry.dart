import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import 'vjod_empty.dart';
import 'vjod_widgets.dart';

/// What didn't answer, with a button to ask again.
class VjodRetry extends StatelessWidget {
  const VjodRetry({
    super.key,
    required this.message,
    required this.onRetry,
    this.scale = 1,
    this.autofocus = false,
    this.alignment = CrossAxisAlignment.center,
    this.focusNode,
    this.art,
    this.title,
  });

  final String message;
  final VoidCallback onRetry;
  final double scale;
  final bool autofocus;
  final CrossAxisAlignment alignment;
  final FocusNode? focusNode;

  /// Quand toute la page attend cette réponse : un dessin et un titre.
  final VjodEmptyArt? art;
  final String? title;

  @override
  Widget build(BuildContext context) {
    if ((art, title) case (final art?, final title?)) {
      return VjodEmpty(
        art: art,
        title: title,
        message: message,
        action: AppLocalizations.of(context).retry,
        icon: Icons.refresh_rounded,
        onAction: onRetry,
        scale: scale,
        autofocus: autofocus,
        focusNode: focusNode,
      );
    }
    return _line(context);
  }

  Widget _line(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: alignment,
    children: [
      Text(
        message,
        style: TextStyle(
          color: vjodInk.withValues(alpha: 0.7),
          fontSize: 16 * scale,
        ),
      ),
      SizedBox(height: 14 * scale),
      VjodFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        onTap: onRetry,
        builder: (context, focused) => VjodButton(
          label: AppLocalizations.of(context).retry,
          icon: Icons.refresh_rounded,
          compact: true,
          ringed: focused,
          scale: scale,
          onTap: onRetry,
        ),
      ),
    ],
  );
}
