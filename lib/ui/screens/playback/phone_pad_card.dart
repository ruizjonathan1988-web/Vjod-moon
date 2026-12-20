import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Couleurs des joueurs, les mêmes que sur la page manette du téléphone.
const phonePadPlayerColors = [
  Color(0xFFFF5A5F),
  Color(0xFF3D9BFF),
  Color(0xFF2FD07A),
  Color(0xFFFFC83D),
];

/// Texte de la carte selon les téléphones présents ([ports] : 0 = joueur 1).
String phonePadCardTitle(List<int> ports) => ports.isEmpty
    ? 'Scanne avec un téléphone pour jouer'
    : ports.length == 1
    ? '1 téléphone connecté'
    : '${ports.length} téléphones connectés';

/// L'adresse de la box, sans le code secret : à taper dans le navigateur
/// pour vérifier que le téléphone la joint (il affiche alors « Scanne le QR
/// code »).
String phonePadCardAddress(String link) {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.host.isEmpty) return '';
  return 'Adresse : ${uri.host}:${uri.port}';
}

/// La carte « Tout le monde joue » : QR code à scanner et joueurs présents.
class PhonePadCard extends StatelessWidget {
  const PhonePadCard({
    super.key,
    required this.link,
    required this.ports,
    this.error,
    this.visited = false,
  });

  /// Lien de la page manette (null tant qu'il n'est pas prêt).
  final String? link;

  /// Un téléphone a déjà reçu la page.
  final bool visited;
  final List<int> ports;

  /// Message à la place du QR code (pas de Wi-Fi…).
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 260,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Tout le monde joue',
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (error != null)
            Text(
              error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            )
          else if (link != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: QrImageView(
                data: link!,
                version: QrVersions.auto,
                size: 190,
                backgroundColor: Colors.white,
              ),
            )
          else
            const SizedBox(
              height: 190,
              child: Center(child: CircularProgressIndicator()),
            ),
          const SizedBox(height: 10),
          if (link != null && error == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                phonePadCardAddress(link!),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          const SizedBox(height: 4),
          Text(
            ports.isEmpty && visited
                ? 'Page ouverte sur un téléphone, il se branche…'
                : phonePadCardTitle(ports),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          if (ports.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                for (final port in ports)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: phonePadPlayerColors[port % 4],
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Joueur ${port + 1}',
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (link != null && error == null) ...[
            const SizedBox(height: 8),
            const Text(
              'Même Wi-Fi que cet appareil. Rien à installer.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
