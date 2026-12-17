import 'package:flutter/material.dart';

import '../../../util/vjod_reminders.dart';

/// VJOD 5.54 : le rappel du 10 sur la TV et le web, en grand : l'image de Pop
/// qui frappe à la porte du serveur, et un seul bouton (focalisé d'office pour
/// la télécommande).
class VjodContributionCard extends StatelessWidget {
  const VjodContributionCard({super.key});

  static const asset = 'assets/images/vjod_rappel_serveur.jpg';

  static Future<void> show(BuildContext context) => showDialog<void>(
        context: context,
        barrierColor: Colors.black87,
        builder: (_) => const VjodContributionCard(),
      );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final side = (size.shortestSide * 0.78).clamp(240.0, 560.0);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: side,
            height: side,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFF141414), width: 5),
              boxShadow: const [BoxShadow(color: Color(0xFF141414), offset: Offset(7, 7))],
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              asset,
              fit: BoxFit.cover,
              semanticLabel: '$contributionTitle $contributionBody',
              errorBuilder: (_, __, ___) => Container(
                color: const Color(0xFFE5261F),
                padding: const EdgeInsets.all(20),
                alignment: Alignment.center,
                child: Text('$contributionTitle\n\n$contributionBody',
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18)),
              ),
            ),
          ),
          const SizedBox(height: 18),
          FilledButton(
            autofocus: true,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF2A93B),
              foregroundColor: const Color(0xFF141414),
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(30),
                side: const BorderSide(color: Color(0xFF141414), width: 3),
              ),
              textStyle: const TextStyle(fontFamily: 'Anton', fontSize: 20, letterSpacing: 0.5),
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('MERCI, C’EST NOTÉ 💜'),
          ),
        ],
      ),
    );
  }
}
