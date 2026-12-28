import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A part of a [VjodCardPage] that is a sliver: built as it comes near.
abstract class VjodSliverPart extends StatelessWidget {
  const VjodSliverPart({super.key});
}

/// Cards of one width, set in lines the way a [Wrap] does, for a
/// [VjodCardPage]: only the lines near the screen are built. A [Wrap] builds
/// every card, picture included, and the remote weighs them all at each press.
class VjodCardLines extends VjodSliverPart {
  /// What the lines have to fill.
  final double width;
  final double cardWidth;
  final double spacing;
  final double runSpacing;
  final int count;
  final Widget Function(int index) card;

  const VjodCardLines({
    super.key,
    required this.width,
    required this.cardWidth,
    required this.spacing,
    required this.runSpacing,
    required this.count,
    required this.card,
  });

  @override
  Widget build(BuildContext context) {
    final perLine = math.max(
      1,
      ((width + spacing) / (cardWidth + spacing)).floor(),
    );
    return SliverList.builder(
      itemCount: (count / perLine).ceil(),
      itemBuilder: (context, line) => Padding(
        padding: EdgeInsets.only(top: line == 0 ? 0 : runSpacing),
        child: Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          children: [
            for (
              var i = line * perLine;
              i < math.min((line + 1) * perLine, count);
              i++
            )
              card(i),
          ],
        ),
      ),
    );
  }
}

/// A page that scrolls through [parts]: a [VjodSliverPart] is built as it comes
/// near, any other widget from the start.
///
/// One line at a time for the remote: an arrow held down on a slow box is
/// repeated before the next line exists, and the focus would leave for the
/// next button below, a hundred titles further.
class VjodCardPage extends StatefulWidget {
  final ScrollController controller;

  /// Left and right of everything.
  final double margin;
  final List<Widget> parts;

  /// How far beyond the screen things are built (null: Flutter's own).
  final double? cacheExtent;

  const VjodCardPage({
    super.key,
    required this.controller,
    required this.margin,
    required this.parts,
    this.cacheExtent,
  });

  @override
  State<VjodCardPage> createState() => _VjodCardPageState();
}

class _VjodCardPageState extends State<VjodCardPage> {
  /// An arrow has moved the focus since the last frame.
  bool _moved = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        (event.logicalKey != LogicalKeyboardKey.arrowDown &&
            event.logicalKey != LogicalKeyboardKey.arrowUp)) {
      return KeyEventResult.ignored;
    }
    if (_moved) return KeyEventResult.handled;
    _moved = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _moved = false)
      ..scheduleFrame();
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: CustomScrollView(
      controller: widget.controller,
      scrollCacheExtent: switch (widget.cacheExtent) {
        final extent? => ScrollCacheExtent.pixels(extent),
        null => null,
      },
      slivers: [
        for (final part in widget.parts)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: widget.margin),
            sliver: part is VjodSliverPart
                ? part
                // Sous des rangées pas encore construites, Flutter pose ce
                // bouton juste au bas de l'écran : Bas y sautait, par-dessus
                // toutes les affiches qui restent.
                : SliverLayoutBuilder(
                    builder: (context, constraints) => SliverToBoxAdapter(
                      child: ExcludeFocus(
                        excluding: constraints.remainingCacheExtent <= 0,
                        child: part,
                      ),
                    ),
                  ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 40)),
      ],
    ),
  );
}
