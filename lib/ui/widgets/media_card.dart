import 'vjod/provider_play.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tvos/flutter_tvos.dart'
    show TvRemoteController, TvRemoteTouchEvent, TvRemoteTouchPhase;
import 'package:moonfin_design/moonfin_design.dart';

import 'seerr/seerr_media_type_badge.dart';
import '../../preference/preference_constants.dart';
import '../../util/platform_detection.dart';
import '../../util/focus/dpad_keys.dart';
import '../../util/focus/key_event_utils.dart';
import '../../util/item_watch_state.dart';
import '../../util/focus/scroll_utils.dart';
import 'anime_marker_badge.dart';
import 'bounded_network_image.dart';
import 'focus/glass_focus_halo.dart';
import 'marquee_text.dart';
import 'media_badge.dart';
import 'seerr/seerr_status_dot.dart';
import '../mixins/focus_state_mixin.dart';
import 'vjod/vjod_plank.dart';
import 'vjod/vjod_source_color.dart';
import 'vjod/vjod_title_kind.dart';

class MediaCard extends StatefulWidget {
  /// How much a focused card grows. A card with a title grows from the bottom
  /// of its artwork, so all of the extra height lands above it and half the
  /// extra width past each side. One without a title grows about its center.
  /// A layout that packs cards against a clip boundary or each other has to
  /// leave that much room or the focused card loses its edges.
  ///
  /// A television gets the larger pop because it's read from across a room.
  /// Every television lays out on the same canvas, so which television it is
  /// doesn't come into it.
  static double get focusScale => PlatformDetection.isTV ? 1.12 : 1.05;

  /// How much room to leave beside a card of [extent] so a focused one keeps
  /// its edges.
  ///
  /// Cards paint in the order they are laid out, so the one after the focused
  /// card covers whatever the growth pushed into the gap. Wide artwork grows
  /// by the same fraction of a much larger number, so a gap that suits a
  /// poster does not suit a banner.
  static double focusGap(double extent, {double minimum = 12.0}) =>
      minimum + (extent * (focusScale - 1) / 2);

  /// The widest decode a card of this shape ever holds, in physical pixels.
  ///
  /// Public so a prefetch of a card's image uses the same cap the card does.
  /// A prefetch capped differently lands under a different cache key and the
  /// card decodes the image a second time.
  static int decodeMaxWidthFor(double aspectRatio) =>
      aspectRatio > 1.2 ? 960 : 640;

  static const double _labelGap = 6;

  static TextStyle _labelBaseStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall ?? const TextStyle(fontSize: 12);

  static double _titleFontSize(TextStyle base) => (base.fontSize ?? 12) + 1.0;

  static double _lineHeight(TextScaler scaler, TextStyle style) =>
      (scaler.scale(style.fontSize ?? 12) * (style.height ?? 1.2)) + 2;

  /// How tall a titled card of [width] lays out, so a row can fit the cards it
  /// holds. Assumes a card that isn't a banner and takes its subtitle as a
  /// plain string.
  ///
  /// Focus growth isn't counted, since a titled card grows upward from the
  /// bottom of its artwork and its bottom edge stays put.
  static double layoutHeight(
    BuildContext context, {
    required double width,
    required double aspectRatio,
    bool hasSubtitle = false,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = _labelBaseStyle(context);
    var height = width / aspectRatio + _labelGap;
    height += _lineHeight(
      scaler,
      base.copyWith(fontSize: _titleFontSize(base)),
    );
    if (hasSubtitle) height += _lineHeight(scaler, base);
    return height;
  }

  final String? title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final String? imageUrl;
  final double width;
  final double aspectRatio;
  final VoidCallback? onTap;
  final VoidCallback? onPressStart;
  final VoidCallback? onPressEnd;
  final VoidCallback? onFocus;
  final VoidCallback? onFocusLost;
  final VoidCallback? onHoverStart;
  final VoidCallback? onHoverEnd;
  final VoidCallback? onLongPress;
  final bool isFavorite;
  final bool isPlayed;
  final int? unplayedCount;
  final double? playedPercentage;
  final WatchedIndicatorBehavior watchedBehavior;
  final String? itemType;
  final String? seerrMediaType;
  final int? seerrStatus;

  /// A Seerr title not here yet that can be asked for, tagged as such.
  final bool seerrRequestable;

  /// A title played from the IPTV provider rather than a file of the
  /// server's own, tagged IPTV so it never passes for one.
  final bool isProviderStream;

  /// A title the library lacks: its TMDB id, so the poster says "IPTV" when
  /// the provider has it instead of offering a request.
  final String? providerTmdbId;
  final bool providerSeries;
  final Color? focusColor;
  final bool cardFocusExpansion;
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;
  final bool? externalIsFocused;
  final bool autofocus;
  final bool suppressImageFocusBorder;
  final bool suppressFocusGlow;
  final Color? titleColor;
  final Color? subtitleColor;
  final bool isGenreFallback;

  /// Puts the title and subtitle on one line, which is what the very wide
  /// banner artwork has room for. The caller sets this rather than having the
  /// card guess from [aspectRatio].
  final bool isBanner;

  /// The item behind the subbed/dubbed pill. Set only for standalone items such as
  /// movies, which have no series to inherit a verdict from.
  final String? animeMarkerItemId;

  /// L'habit de VJOD : le cadre d'un film, le coffret d'une série, la coque
  /// d'un jeu, et leur couleur une fois choisis. Null : la carte ordinaire.
  final VjodTitleKind? kind;

  /// La coque du jeu, à la place de l'affiche ([VjodTitleKind.game]).
  final Widget? gameArt;

  /// L'échelle de la tablette sous la carte ; zéro sans tablette.
  final double plankScale;

  /// Du bas de l'affiche au titre, au-dessus d'une tablette.
  static double plankGap(double plankScale) => 24 * plankScale;

  /// Ce qu'une rangée posée sur une tablette prend en plus.
  static double plankRoom(double plankScale) =>
      plankScale == 0 ? 0 : plankGap(plankScale) - _labelGap;

  /// Le bord du cadre d'un film, autour de son affiche.
  static const frameInset = 5.0;

  /// Un titre habillé grandit comme dans son onglet.
  static const dressedFocusScale = 1.04;

  /// Extra widgets layered over the poster image (inside its clip), e.g.
  /// format badges. Position each with [Positioned].
  final List<Widget> imageOverlays;

  /// Set when an [imageOverlays] entry occupies the top-left corner so the
  /// favorite heart shifts down, like it does for the Seerr badge.
  final bool overlayOccupiesTopLeft;

  const MediaCard({
    super.key,
    this.title,
    this.subtitle,
    this.subtitleWidget,
    this.imageUrl,
    this.width = 150,
    this.aspectRatio = 2 / 3,
    this.onTap,
    this.onPressStart,
    this.onPressEnd,
    this.onFocus,
    this.onFocusLost,
    this.onHoverStart,
    this.onHoverEnd,
    this.onLongPress,
    this.isFavorite = false,
    this.isPlayed = false,
    this.unplayedCount,
    this.playedPercentage,
    this.watchedBehavior = WatchedIndicatorBehavior.always,
    this.itemType,
    this.seerrMediaType,
    this.seerrStatus,
    this.seerrRequestable = false,
    this.isProviderStream = false,
    this.providerTmdbId,
    this.providerSeries = false,
    this.focusColor,
    this.cardFocusExpansion = true,
    this.focusNode,
    this.onKeyEvent,
    this.externalIsFocused,
    this.autofocus = false,
    this.suppressImageFocusBorder = false,
    this.suppressFocusGlow = false,
    this.titleColor,
    this.subtitleColor,
    this.imageOverlays = const [],
    this.overlayOccupiesTopLeft = false,
    this.isGenreFallback = false,
    this.isBanner = false,
    this.animeMarkerItemId,
    this.kind,
    this.gameArt,
    this.plankScale = 0,
  });

  /// The genre name grows with the card, so it reads well both on a poster
  /// and on a focused thumbnail. Long names shrink to fit.
  static const _genreLabelRatio = 14 / 200;
  static const _genreLabelMinSize = 14.0;
  static const _genreLabelMaxSize = 24.0;

  /// The Seerr genre rows draw their own label and call this, so both come out
  /// the same size.
  static double genreLabelFontSize(double cardWidth) =>
      (cardWidth * _genreLabelRatio).clamp(
        _genreLabelMinSize,
        _genreLabelMaxSize,
      );

  /// Letter spacing grows with the text.
  static double genreLabelLetterSpacing(double fontSize) => fontSize * 0.18;

  static IconData iconForType(String? type) {
    switch (type) {
      case 'Folder':
      case 'CollectionFolder':
      case 'UserView':
        return Icons.folder_rounded;
      case 'Series':
        return Icons.tv;
      case 'Season':
        return Icons.format_list_numbered;
      case 'Movie':
        return Icons.movie;
      case 'Episode':
      case 'Video':
      case 'MusicVideo':
        return Icons.play_circle_outline;
      case 'Audio':
        return Icons.music_note;
      case 'MusicAlbum':
        return Icons.album;
      case 'MusicArtist':
      case 'Person':
        return Icons.person;
      case 'Photo':
        return Icons.photo;
      case 'PhotoAlbum':
        return Icons.photo_library;
      case 'BoxSet':
        return Icons.collections_bookmark;
      case 'Playlist':
        return Icons.playlist_play;
      case 'Book':
        return Icons.book;
      case 'AudioBook':
        return Icons.headphones;
      case 'BookSeries':
        return Icons.collections_bookmark;
      default:
        return Icons.movie;
    }
  }

  static double aspectRatioForType(String? type) {
    switch (type) {
      case 'Episode':
      case 'Program':
      case 'Recording':
      case 'Video':
      case 'MusicVideo':
        return 16 / 9;
      case 'MusicAlbum':
      case 'Audio':
      case 'MusicArtist':
      case 'Playlist':
      case 'Person':
        return 1;
      default:
        return 2 / 3;
    }
  }

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> with FocusStateMixin {
  final _selectKeyHandler = LongPressSelectKeyHandler();

  @override
  void initState() {
    super.initState();
    _addFocusListener();
  }

  @override
  void didUpdateWidget(covariant MediaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _removeFocusListener(oldWidget.focusNode);
      _addFocusListener();
    }
  }

  @override
  void dispose() {
    _removeFocusListener(widget.focusNode);
    _selectKeyHandler.dispose();
    super.dispose();
  }

  void _addFocusListener() {
    widget.focusNode?.addListener(_onFocusNodeChanged);
  }

  void _removeFocusListener(FocusNode? node) {
    node?.removeListener(_onFocusNodeChanged);
  }

  void _onFocusNodeChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Title and subtitle on one line, which is the shape banner artwork wants.
  /// A rich [MediaCard.subtitleWidget] can't be inlined here, so the caller
  /// renders it below instead, the same precedence the taller cards use.
  Widget _bannerLabel({
    required TextStyle titleStyle,
    required TextStyle subtitleStyle,
    required bool showMarquee,
  }) {
    const separator = '  •  ';
    final inlineSubtitle =
        widget.subtitleWidget == null &&
            widget.subtitle != null &&
            widget.subtitle!.isNotEmpty
        ? widget.subtitle
        : null;
    // Both branches share these spans so the subtitle keeps its own style
    // once the card is focused and the text starts scrolling.
    final spans = <InlineSpan>[
      TextSpan(text: widget.title!),
      if (inlineSubtitle != null) ...[
        TextSpan(text: separator, style: subtitleStyle),
        TextSpan(text: inlineSubtitle, style: subtitleStyle),
      ],
    ];
    return showMarquee
        ? MarqueeText(
            text: inlineSubtitle != null
                ? '${widget.title}$separator$inlineSubtitle'
                : widget.title!,
            style: titleStyle,
            spans: spans,
          )
        : Text.rich(
            TextSpan(style: titleStyle, children: spans),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
  }

  @override
  Widget build(BuildContext context) {
    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
    final baseTextStyle = MediaCard._labelBaseStyle(context);
    final subtitleColor =
        widget.subtitleColor ??
        (isNeon
            ? AppColorScheme.onSurface
            : Theme.of(context).colorScheme.onSurface.withAlpha(153));
    final titleStyle = baseTextStyle.copyWith(
      color:
          widget.titleColor ??
          (isNeon ? AppColorScheme.accent : AppColorScheme.onSurface),
      fontWeight: FontWeight.bold,
      fontSize: MediaCard._titleFontSize(baseTextStyle),
      shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
    );
    final externallyDriven = widget.externalIsFocused != null;
    final hasNodeFocus = widget.focusNode?.hasFocus ?? false;
    final effectiveFocused = externallyDriven
        ? (widget.externalIsFocused! || hovered)
        : (focused || hasNodeFocus);
    final kind = widget.kind;
    final labelGap = widget.plankScale > 0
        ? MediaCard.plankGap(widget.plankScale)
        : MediaCard._labelGap;
    final subtitleStyle = baseTextStyle.copyWith(
      color: kind != null && effectiveFocused ? kind.textColor : subtitleColor,
      shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
    );
    final textScaler = MediaQuery.textScalerOf(context);
    final titleLineHeight = MediaCard._lineHeight(textScaler, titleStyle);
    final subtitleLineHeight = MediaCard._lineHeight(textScaler, subtitleStyle);
    final showMarquee = hovered || effectiveFocused;
    final cardActive =
        widget.cardFocusExpansion &&
        (externallyDriven ? effectiveFocused : showFocusBorder);
    final inner = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => widget.onPressStart?.call(),
      onTapUp: (_) => widget.onPressEnd?.call(),
      onTapCancel: widget.onPressEnd,
      onTap: widget.onTap,
      onLongPressStart: (_) {
        widget.onPressEnd?.call();
        widget.onLongPress?.call();
      },
      onSecondaryTap: widget.onLongPress == null
          ? null
          : () => widget.onLongPress!(),
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, cardConstraints) {
            final cardWidth = cardConstraints.maxWidth.isFinite
                ? cardConstraints.maxWidth
                : (widget.width.isFinite ? widget.width : 150.0);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _withTvParallax(
                  active: cardActive,
                  child: AnimatedScale(
                    scale: !cardActive
                        ? 1.0
                        : kind != null
                        ? MediaCard.dressedFocusScale
                        : MediaCard.focusScale,
                    duration: navigationAnimationDuration,
                    curve: PlatformDetection.isAppleTV
                        ? Curves.easeOutCubic
                        : Curves.linear,
                    alignment: widget.title != null
                        ? Alignment.bottomCenter
                        : Alignment.center,
                    child: _CardImage(
                      imageUrl: widget.imageUrl,
                      title: widget.title,
                      aspectRatio: widget.aspectRatio,
                      isFavorite: widget.isFavorite,
                      isPlayed: widget.isPlayed,
                      unplayedCount: widget.unplayedCount,
                      playedPercentage: widget.playedPercentage,
                      watchedBehavior: widget.watchedBehavior,
                      focused: effectiveFocused,
                      hovered: hovered,
                      focusColor: widget.focusColor,
                      suppressFocusBorder: widget.suppressImageFocusBorder,
                      suppressFocusGlow: widget.suppressFocusGlow,
                      isCircular: widget.itemType == 'Person',
                      itemType: widget.itemType,
                      seerrMediaType: widget.seerrMediaType,
                      seerrStatus: widget.seerrStatus,
                      seerrRequestable: widget.seerrRequestable,
                      isProviderStream: widget.isProviderStream,
                      providerTmdbId: widget.providerTmdbId,
                      providerSeries: widget.providerSeries,
                      imageOverlays: widget.imageOverlays,
                      overlayOccupiesTopLeft: widget.overlayOccupiesTopLeft,
                      animeMarkerItemId: widget.animeMarkerItemId,
                      isGenreFallback: widget.isGenreFallback,
                      kind: kind,
                      gameArt: widget.gameArt,
                      plankScale: widget.plankScale,
                    ),
                  ),
                ),
                if (widget.isBanner) ...[
                  if (widget.title != null) ...[
                    const SizedBox(height: MediaCard._labelGap),
                    SizedBox(
                      height: titleLineHeight,
                      width: cardWidth,
                      child: _bannerLabel(
                        titleStyle: titleStyle,
                        subtitleStyle: subtitleStyle,
                        showMarquee: showMarquee,
                      ),
                    ),
                  ],
                  if (widget.subtitleWidget != null) ...[
                    SizedBox(height: widget.title != null ? 2 : 6),
                    widget.subtitleWidget!,
                  ],
                ] else ...[
                  if (widget.title != null) ...[
                    SizedBox(height: labelGap),
                    SizedBox(
                      height: titleLineHeight,
                      width: cardWidth,
                      child: showMarquee
                          ? MarqueeText(
                              text: widget.title!,
                              style: titleStyle,
                            )
                          : Text(
                              widget.title!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: titleStyle,
                            ),
                    ),
                  ],
                  if (widget.subtitleWidget != null) ...[
                    SizedBox(height: widget.title != null ? 2 : 6),
                    widget.subtitleWidget!,
                  ] else if (widget.subtitle != null &&
                      widget.subtitle!.isNotEmpty)
                    SizedBox(
                      height: subtitleLineHeight,
                      width: cardWidth,
                      child: showMarquee
                          ? MarqueeText(
                              text: widget.subtitle!,
                              style: subtitleStyle,
                            )
                          : Text(
                              widget.subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subtitleStyle,
                            ),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );

    final mouseRegion = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setHovered(true);
        widget.onHoverStart?.call();
      },
      onExit: (_) {
        setHovered(false);
        widget.onHoverEnd?.call();
      },
      child: externallyDriven
          ? inner
          : Focus(
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              onKeyEvent: (node, event) {
                if (widget.onLongPress != null) {
                  final handlerResult = _selectKeyHandler.handleKeyEvent(
                    event,
                    onTap: () => widget.onTap?.call(),
                    onLongPress: () => widget.onLongPress?.call(),
                  );
                  if (handlerResult != KeyEventResult.ignored) {
                    return handlerResult;
                  }
                } else if (event is KeyDownEvent &&
                    event.logicalKey.isSelectKey) {
                  widget.onTap?.call();
                  return KeyEventResult.handled;
                }
                return widget.onKeyEvent?.call(node, event) ??
                    KeyEventResult.ignored;
              },
              onFocusChange: (hasFocus) {
                setFocused(hasFocus);
                if (hasFocus) {
                  widget.onFocus?.call();
                } else {
                  widget.onFocusLost?.call();
                }
              },
              child: inner,
            ),
    );

    return SizedBox(width: widget.width, child: mouseRegion);
  }

  Widget _withTvParallax({required bool active, required Widget child}) {
    if (!PlatformDetection.isAppleTV) return child;
    return _TvFocusParallax(active: active, child: child);
  }
}

class _TvFocusParallax extends StatefulWidget {
  final bool active;
  final Widget child;

  const _TvFocusParallax({required this.active, required this.child});

  @override
  State<_TvFocusParallax> createState() => _TvFocusParallaxState();
}

class _TvFocusParallaxState extends State<_TvFocusParallax>
    with SingleTickerProviderStateMixin {
  static const double _maxAngle = 0.10;
  static const double _ease = 0.18;

  late final _ticker = createTicker(_onTick);
  final ValueNotifier<Offset> _tilt = ValueNotifier<Offset>(Offset.zero);
  Offset _target = Offset.zero;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _attach();
  }

  @override
  void didUpdateWidget(_TvFocusParallax oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _attach();
    } else if (!widget.active && oldWidget.active) {
      _detach();
    }
  }

  @override
  void dispose() {
    _detach();
    _ticker.dispose();
    _tilt.dispose();
    super.dispose();
  }

  void _attach() {
    if (_listening) return;
    _listening = true;
    TvRemoteController.instance.addRawListener(_onTouch);
  }

  void _detach() {
    if (_listening) {
      TvRemoteController.instance.removeRawListener(_onTouch);
      _listening = false;
    }
    _target = Offset.zero;
    _startTicker();
  }

  void _onTouch(TvRemoteTouchEvent event) {
    if (!widget.active) return;
    switch (event.phase) {
      case TvRemoteTouchPhase.started:
      case TvRemoteTouchPhase.move:
      case TvRemoteTouchPhase.loc:
        _target = Offset(event.x.clamp(-1.0, 1.0), event.y.clamp(-1.0, 1.0));
        _startTicker();
      case TvRemoteTouchPhase.ended:
      case TvRemoteTouchPhase.cancelled:
        _target = Offset.zero;
        _startTicker();
      case TvRemoteTouchPhase.clickStart:
      case TvRemoteTouchPhase.clickEnd:
        break;
    }
  }

  void _startTicker() {
    if (!_ticker.isActive) _ticker.start();
  }

  void _onTick(Duration _) {
    final next = Offset.lerp(_tilt.value, _target, _ease)!;
    if (_target == Offset.zero && next.distance < 0.002) {
      _tilt.value = Offset.zero;
      _ticker.stop();
      return;
    }
    _tilt.value = next;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Offset>(
      valueListenable: _tilt,
      child: widget.child,
      builder: (context, tilt, child) {
        if (tilt == Offset.zero) return child!;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateY(tilt.dx * _maxAngle)
            ..rotateX(-tilt.dy * _maxAngle),
          child: child,
        );
      },
    );
  }
}

class _CardImage extends StatelessWidget {
  final String? imageUrl;
  final String? title;
  final double aspectRatio;
  final bool isFavorite;
  final bool isPlayed;
  final int? unplayedCount;
  final double? playedPercentage;
  final WatchedIndicatorBehavior watchedBehavior;
  final bool focused;
  final bool hovered;
  final Color? focusColor;
  final bool suppressFocusBorder;
  final bool suppressFocusGlow;
  final bool isCircular;
  final String? itemType;
  final String? seerrMediaType;
  final int? seerrStatus;

  /// A Seerr title not here yet that can be asked for, tagged as such.
  final bool seerrRequestable;
  final bool isProviderStream;

  /// A title the library lacks: its TMDB id, so the poster says "IPTV" when
  /// the provider has it instead of offering a request.
  final String? providerTmdbId;
  final bool providerSeries;
  final List<Widget> imageOverlays;
  final bool overlayOccupiesTopLeft;
  final bool isGenreFallback;
  final String? animeMarkerItemId;
  final VjodTitleKind? kind;
  final Widget? gameArt;
  final double plankScale;

  const _CardImage({
    this.imageUrl,
    this.title,
    required this.aspectRatio,
    required this.isFavorite,
    required this.isPlayed,
    this.unplayedCount,
    this.playedPercentage,
    required this.watchedBehavior,
    required this.focused,
    this.hovered = false,
    this.focusColor,
    this.suppressFocusBorder = false,
    this.suppressFocusGlow = false,
    this.isCircular = false,
    this.itemType,
    this.seerrMediaType,
    this.seerrStatus,
    this.seerrRequestable = false,
    this.isProviderStream = false,
    this.providerTmdbId,
    this.providerSeries = false,
    this.imageOverlays = const [],
    this.overlayOccupiesTopLeft = false,
    this.isGenreFallback = false,
    this.animeMarkerItemId,
    this.kind,
    this.gameArt,
    this.plankScale = 0,
  });

  /// How far the focus ring sits outside the artwork. The ring is 3px thick
  /// and drawn inside its own box, so this also decides the gap between the
  /// two. Too small a gap and an antialiased poster corner bleeds over the
  /// ring, which reads as the image escaping its rounded container.
  static const _focusRingInset = 5.0;

  @override
  Widget build(BuildContext context) {
    final radius = isCircular ? 999.0 : 8.0;
    final lit = !suppressFocusBorder && (focused || hovered);
    // Seule une affiche debout s'habille ; une image large ne prend que la
    // lumière et la couleur de son contour.
    final dress = aspectRatio < 1 ? kind : null;
    final framed = dress == VjodTitleKind.film;
    // Le film a son filet doré, le jeu le liseré de sa coque.
    final showBorder = lit && (dress == null || dress == VjodTitleKind.series);
    final borderColor =
        (dress == null ? kind?.color : null) ??
        focusColor ??
        (GlassFocusHalo.appleStyleActive
            ? Colors.white
            : Theme.of(context).colorScheme.primary);
    final borders = ThemeRegistry.active.borders;
    final showGlow =
        showBorder && !suppressFocusGlow && borders.focusGlow.isNotEmpty;

    return AspectRatio(
      aspectRatio: aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          if (showGlow)
            Positioned(
              top: -_focusRingInset,
              bottom: -_focusRingInset,
              left: -_focusRingInset,
              right: -_focusRingInset,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: isCircular
                        ? AppRadius.circular(radius + _focusRingInset)
                        : borders.cardRadius +
                              AppRadius.circular(_focusRingInset),
                    boxShadow: borders.focusGlow,
                  ),
                ),
              ),
            ),
          // Des clés fixes : la lumière vient et part sans recharger l'image.
          // Une coque debout a la sienne, à sa taille.
          if (kind != null && lit && dress != VjodTitleKind.game)
            Positioned(
              key: const ValueKey('halo'),
              left: -VjodTitleHalo.reach,
              top: -VjodTitleHalo.reach,
              right: -VjodTitleHalo.reach,
              bottom: -VjodTitleHalo.reach,
              child: IgnorePointer(child: VjodTitleHalo(kind!)),
            ),
          if (dress == VjodTitleKind.series)
            const Positioned(
              key: ValueKey('tranches'),
              top: 0,
              right: -7,
              bottom: 0,
              child: VjodSpines(),
            ),
          if (framed)
            const Positioned.fill(
              key: ValueKey('cadre'),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  // Un bord, pas un fond : l'affiche le cacherait, et il
                  // serait dessiné pour rien.
                  border: Border.fromBorderSide(
                    BorderSide(color: Color(0xFF2A2A30), width: MediaCard.frameInset),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            key: const ValueKey('image'),
            left: framed ? MediaCard.frameInset : 0,
            top: framed ? MediaCard.frameInset : 0,
            right: framed ? MediaCard.frameInset : 0,
            bottom: framed ? MediaCard.frameInset : 0,
            child: ClipRRect(
              // Le liseré et la lumière d'une coque dépassent.
              clipBehavior: dress == VjodTitleKind.game ? Clip.none : Clip.antiAlias,
              borderRadius: isCircular
                  ? AppRadius.circular(radius)
                  : dress != null
                  ? BorderRadius.zero
                  : borders.cardRadius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (kind == VjodTitleKind.game && gameArt != null)
                    gameArt!
                  else
                    Container(
                    color: (itemType == 'Network' || itemType == 'Studio')
                        ? Theme.of(context).colorScheme.surfaceContainerHighest
                        : (imageUrl != null
                              ? Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest
                                    .withValues(alpha: 0.2)
                              : Colors.transparent),
                    padding: (itemType == 'Network' || itemType == 'Studio')
                        ? const EdgeInsets.all(8.0)
                        : EdgeInsets.zero,
                    child: imageUrl != null
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              BoundedNetworkImage(
                                imageUrl: imageUrl!,
                                tint: framed && !lit ? const Color(0x24000000) : null,
                                fit:
                                    (itemType == 'Network' ||
                                        itemType == 'Studio')
                                    ? BoxFit.contain
                                    : BoxFit.cover,
                                fadeInDuration: Duration.zero,
                                maxWidth: MediaCard.decodeMaxWidthFor(
                                  aspectRatio,
                                ),
                                errorBuilder: (_, _, _) => _PlaceholderIcon(
                                  itemType: itemType,
                                  title: title,
                                ),
                              ),
                              if (isGenreFallback) ...[
                                Container(
                                  color: Colors.black.withValues(alpha: 0.45),
                                ),
                                if (title != null && title!.isNotEmpty)
                                  LayoutBuilder(
                                    builder: (context, constraints) {
                                      final fontSize =
                                          MediaCard.genreLabelFontSize(
                                            constraints.maxWidth,
                                          );
                                      return Center(
                                        child: Padding(
                                          padding: const EdgeInsets.all(12.0),
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              title!.toUpperCase(),
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: fontSize,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing:
                                                    MediaCard.genreLabelLetterSpacing(
                                                      fontSize,
                                                    ),
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurface
                                                    .withValues(alpha: 0.9),
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ],
                          )
                        : _PlaceholderIcon(itemType: itemType, title: title),
                  ),
                    if (isFavorite ||
                      _showSeerrMediaTypeBadge ||
                      animeMarkerItemId != null)
                    Positioned(
                      top: overlayOccupiesTopLeft ? 32 : 6,
                      left: 6,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_showSeerrMediaTypeBadge) ...[
                            SeerrMediaTypeBadge(mediaType: seerrMediaType),
                            // Side by side the two tags cover each other on a
                            // narrow poster, so the status goes under the type.
                            if (_showSeerrStatusIndicator) ...[
                              const SizedBox(height: 4),
                              _statusTag(),
                            ],
                            if (animeMarkerItemId != null || isFavorite)
                              const SizedBox(height: 4),
                          ],
                          // The gap sits inside the pill rather than in a sibling
                          // box, because the pill draws nothing until an audio
                          // verdict resolves and an empty one must take no space.
                          if (animeMarkerItemId != null)
                            AnimeItemAudioBadge(
                              itemId: animeMarkerItemId!,
                              scale: 0.85,
                              padding: isFavorite
                                  ? const EdgeInsets.only(bottom: 4)
                                  : EdgeInsets.zero,
                            ),
                          if (isFavorite)
                            const MediaFavoriteBadge(size: 22),
                        ],
                      ),
                    ),
                  if (_showSeerrStatusIndicator && !_showSeerrMediaTypeBadge)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: _statusTag(),
                    )
                  else if (!_showSeerrStatusIndicator && _showWatchedIndicator)
                    Positioned(top: 6, right: 6, child: _buildWatchedIndicator()),
                  if (isProviderStream)
                    Positioned(
                      left: 6,
                      bottom: playedPercentage != null && playedPercentage! > 0
                          ? 16
                          : 6,
                      child: const ProviderStreamBadge(),
                    ),
                  if (playedPercentage != null && playedPercentage! > 0)
                    Positioned(
                      left: 6,
                      right: 6,
                      bottom: 6,
                      child: ClipRRect(
                        borderRadius: AppRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: playedPercentage! / 100,
                          minHeight: 6,
                          backgroundColor: AppColorScheme.scrim.withValues(
                            alpha: 0.54,
                          ),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            AppColorScheme.accent,
                          ),
                        ),
                      ),
                    ),
                  ...imageOverlays,
                ],
              ),
            ),
          ),
          if (framed && lit)
            const Positioned(
              key: ValueKey('filet'),
              left: MediaCard.frameInset,
              top: MediaCard.frameInset,
              right: MediaCard.frameInset,
              bottom: MediaCard.frameInset,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.fromBorderSide(BorderSide(color: Color(0xE0E8D2A8), width: 1.5)),
                  ),
                ),
              ),
            ),
          if (kind != null && lit && plankScale > 0)
            Positioned(
              key: const ValueKey('reglette'),
              left: 0,
              right: 0,
              bottom: -(VjodPlank.below + 3.5) * plankScale,
              height: 3.5 * plankScale,
              child: ColoredBox(color: Color.lerp(kind!.color, Colors.white, 0.18)!),
            ),
          if (showBorder)
            Positioned(
              top: -_focusRingInset,
              bottom: -_focusRingInset,
              left: -_focusRingInset,
              // Le coffret d'une série finit avec ses tranches.
              right: -_focusRingInset - (dress == VjodTitleKind.series ? VjodSpines.width : 0),
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: isCircular
                        ? AppRadius.circular(radius + _focusRingInset)
                        : borders.cardRadius +
                              AppRadius.circular(_focusRingInset),
                    border: Border.fromBorderSide(
                      borders.focusBorder.copyWith(
                        color: borderColor,
                        width: 3.0,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool get _showWatchedIndicator => showsWatchedIndicator(
    behavior: watchedBehavior,
    isPlayed: isPlayed,
    itemType: itemType,
    unplayedCount: unplayedCount,
  );

  bool get _showSeerrMediaTypeBadge {
    final type = seerrMediaType?.toLowerCase();
    return type == 'movie' || type == 'tv';
  }

  bool get _showSeerrStatusIndicator =>
      SeerrStatusTag.shows(seerrStatus, requestable: seerrRequestable);

  /// Seerr's tag, or "IPTV" when the provider has the title the library lacks.
  Widget _statusTag() {
    final seerr = SeerrStatusTag(status: seerrStatus, requestable: seerrRequestable);
    final tmdb = providerTmdbId;
    if (tmdb == null) return seerr;
    return ProviderCatalogListener(
      builder: (context) {
        final copy = providerCopyNow(series: providerSeries, tmdbId: tmdb);
        return copy == null ? seerr : ProviderIptvTag(copy: copy);
      },
    );
  }

  Widget _buildWatchedIndicator() {
    if (isPlayed) {
      return MediaWatchedBadge(size: 22);
    }
    if (unplayedCount != null && unplayedCount! > 0) {
      return MediaUnplayedBadge(count: unplayedCount!);
    }
    return const SizedBox.shrink();
  }
}

class _PlaceholderIcon extends StatelessWidget {
  final String? itemType;
  final String? title;

  const _PlaceholderIcon({this.itemType, this.title});

  @override
  Widget build(BuildContext context) {
    if (itemType != 'Person') {
      // VJOD 5.54 : une image de secours au style de VJOD (fond sombre, liseré
      // rouge, titre en Anton) pour les titres sans visuel, comme les
      // combats MMA dans « Reprendre ».
      final name = title?.trim() ?? '';
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF3A1214), Color(0xFF17171A), Color(0xFF0D0D0E)],
            stops: [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Container(width: 4, color: const Color(0xFFE5261F)),
            ),
            Positioned(
              right: 8,
              bottom: 6,
              child: Icon(
                MediaCard.iconForType(itemType),
                size: 22,
                color: Colors.white.withValues(alpha: 0.18),
              ),
            ),
            if (name.isNotEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        name.toUpperCase(),
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Anton',
                          fontSize: 22,
                          height: 1.05,
                          letterSpacing: 0.6,
                          color: Color(0xFFF2EBDD),
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              Center(
                child: Icon(
                  MediaCard.iconForType(itemType),
                  size: 32,
                  color: Colors.white.withValues(alpha: 0.3),
                ),
              ),
          ],
        ),
      );
    }

    return Center(
      child: Icon(
        MediaCard.iconForType(itemType),
        size: 32,
        color: AppColorScheme.onSurface.withValues(alpha: 0.38),
      ),
    );
  }
}

/// Marks a title played from the IPTV provider: streamed, not a file of the
/// server's own, so it can stop answering one day. Kept apart in shape and
/// colour from the green Available tick and the red request plus.
class ProviderStreamBadge extends StatelessWidget {
  const ProviderStreamBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xCC0E1117),
        borderRadius: AppRadius.circular(6),
        border: const Border.fromBorderSide(
          BorderSide(color: Color(0x66B48CFF), width: 1),
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cell_tower_rounded, size: 12, color: vjodIptvColor),
          SizedBox(width: 4),
          Text(
            'IPTV',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: Color(0xFFDDE8FF),
              letterSpacing: 0.3,
              decoration: TextDecoration.none,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}
