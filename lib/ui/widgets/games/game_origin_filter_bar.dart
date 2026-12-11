import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../preference/user_preferences.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/games/merged_game_library.dart';
import '../../../util/platform_detection.dart';

/// Text of each choice of the origin filter.
String gameOriginFilterLabel(GameOriginFilter filter) => switch (filter) {
  GameOriginFilter.all => 'Tous',
  GameOriginFilter.server => 'Serveur',
  GameOriginFilter.device => 'Appareil',
};

/// The filter last chosen on this device, [GameOriginFilter.all] when none
/// was or the preferences cannot be read.
GameOriginFilter readGameOriginFilter() {
  try {
    if (!GetIt.instance.isRegistered<UserPreferences>()) {
      return GameOriginFilter.all;
    }
    return GameOriginFilter.fromStorage(
      GetIt.instance<UserPreferences>().gameOriginFilter(),
    );
  } catch (_) {
    return GameOriginFilter.all;
  }
}

/// Remembers [filter] on this device. Best effort.
void saveGameOriginFilter(GameOriginFilter filter) {
  try {
    if (!GetIt.instance.isRegistered<UserPreferences>()) return;
    GetIt.instance<UserPreferences>()
        .setGameOriginFilter(filter.storageKey)
        .then<void>((_) {}, onError: (Object error) {});
  } catch (_) {
    // A filter that is not remembered is not worth an error.
  }
}

/// Tous · Serveur · Appareil, in the style of the games alphabet bar so the
/// header reads as one row. Each choice is focusable with the remote.
class GameOriginFilterBar extends StatelessWidget {
  const GameOriginFilterBar({
    super.key,
    required this.selected,
    required this.onChanged,
    this.onNavigateUp,
    this.focusNodes,
  });

  final GameOriginFilter selected;
  final ValueChanged<GameOriginFilter> onChanged;

  /// Called when the user presses up on a choice, so the screen can move
  /// focus to the control above it.
  final VoidCallback? onNavigateUp;
  final Map<GameOriginFilter, FocusNode>? focusNodes;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final filter in GameOriginFilter.values)
          _GameOriginFilterButton(
            key: ValueKey('game-origin-filter-${filter.storageKey}'),
            label: gameOriginFilterLabel(filter),
            isSelected: selected == filter,
            focusNode: focusNodes?[filter],
            onNavigateUp: onNavigateUp,
            onTap: () => onChanged(filter),
          ),
      ],
    );
  }
}

class _GameOriginFilterButton extends StatefulWidget {
  const _GameOriginFilterButton({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.focusNode,
    this.onNavigateUp,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final VoidCallback? onNavigateUp;

  @override
  State<_GameOriginFilterButton> createState() =>
      _GameOriginFilterButtonState();
}

class _GameOriginFilterButtonState extends State<_GameOriginFilterButton> {
  bool _focused = false;
  bool _hovered = false;

  double get _desktopScale {
    try {
      if (!GetIt.instance.isRegistered<UserPreferences>()) return 1.0;
      return GetIt.instance<UserPreferences>()
          .get(UserPreferences.desktopUiScale)
          .scaleFactor;
    } catch (_) {
      return 1.0;
    }
  }

  Color get _focusColor {
    final theme = ThemeRegistry.active;
    if (theme.id == ThemeRegistry.neonPulseId) {
      return theme.borders.focusBorder.color;
    }
    try {
      if (GetIt.instance.isRegistered<UserPreferences>()) {
        return Color(
          GetIt.instance<UserPreferences>()
              .get(UserPreferences.focusColor)
              .colorValue,
        );
      }
    } catch (_) {}
    return AppColorScheme.accent;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (widget.onNavigateUp != null &&
        event.isActionable &&
        event.logicalKey.isUpKey) {
      widget.onNavigateUp!();
      return KeyEventResult.handled;
    }
    if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
    if (event is KeyDownEvent) widget.onTap();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final scale = _desktopScale;
    final tv = PlatformDetection.isTV;
    final height = PlatformDetection.useMobileUi ? 44.0 : 30 * scale;
    final showBorder = _focused || _hovered;
    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Focus(
          focusNode: widget.focusNode,
          onFocusChange: (value) => setState(() => _focused = value),
          onKeyEvent: _onKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: SizedBox(
              height: height,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 30 * scale,
                  margin: EdgeInsets.symmetric(horizontal: 2 * scale),
                  padding: EdgeInsets.symmetric(horizontal: 10 * scale),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: widget.isSelected
                        ? AppColorScheme.onSurface.withAlpha(26)
                        : null,
                    borderRadius: AppRadius.circular(4),
                    border: showBorder
                        ? Border.fromBorderSide(
                            ThemeRegistry.active.borders.focusBorder.copyWith(
                              color: _focusColor,
                              width: 1.5,
                            ),
                          )
                        : null,
                  ),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: (tv ? 16 : 15) * scale,
                      fontWeight: widget.isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: widget.isSelected
                          ? AppColorScheme.accent
                          : AppColorScheme.onSurface.withAlpha(140),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
