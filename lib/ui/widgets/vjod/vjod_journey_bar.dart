import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/seerr/my_requests.dart';
import 'vjod_widgets.dart';

/// Le chemin d'une demande : une seule barre, à la couleur de l'état, et de
/// petits traits là où une étape finit (demandé, validé, téléchargé).
class VjodJourneyBar extends StatelessWidget {
  final MyRequestState state;

  /// La part téléchargée, de 0 à 1.
  final double? progress;
  final bool stalled;
  final double scale;

  const VjodJourneyBar({
    super.key,
    required this.state,
    this.progress,
    this.stalled = false,
    this.scale = 1,
  });

  /// Où finissent les étapes.
  static const steps = [0.2, 0.4, 0.8];

  static const _approved = Color(0xFF6FA3F5);

  static Color colorOf(MyRequestState state, {bool stalled = false}) =>
      switch (state) {
        MyRequestState.ready => AppColorScheme.statusAvailable,
        MyRequestState.downloading when stalled => AppColorScheme.statusError,
        MyRequestState.downloading => AppColorScheme.statusDownloading,
        MyRequestState.approved => _approved,
        MyRequestState.pending => AppColorScheme.statusPending,
        MyRequestState.failed ||
        MyRequestState.declined => AppColorScheme.statusError,
      };

  /// Jusqu'où la barre est pleine, de 0 à 1.
  static double filled(MyRequestState state, double? progress) =>
      switch (state) {
        MyRequestState.ready => 1,
        MyRequestState.downloading =>
          steps[1] + (steps[2] - steps[1]) * (progress ?? 0).clamp(0.0, 1.0),
        MyRequestState.approved => steps[1],
        MyRequestState.pending ||
        MyRequestState.failed ||
        MyRequestState.declined => steps[0],
      };

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 16 * scale,
    width: double.infinity,
    child: CustomPaint(
      painter: _JourneyPainter(
        filled: filled(state, progress),
        color: colorOf(state, stalled: stalled),
        ink: vjodInk,
        scale: scale,
      ),
    ),
  );
}

class _JourneyPainter extends CustomPainter {
  final double filled;
  final Color color;
  final Color ink;
  final double scale;
  const _JourneyPainter({
    required this.filled,
    required this.color,
    required this.ink,
    required this.scale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final thick = size.height / 2;
    final top = size.height / 4;
    final round = Radius.circular(thick / 2);
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, top, size.width, thick), round),
        Paint()..color = ink.withValues(alpha: 0.14),
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, top, size.width * filled, thick),
          round,
        ),
        Paint()..color = color,
      );
    final tick = Paint()..color = ink.withValues(alpha: 0.7);
    for (final step in VjodJourneyBar.steps) {
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(size.width * step, size.height / 2),
          width: 2 * scale,
          height: size.height,
        ),
        tick,
      );
    }
  }

  @override
  bool shouldRepaint(_JourneyPainter old) =>
      old.filled != filled ||
      old.color != color ||
      old.ink != ink ||
      old.scale != scale;
}
