import 'dart:io';

import 'package:flutter/material.dart';

import '../../../data/services/games/local_game_thumbnails.dart';
import '../../../util/game_library.dart';

/// Box art for a game stored on the device, fetched from libretro through
/// [LocalGameThumbnails]. Shows a placeholder (gamepad icon and system name)
/// while it loads and when libretro has no art for the game.
class LocalGameCover extends StatefulWidget {
  const LocalGameCover({
    super.key,
    required this.system,
    required this.title,
    required this.fileName,
    this.width,
    this.height,
    this.canonicalName,
    this.localImagePath,
    this.thumbnails,
  });

  /// System key, as in [libretroThumbnailSystems].
  final String system;

  /// Display title, tried when the file name finds nothing.
  final String title;

  /// ROM file name, with or without its extension. Tried first: ROM sets use
  /// the same No-Intro names as libretro.
  final String fileName;

  final double? width;
  final double? height;

  /// Exact No-Intro/Redump name when known (e.g. from a CRC match), tried
  /// before anything derived from [fileName].
  final String? canonicalName;

  /// Art the user already has on the device (e.g. from a gamelist.xml).
  /// When set it is shown as is and libretro is never asked.
  final String? localImagePath;

  /// Defaults to [LocalGameThumbnails.instance]. Tests pass their own.
  final LocalGameThumbnails? thumbnails;

  @override
  State<LocalGameCover> createState() => _LocalGameCoverState();
}

class _LocalGameCoverState extends State<LocalGameCover> {
  File? _file;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LocalGameCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.system != widget.system ||
        oldWidget.fileName != widget.fileName ||
        oldWidget.title != widget.title ||
        oldWidget.canonicalName != widget.canonicalName ||
        oldWidget.localImagePath != widget.localImagePath) {
      _file = null;
      _load();
    }
  }

  bool get _hasLocalImage => (widget.localImagePath ?? '').trim().isNotEmpty;

  Future<void> _load() async {
    final request = ++_request;
    if (_hasLocalImage) return;
    final service = widget.thumbnails ?? LocalGameThumbnails.instance;
    final names = <String>[
      if (widget.fileName.trim().isNotEmpty) widget.fileName,
      if (widget.title.trim().isNotEmpty &&
          widget.title.trim() != stripRomExtension(widget.fileName))
        widget.title,
    ];
    if (names.isEmpty) names.add('');
    File? found;
    for (var i = 0; i < names.length; i++) {
      // The canonical name rides along with the first lookup only, so the
      // title fallback does not ask for it a second time.
      found = await service.thumbnailFor(
        widget.system,
        names[i],
        canonicalName: i == 0 ? widget.canonicalName : null,
      );
      if (found != null || !mounted || request != _request) break;
    }
    if (!mounted || request != _request || found == null) return;
    setState(() => _file = found);
  }

  @override
  Widget build(BuildContext context) {
    final file = _hasLocalImage ? File(widget.localImagePath!.trim()) : _file;
    final placeholder = _LocalGameCoverPlaceholder(
      system: widget.system,
      seed: widget.fileName.isNotEmpty ? widget.fileName : widget.title,
    );
    if (file == null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: placeholder,
      );
    }
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final logicalWidth = widget.width ?? 160;
    // Box art comes in at up to 1000+ px wide; decode at the size shown.
    final cacheWidth = (logicalWidth * dpr).clamp(64, 600).round();
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Image.file(
        file,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}

class _LocalGameCoverPlaceholder extends StatelessWidget {
  const _LocalGameCoverPlaceholder({required this.system, required this.seed});

  final String system;
  final String seed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: gameFallbackColor(seed)),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(6),
          // La fenêtre d'une coque peut être toute petite.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(gameLibraryIcon, color: Colors.white70, size: 28),
                  const SizedBox(height: 4),
                  Text(
                    localGameSystemLabel(system),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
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
}
