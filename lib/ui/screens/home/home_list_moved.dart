import 'package:flutter/widgets.dart';

/// Tells when Home's list is back at its top without having been scrolled.
///
/// A list whose window shrinks, or that changes from the desktop layout to
/// the phone one, can find itself at the top again: its scroll listeners are
/// not called, and Home went on hiding the banner as if the rows were still
/// in view. A black hole stayed at the top until the next scroll down.
class HomeListMoved extends StatelessWidget {
  const HomeListMoved({
    super.key,
    required this.lastKnownOffset,
    required this.onBackAtTop,
    required this.child,
  });

  /// Where the last scroll heard of left the list.
  final double Function() lastKnownOffset;
  final VoidCallback onBackAtTop;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          // The rows scroll sideways inside the list: not theirs.
          if (notification.metrics.axis == Axis.vertical &&
              notification.metrics.pixels <= 1.0 &&
              lastKnownOffset() > 1.0) {
            onBackAtTop();
          }
          return false;
        },
        child: child,
      );
}
