import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../playback/game_netplay.dart';

/// Le bouton « Jouer à deux en ligne » des fiches de jeu.
class NetplayButton extends StatelessWidget {
  const NetplayButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  static const label = 'Jouer à deux en ligne';

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.people_alt_outlined),
    label: const Text(label),
  );
}

/// Le dernier code tapé, pour ne pas le retaper la fois suivante.
const String netplayLastAddressKey = 'vjod_netplay_derniere_adresse';

/// Demande « créer » ou « rejoindre ». null si on renonce.
Future<NetplaySetup?> showNetplaySheet(BuildContext context) async {
  String last = '';
  try {
    final prefs = await SharedPreferences.getInstance();
    last = prefs.getString(netplayLastAddressKey) ?? '';
  } catch (_) {
    // Sans préférences, le champ est simplement vide.
  }
  if (!context.mounted) return null;
  final setup = await showModalBottomSheet<NetplaySetup>(
    context: context,
    isScrollControlled: true,
    builder: (context) => NetplaySheet(initialAddress: last),
  );
  if (setup != null && !setup.isHost) {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(netplayLastAddressKey, setup.address!);
    } catch (_) {
      // Pas grave : il faudra le retaper.
    }
  }
  return setup;
}

class NetplaySheet extends StatefulWidget {
  const NetplaySheet({super.key, this.initialAddress = ''});

  final String initialAddress;

  @override
  State<NetplaySheet> createState() => _NetplaySheetState();
}

class _NetplaySheetState extends State<NetplaySheet> {
  late final TextEditingController _address = TextEditingController(
    text: widget.initialAddress,
  );
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _join() {
    final parsed = parseNetplayAddress(_address.text);
    if (parsed == null) {
      setState(() => _error = 'Code illisible. Exemple : 100.101.102.103');
      return;
    }
    Navigator.of(context).pop(NetplaySetup.join(parsed.host, port: parsed.port));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              NetplayButton.label,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Chacun chez soi, avec Tailscale allumé sur vos deux '
              'appareils et le même jeu des deux côtés. Celui qui crée la '
              'partie est le joueur 1.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              autofocus: true,
              onPressed: () =>
                  Navigator.of(context).pop(const NetplaySetup.host()),
              icon: const Icon(Icons.add),
              label: const Text('Créer une partie'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Un code s\'affiche : donne-le à ton ami.',
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _join(),
              decoration: InputDecoration(
                labelText: 'Code de ton ami',
                hintText: '100.101.102.103',
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _join,
              icon: const Icon(Icons.login),
              label: const Text('Rejoindre'),
            ),
          ],
        ),
      ),
    );
  }
}
