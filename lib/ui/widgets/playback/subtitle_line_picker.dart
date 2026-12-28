// Caler des sous-titres d'un coup : la liste des répliques s'ouvre à côté de
// l'image, la lecture continue, et on appuie sur une réplique au moment où on
// l'entend. Le décalage s'en déduit, qu'il soit d'une demi-seconde ou d'une
// minute.
import 'package:flutter/material.dart';

import '../../../data/services/vjod/iptv_subtitles.dart';
import '../overlay_sheet.dart';
import '../track_selector_dialog.dart';

/// Les répliques d'un sous-titre et où en est la lecture.
class SubtitleLineSource {
  /// Null : ce sous-titre ne donne pas ses répliques.
  final Future<SubtitleCues?> Function() load;
  final Duration Function() position;

  /// Faux quand la lecture est passée à autre chose : ces répliques ne valent
  /// plus rien.
  final bool Function()? stillPlaying;
  const SubtitleLineSource({required this.load, required this.position, this.stillPlaying});
}

/// Le décalage, en secondes, qui met [cue] à [heard]. Au dixième près.
double delayForLine(SubtitleCue cue, Duration heard) =>
    ((heard - cue.start).inMilliseconds / 100).roundToDouble() / 10;

/// Le nouveau décalage, ou null si on referme sans choisir.
Future<double?> pickSubtitleLine(
  BuildContext context, {
  required SubtitleCues cues,
  required Duration Function() position,
  required double delay,
  bool useRootNavigator = true,
}) => showFocusRestoringDialog<double>(
  context: context,
  useRootNavigator: useRootNavigator,
  barrierColor: Colors.transparent,
  builder: (context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 700;
    return Dialog(
      alignment: wide ? Alignment.centerRight : Alignment.bottomCenter,
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: Colors.transparent,
      child: playerDialogPanel(
        constraints: BoxConstraints(maxWidth: wide ? 420 : 560, maxHeight: size.height * (wide ? 0.9 : 0.55)),
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: _Lines(cues: cues, position: position, delay: delay),
      ),
    );
  },
);

class _Lines extends StatefulWidget {
  final SubtitleCues cues;
  final Duration Function() position;
  final double delay;
  const _Lines({required this.cues, required this.position, required this.delay});

  @override
  State<_Lines> createState() => _LinesState();
}

class _LinesState extends State<_Lines> {
  static const _height = 60.0;
  late final int _now;
  late final ScrollController _scroll;

  @override
  void initState() {
    super.initState();
    _now = widget.cues.indexAt(widget.position() - Duration(milliseconds: (widget.delay * 1000).round()));
    _scroll = ScrollController(initialScrollOffset: (_now - 1).clamp(0, widget.cues.all.length) * _height);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  static final _tags = RegExp(r'<[^>]*>|\{[^}]*\}');

  static String _time(Duration d) =>
      '${d.inHours}:${'${d.inMinutes % 60}'.padLeft(2, '0')}:${'${d.inSeconds % 60}'.padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(
          'Appuie sur une réplique au moment où tu l\'entends',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      Flexible(
        child: Material(
          type: MaterialType.transparency,
          child: ListView.builder(
            controller: _scroll,
            itemExtent: _height,
            itemCount: widget.cues.all.length,
            itemBuilder: (context, i) {
              final cue = widget.cues.all[i];
              return InkWell(
                autofocus: i == _now,
                focusColor: Colors.white24,
                onTap: () => Navigator.of(context).pop(delayForLine(cue, widget.position())),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Text(_time(cue.start), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          cue.text.replaceAll(_tags, '').replaceAll('\n', ' '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ],
  );
}
