import 'package:flutter/material.dart';

import '../../../util/vjod_reminders.dart';

/// VJOD 5.54 : le rappel du 10 en grand : l'image de Pop qui frappe à la
/// porte du serveur. VJOD 5.55 : deux boutons. « Plus tard » (focalisé
/// d'office, pour ne pas valider par mégarde à la télécommande) la fait
/// revenir à la prochaine ouverture ; « C'est fait » l'arrête pour le mois.
class VjodContributionCard extends StatelessWidget {
  const VjodContributionCard({super.key});

  static const asset = 'assets/images/vjod_rappel_serveur.webp';

  /// Rend `true` si la personne a appuyé sur « C'est fait ».
  static Future<bool> show(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        barrierColor: Colors.black87,
        builder: (_) => const VjodContributionCard(),
      ) ??
      false;

  static ButtonStyle _style(Color bg) => FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: const Color(0xFF141414),
        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: const BorderSide(color: Color(0xFF141414), width: 3),
        ),
        textStyle: const TextStyle(fontFamily: 'Anton', fontSize: 20, letterSpacing: 0.5),
      );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // VJOD 5.55 : la bannière animée de Jon (16:9).
    final width = (size.width * 0.9).clamp(280.0, 720.0).toDouble();
    final height = width * 9 / 16;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: width,
            height: height,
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
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 10,
            children: [
              FilledButton(
                autofocus: true,
                style: _style(const Color(0xFFF4F1EA)),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('PLUS TARD'),
              ),
              FilledButton(
                style: _style(const Color(0xFFF2A93B)),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('C’EST FAIT 💜'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
