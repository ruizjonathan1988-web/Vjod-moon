import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../playback/second_screen/second_screen.dart';

/// Ce que dit la fenêtre selon les téléphones branchés.
String secondScreenPhonesText(int phones) => switch (phones) {
  0 => 'Même Wi-Fi que cet appareil. Rien à installer.',
  1 => '1 téléphone suit la lecture',
  _ => '$phones téléphones suivent la lecture',
};

/// Le QR code du 2e écran, par-dessus la lecture. Retour ou OK la ferme ; le
/// téléphone, lui, reste branché.
Future<void> showSecondScreenDialog(BuildContext context) {
  final screen = SecondScreen.instance;
  unawaited(screen.open());
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (ctx) => SecondScreenDialog(screen: screen),
  );
}

class SecondScreenDialog extends StatelessWidget {
  const SecondScreenDialog({super.key, required this.screen});

  final SecondScreen screen;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xF2121215),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ListenableBuilder(
            listenable: screen,
            builder: (context, _) {
              final link = screen.link;
              final error = screen.error;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Le téléphone en 2e écran',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFFEDEBE6), fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    error ?? 'Scanne avec ton téléphone : les acteurs du film ou les stats du match s’affichent dessus.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                  if (error == null) ...[
                    const SizedBox(height: 14),
                    if (link == null)
                      const SizedBox(height: 180, child: Center(child: CircularProgressIndicator()))
                    else
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: QrImageView(data: link, version: QrVersions.auto, size: 180, backgroundColor: Colors.white),
                      ),
                    const SizedBox(height: 12),
                    Text(
                      secondScreenPhonesText(screen.phones),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: screen.phones > 0 ? const Color(0xFFF2A93B) : Colors.white54,
                        fontSize: 14,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      if (screen.phones > 0)
                        TextButton(
                          onPressed: () {
                            unawaited(screen.close());
                            Navigator.of(context).pop();
                          },
                          child: const Text('Arrêter'),
                        ),
                      TextButton(
                        autofocus: true,
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Fermer'),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
