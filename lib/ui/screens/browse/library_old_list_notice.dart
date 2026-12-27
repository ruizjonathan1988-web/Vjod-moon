import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/focus/dpad_keys.dart';
import '../../../util/vjod_text.dart';
import '../../widgets/vjod/vjod_widgets.dart';

/// Above a library that shows the list kept on the device because the server
/// gave no fresh one: says so, with a way to try again.
class LibraryOldListNotice extends StatefulWidget {
  /// The server could not be reached at all, as opposed to answering an error.
  final bool unreachable;

  /// A new try is on its way.
  final bool trying;
  final VoidCallback onRetry;
  final FocusNode focusNode;
  final VoidCallback onUp;

  /// Puts the focus back in the list. False when it has nowhere to go.
  final bool Function() onDown;
  final double horizontalPadding;

  const LibraryOldListNotice({
    super.key,
    required this.unreachable,
    required this.trying,
    required this.onRetry,
    required this.focusNode,
    required this.onUp,
    required this.onDown,
    required this.horizontalPadding,
  });

  @override
  State<LibraryOldListNotice> createState() => _LibraryOldListNoticeState();
}

class _LibraryOldListNoticeState extends State<LibraryOldListNotice> {
  bool _focused = false;

  void _retry() {
    if (!widget.trying) widget.onRetry();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (isActivateKey(event)) {
      _retry();
      return KeyEventResult.handled;
    }
    if (!event.isActionable) return KeyEventResult.ignored;
    if (event.logicalKey.isUpKey) {
      widget.onUp();
      return KeyEventResult.handled;
    }
    if (event.logicalKey.isDownKey && widget.onDown()) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.unreachable
        ? vjodText(
            context,
            fr: 'Le serveur ne répond pas : cette liste n’est peut-être plus à jour.',
            en: 'The server isn’t answering: this list may be out of date.',
            ru: 'Сервер не отвечает: этот список мог устареть.',
            zh: '服务器没有响应：此列表可能不是最新的。',
          )
        : vjodText(
            context,
            fr: 'Le serveur a répondu une erreur : cette liste n’est peut-être plus à jour.',
            en: 'The server answered with an error: this list may be out of date.',
            ru: 'Сервер ответил ошибкой: этот список мог устареть.',
            zh: '服务器返回错误：此列表可能不是最新的。',
          );
    final label = widget.trying
        ? vjodText(
            context,
            fr: 'Nouvel essai…',
            en: 'Trying again…',
            ru: 'Новая попытка…',
            zh: '正在重试…',
          )
        : vjodText(
            context,
            fr: 'Réessayer',
            en: 'Try again',
            ru: 'Повторить',
            zh: '重试',
          );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.horizontalPadding,
        vertical: 8,
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              text,
              style: TextStyle(
                color: AppColorScheme.onSurface.withAlpha(204),
                fontSize: 16,
              ),
            ),
          ),
          Focus(
            focusNode: widget.focusNode,
            onFocusChange: (f) => setState(() => _focused = f),
            onKeyEvent: _onKey,
            child: Semantics(
              button: true,
              child: VjodButton(
                label: label,
                onTap: _retry,
                ringed: _focused,
                compact: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
