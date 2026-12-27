import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/game_library.dart';
import '../../../util/game_artwork_cache.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/input_mode_tracker.dart';
import '../../../util/platform_detection.dart';
import '../bounded_network_image.dart';
import '../games/game_cartridge.dart';
import '../media_card.dart';
import '../vjod/vjod_widgets.dart';
import 'game_card_focus_frame.dart';
import 'retro_artwork_shape.dart';

/// A box-art card for one game, with a seeded color + controller-icon fallback
/// for the many games that have no art, and a title caption. Always focusable
/// (d-pad / gamepad navigation works on every platform, not just TV). Shared by
/// the library grid and the detail screen's related rail.
///
/// Built on the same self-contained focus pattern as [MediaCard]: the card owns
/// its own [MouseRegion] + [Focus] + scale animation and draws exactly one focus
/// border (via [GameCardFocusFrame]). It deliberately does not use
/// `FocusableWrapper`, so there is no second, wrapper-drawn border to collide
/// with the frame.
class GamePosterCard extends StatefulWidget {
  const GamePosterCard({
    super.key,
    this.imageUrl,
    required this.title,
    required this.fileName,
    required this.seed,
    required this.onTap,
    this.width = 108,
    this.imageHeight,
    this.artworkSlotHeight,
    this.autofocus = false,
    this.focusColor,
    this.cardFocusExpansion = true,
    this.suppressFocusGlow = false,
    this.onFocus,
    this.onFocusLost,
    this.onHoverStart,
    this.onHoverEnd,
    this.focusNode,
    this.onKeyEvent,
    this.stopRightTraversal = false,
    this.loadArtwork = true,
    this.onArtworkLoadFinished,
    this.autoScroll = true,
    this.cacheManager,
    this.artwork,
    this.onArtworkError,
    this.badge,
    this.dimmed = false,
    this.family,
    this.caption,
  });

  final String? imageUrl;
  final String title;
  final String fileName;
  final String seed;
  final VoidCallback onTap;
  final double width;

  /// Art height; null is the portrait card.
  final double? imageHeight;

  /// Bottom-aligns the art in a slot this tall, so mixed shapes share a baseline.
  final double? artworkSlotHeight;
  final bool autofocus;
  final Color? focusColor;
  final bool cardFocusExpansion;
  final bool suppressFocusGlow;
  final VoidCallback? onFocus;
  final VoidCallback? onFocusLost;
  final VoidCallback? onHoverStart;
  final VoidCallback? onHoverEnd;
  final FocusNode? focusNode;
  final FocusOnKeyEventCallback? onKeyEvent;
  final bool stopRightTraversal;
  final bool loadArtwork;
  final VoidCallback? onArtworkLoadFinished;
  final bool autoScroll;
  final BaseCacheManager? cacheManager;

  /// A protocol-2, bytes-backed artwork widget supplied by the owning screen.
  /// When present it replaces the legacy cache-manager URL path entirely.
  final Widget? artwork;
  final ValueChanged<Object>? onArtworkError;

  /// Small widget pinned to the top right corner of the art (VJOD: the
  /// « Serveur » / « Appareil » origin badge).
  final Widget? badge;

  /// VJOD : un jeu qu'on n'a pas encore, estompé. Un voile de la couleur du
  /// fond donne le même gris qu'un `Opacity`, sans un calque par carte.
  final bool dimmed;

  /// VJOD : la jaquette devient l'étiquette d'une cartouche de cette famille.
  /// Sans jaquette, l'étiquette porte le nom du jeu.
  final GameFamily? family;

  /// VJOD : une ligne sous le titre (la console), qui tient alors sur une.
  final String? caption;

  @override
  State<GamePosterCard> createState() => _GamePosterCardState();
}

class _GamePosterCardState extends State<GamePosterCard> {
  bool _hovered = false;
  bool _focused = false;

  /// The highlight belongs to the input actually in use. A pointer resting on a
  /// card would otherwise keep it highlighted for as long as it sits there,
  /// leaving a second, stationary border while the d-pad moves focus elsewhere.
  ///
  /// Keyed on whether a pointer is *live* rather than on [InputModeTracker.of],
  /// because that stays pinned to keyboard on TV -- which would mean a mouse
  /// on a TV box could never highlight anything.
  bool _activeIn(bool pointerLive) => pointerLive ? _hovered : _focused;

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    // Screen-supplied handling (TV back-to-alpha, right-edge stop) wins first,
    // matching how FocusableWrapper honored its `onKeyEvent` override ahead of
    // its own defaults.
    final override = widget.onKeyEvent?.call(node, event);
    if (override != null && override != KeyEventResult.ignored) return override;

    // Fold the right-edge traversal stop into this single key path instead of a
    // separate `Shortcuts`/`DoNothingAndStopPropagationIntent` wrapper.
    if (widget.stopRightTraversal &&
        event.isActionable &&
        event.logicalKey.isRightKey) {
      return KeyEventResult.handled;
    }

    if (event is KeyDownEvent && event.logicalKey.isSelectKey) {
      widget.onTap();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleFocusChange(bool hasFocus) {
    setState(() => _focused = hasFocus);
    if (hasFocus) {
      widget.onFocus?.call();
      if (widget.autoScroll) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollIntoView());
      }
    } else if (!_hovered) {
      widget.onFocusLost?.call();
    }
  }

  void _scrollIntoView() {
    if (!mounted) return;
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeIn(InputModeTracker.pointerIsLive(context));
    final scale = widget.cardFocusExpansion && active
        ? MediaCard.focusScale
        : 1.0;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHoverStart?.call();
      },
      onExit: (_) {
        setState(() => _hovered = false);
        if (!_focused) widget.onHoverEnd?.call();
      },
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onKeyEvent: _handleKeyEvent,
        onFocusChange: _handleFocusChange,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: RepaintBoundary(
            child: _buildCard(context, active, scale),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(BuildContext context, bool active, double scale) {
    final url = widget.imageUrl;
    final borders = ThemeRegistry.active.borders;
    final baseTextStyle =
        Theme.of(context).textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
    final titleColor = isNeon ? AppColorScheme.accent : baseTextStyle.color;
    final titleStyle = baseTextStyle.copyWith(
      color: widget.dimmed ? titleColor?.withValues(alpha: 0.62) : titleColor,
      fontWeight: FontWeight.bold,
      fontSize: (baseTextStyle.fontSize ?? 12) + 1,
      shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
    );

    Widget art = AnimatedScale(
      scale: scale,
      duration: const Duration(milliseconds: 150),
      curve: PlatformDetection.isAppleTV ? Curves.easeOutCubic : Curves.linear,
      alignment: Alignment.bottomCenter,
      child: _framed(
        active,
        SizedBox(
          width: widget.width,
          height:
              widget.imageHeight ??
              widget.width * RetroArtworkShape.portraitHeightRatio,
          child: _withBadge(_shaped(
            borders.cardRadius,
                !widget.loadArtwork || (url == null && widget.artwork == null)
                ? _fallback()
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      // Keep the seeded game fallback visible while artwork
                      // fetches and decodes for newly built rows.
                      _fallback(),
                      if (widget.artwork != null)
                        widget.artwork!
                      else
                        BoundedNetworkImage(
                          imageUrl: url!,
                          cacheManager:
                              widget.cacheManager ?? gameArtworkCacheManager,
                          fit: BoxFit.cover,
                          maxWidth: 1024,
                          onLoadFinished: widget.onArtworkLoadFinished,
                          // The fallback underneath remains visible on error.
                          errorBuilder: (_, _, error) {
                            widget.onArtworkError?.call(error);
                            return const SizedBox.shrink();
                          },
                        ),
                      if (widget.dimmed)
                        ColoredBox(
                          color: AppColorScheme.background.withValues(
                            alpha: 0.38,
                          ),
                        ),
                    ],
                  ),
          )),
        ),
      ),
    );
    if (widget.artworkSlotHeight case final slot?) {
      art = SizedBox(
        height: slot,
        child: Align(alignment: Alignment.bottomCenter, child: art),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The single focus border + glow lives here and nowhere else.
        art,
        const SizedBox(height: 6),
        SizedBox(
          width: widget.width,
          child: Text(
            gameDisplayTitle(widget.title, widget.fileName),
            maxLines: widget.caption == null ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
        ),
        if (widget.caption case final caption?)
          SizedBox(
            width: widget.width,
            child: Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: baseTextStyle.copyWith(color: vjodInk.withValues(alpha: 0.7)),
            ),
          ),
      ],
    );
  }

  /// Une cartouche prend l'anneau ivoire des autres rangées de VJOD.
  Widget _framed(bool active, Widget child) => widget.family == null
      ? GameCardFocusFrame(
          active: active,
          focusColor: widget.focusColor,
          suppressFocusGlow: widget.suppressFocusGlow,
          child: child,
        )
      : DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: vjodFocusRing(0.7, on: active),
          ),
          child: child,
        );

  Widget _shaped(BorderRadius radius, Widget art) {
    final family = widget.family;
    return family == null
        ? ClipRRect(borderRadius: radius, child: art)
        : GameCartridge(family: family, label: art);
  }

  Widget _fallback() => _Fallback(
    seed: widget.seed,
    iconSize: widget.width * 0.3,
    title: widget.family == null
        ? null
        : gameDisplayTitle(widget.title, widget.fileName),
  );

  Widget _withBadge(Widget art) {
    final badge = widget.badge;
    if (badge == null) return art;
    return Stack(
      fit: StackFit.expand,
      children: [
        art,
        Positioned(top: 6, right: 6, child: badge),
      ],
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.seed, required this.iconSize, this.title});

  final String seed;
  final double iconSize;

  /// Le nom du jeu, écrit sur l'étiquette d'une cartouche.
  final String? title;

  @override
  Widget build(BuildContext context) {
    if (title case final title?) {
      return ColoredBox(
        color: gameFallbackColor(seed),
        child: Padding(
          padding: EdgeInsets.all(iconSize * 0.12),
          child: Center(
            child: Text(
              title.toUpperCase(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
              style: vjodDisplay(iconSize * 0.34, height: 1.1),
            ),
          ),
        ),
      );
    }
    return ColoredBox(
      color: gameFallbackColor(seed),
      child: Center(
        child: Icon(
          Icons.videogame_asset,
          size: iconSize,
          color: AppColorScheme.onSurface.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}
