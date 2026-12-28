import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

/// How a home row is drawn while the info overlay or full-screen rows are
/// active: hidden, faded, shifted up, or clipped where it passes behind the
/// overlay.
///
/// The row builder used to return a different widget tree for each of these
/// cases, a bare child for one, an Opacity for another, a Visibility for a
/// third, so as focus moved and a row changed case its element tree was torn
/// down and built again. Now every row is wrapped the same way and only the
/// values change.
@immutable
class HomeRowShift {
  const HomeRowShift({
    this.hidden = false,
    this.ignorePointer = false,
    this.opacity = 1.0,
    this.shift = 0.0,
    this.clipTop = 0.0,
  });

  static const none = HomeRowShift();

  /// Laid out but neither painted nor ticking. Its elements and images stay.
  final bool hidden;
  final bool ignorePointer;
  final double opacity;

  /// Points to move the row up by.
  final double shift;

  /// Points of the row's top to clip away, for the classic overlay.
  final double clipTop;

  bool get needsClip => clipTop > 0 || shift > 0;

  @override
  bool operator ==(Object other) =>
      other is HomeRowShift &&
      other.hidden == hidden &&
      other.ignorePointer == ignorePointer &&
      other.opacity == opacity &&
      other.shift == shift &&
      other.clipTop == clipTop;

  @override
  int get hashCode =>
      Object.hash(hidden, ignorePointer, opacity, shift, clipTop);
}

/// How far into the overlay band a row has travelled, from 0 at the edge to
/// 1 once it is fully behind.
double _overlayProgress(double rowViewportTop, double overlayBottom) {
  const transitionRange = 40.0;
  return ((overlayBottom + 20 - rowViewportTop) / transitionRange).clamp(
    0.0,
    1.0,
  );
}

/// How far a row slides up as the overlay reaches it.
double homeRowOverlayShift({
  required double rowViewportTop,
  required double rowExtent,
  required double overlayBottom,
}) {
  if (rowViewportTop >= overlayBottom + 20) return 0;
  final fullShift = (rowViewportTop + rowExtent + 10).clamp(
    0.0,
    double.infinity,
  );
  final progress = _overlayProgress(rowViewportTop, overlayBottom);
  return Curves.easeIn.transform(progress) * fullShift * 1.5;
}

/// The treatment for one row. [classicClipTop] is only read in classic mode.
HomeRowShift homeRowShiftFor({
  required bool overlayActive,
  required bool fullScreenV2,
  required bool classicMode,
  required bool isFocusedRow,
  required int rowDistance,
  required double rowViewportTop,
  required double rowExtent,
  required double viewportHeight,
  required double overlayBottom,
  required double classicClipTop,
}) {
  if (!overlayActive && !fullScreenV2) return HomeRowShift.none;

  if (classicMode) {
    if (classicClipTop <= 0.0) return HomeRowShift.none;
    return HomeRowShift(clipTop: classicClipTop);
  }

  final rowViewportBottom = rowViewportTop + rowExtent;
  final isVisibleOnScreen =
      rowViewportBottom > 0 && rowViewportTop < viewportHeight;
  final isUnderOverlay = rowViewportBottom <= overlayBottom + 8;

  if (isFocusedRow) return HomeRowShift.none;

  // Neighbours stay in the tree, invisible, so focus can move to them.
  if (rowDistance == 1) {
    return const HomeRowShift(ignorePointer: true, opacity: 0.0);
  }

  // Far rows off screen stop painting and ticking but keep their elements,
  // and with them their decoded posters, so scrolling back doesn't start
  // from placeholders.
  if (rowDistance > 1 && !isVisibleOnScreen) {
    return const HomeRowShift(ignorePointer: true, opacity: 0.0, hidden: true);
  }

  if (isUnderOverlay) {
    return const HomeRowShift(ignorePointer: true, opacity: 0.0);
  }

  final shift = homeRowOverlayShift(
    rowViewportTop: rowViewportTop,
    rowExtent: rowExtent,
    overlayBottom: overlayBottom,
  );
  if (shift <= 0) return HomeRowShift.none;

  final progress = _overlayProgress(rowViewportTop, overlayBottom);
  final opacity = (1.0 - (progress * 1.4)).clamp(0.0, 1.0);
  return HomeRowShift(shift: shift, opacity: opacity);
}

/// Where the row in use stands once Home's rows went from [before] to
/// [after], [inUse] being its place until now.
///
/// It follows its row, whatever lands or leaves above it. Except when the
/// viewer just [opened] « Plus d'idées »: that row moves to the very end, and
/// what it brings takes its place. That is what was asked for, so the place
/// is kept rather than the row.
int? homeRowInUse({
  required List<String> before,
  required List<String> after,
  required int? inUse,
  bool opened = false,
}) {
  if (inUse == null || inUse < 0 || inUse >= before.length) return null;
  if (opened) return inUse < after.length ? inUse : null;
  final index = after.indexOf(before[inUse]);
  return index < 0 ? null : index;
}

/// Where the list scrolls to when rows landing or leaving above the one in
/// use moved it by [moved] points, so it stays put on screen.
///
/// Null leaves the view alone: nothing moved, or the list is still at its
/// very top, where rows are meant to land, and the row (its bottom at
/// [rowBottom]) is still on screen. A mouse has no focus to lose, so without
/// a [remote] the top always stays the top.
double? homeOffsetKeepingRow({
  required double offset,
  required double moved,
  required double rowBottom,
  required double viewportHeight,
  required bool remote,
}) {
  if (moved.abs() <= 1.0) return null;
  if (offset <= 1.0 && (!remote || rowBottom <= viewportHeight)) return null;
  final target = offset + moved;
  return target < 0.0 ? 0.0 : target;
}

/// Whether the rows leave the pinned info band an empty room above them.
///
/// Under VJOD's banner that room was a hole in the middle of Home, as the
/// banner ends well above the foot of a tall window. The band is drawn over
/// the foot of the banner instead. With a [remote] the banner fills the
/// screen: the hole is never seen, and the room keeps the first row clear of
/// the banner. So does a banner too short to hold the band: it could never
/// come back from under it.
bool homeKeepsInfoRoom({
  required bool underVjodBar,
  required bool remote,
  required double barHeight,
  required double bandBottom,
  required double transition,
}) => !underVjodBar || remote || barHeight <= bandBottom + transition;

/// Scrolled up past this, the info band makes way for the banner again.
///
/// Without room of its own, the band already shows once the first row is
/// right under it, before the banner has left the screen.
double homeInfoCollapseOffset({
  required double barHeight,
  required double bandBottom,
  required bool keepsRoom,
  required double transition,
}) => (barHeight - (keepsRoom ? 0.0 : bandBottom) - transition / 2).clamp(
  0.0,
  double.infinity,
);

/// The place a row takes in the list: the [estimated] one, unless its header
/// and what it holds need more. Too short, the row ran over the next one.
double homeRowExtentFor({
  required double estimated,
  required double needed,
}) => math.max(estimated, needed);

/// The air above a row, [wanted] at most: never what its content [needed].
double homeRowTopAir({
  required double wanted,
  required double extent,
  required double needed,
}) => math.max(0.0, math.min(wanted, extent - needed));

/// The air on each side of the row in use, [wanted] at most: the row's place
/// does not grow with it, so it only takes what [topAir] and the content leave.
double homeRowFocusAir({
  required double wanted,
  required double extent,
  required double topAir,
  required double needed,
}) => math.max(0.0, math.min(wanted, (extent - topAir - needed) / 2));
