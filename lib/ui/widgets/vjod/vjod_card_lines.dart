import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Cards of one width, set in lines the way a [Wrap] does, for a
/// [VjodCardPage]: only the lines near the screen are built. A [Wrap] builds
/// every card, picture included, and the remote weighs them all at each press.
class VjodCardLines extends StatelessWidget {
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

/// A page that scrolls through [parts]: [VjodCardLines] are built as they come
/// near, any other widget from the start.
class VjodCardPage extends StatelessWidget {
  final ScrollController controller;

  /// Left and right of everything.
  final double margin;
  final List<Widget> parts;

  const VjodCardPage({
    super.key,
    required this.controller,
    required this.margin,
    required this.parts,
  });

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: controller,
    slivers: [
      for (final part in parts)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: margin),
          sliver: part is VjodCardLines
              ? part
              : SliverToBoxAdapter(child: part),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 40)),
    ],
  );
}
