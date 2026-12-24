import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Moves the focus the way an arrow points, as Flutter does by itself
/// everywhere but in a browser, where the arrows only scroll.
///
/// The page still scrolls with nothing in use, or nothing further that way. A
/// text field keeps its arrows, and so does the browser with a modifier held:
/// Alt and an arrow is its own way back.
KeyEventResult moveFocusWithArrow(KeyEvent event) {
  final direction = switch (event.logicalKey) {
    LogicalKeyboardKey.arrowUp => TraversalDirection.up,
    LogicalKeyboardKey.arrowDown => TraversalDirection.down,
    LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
    LogicalKeyboardKey.arrowRight => TraversalDirection.right,
    _ => null,
  };
  if (direction == null || event is KeyUpEvent) return KeyEventResult.ignored;
  final focus = primaryFocus;
  final place = focus?.context;
  if (focus == null || focus is FocusScopeNode || place == null) {
    return KeyEventResult.ignored;
  }
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isAltPressed ||
      keyboard.isControlPressed ||
      keyboard.isMetaPressed ||
      keyboard.isShiftPressed ||
      place.findAncestorWidgetOfExactType<EditableText>() != null) {
    return KeyEventResult.ignored;
  }
  return focus.focusInDirection(direction)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;
}
