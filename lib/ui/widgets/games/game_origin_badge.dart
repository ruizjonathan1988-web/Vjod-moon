import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/games/local_games.dart';
import '../../../util/platform_detection.dart';

/// Text shown on the badge for [origin].
String gameOriginLabel(GameOrigin origin) => switch (origin) {
  GameOrigin.server => 'Serveur',
  GameOrigin.device => 'Appareil',
};

/// Small corner badge telling where a game comes from: « Serveur » (played
/// from the Moonbase plugin, saves kept on the server) or « Appareil » (a
/// file on this device, starts without any download).
///
/// Same shape as the IPTV badge on media cards (dark pill, thin coloured
/// border, icon then text), a little larger on a TV so it reads from the
/// couch.
class GameOriginBadge extends StatelessWidget {
  const GameOriginBadge({super.key, required this.origin, this.large});

  final GameOrigin origin;

  /// Bigger text and icon. Defaults to true on a TV.
  final bool? large;

  @override
  Widget build(BuildContext context) {
    final big = large ?? PlatformDetection.isTV;
    final (icon, border, iconColor) = switch (origin) {
      GameOrigin.server => (
        Icons.dns_rounded,
        const Color(0x6687B5FF),
        const Color(0xFF9CC2FF),
      ),
      GameOrigin.device => (
        Icons.sd_storage_rounded,
        const Color(0x667FE0B0),
        const Color(0xFFA9F0CC),
      ),
    };
    final fontSize = big ? 13.0 : 10.0;
    final label = gameOriginLabel(origin);
    return Semantics(
      label: label,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: big ? 8 : 6,
          vertical: big ? 4 : 3,
        ),
        decoration: BoxDecoration(
          color: const Color(0xCC0E1117),
          borderRadius: AppRadius.circular(6),
          border: Border.fromBorderSide(BorderSide(color: border, width: 1)),
        ),
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: big ? 15 : 12, color: iconColor),
              SizedBox(width: big ? 5 : 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFDDE8FF),
                  letterSpacing: 0.3,
                  decoration: TextDecoration.none,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
