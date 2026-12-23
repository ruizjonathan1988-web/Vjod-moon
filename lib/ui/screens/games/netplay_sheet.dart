import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../playback/game_netplay.dart';
import '../../../playback/game_netplay_relay.dart';

/// Le bouton « Jouer à deux en ligne » des fiches de jeu.
class NetplayButton extends StatelessWidget {
  const NetplayButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  static const label = 'Jouer en ligne';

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
  if (setup != null && !setup.isHost && setup.address != null) {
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

  /// VJOD 5.57 : par Ma TV quand l'appareil la connaît (rien à installer).
  final bool _viaMaTv = NetplayRelayApi().available;

  void _join() {
    final text = _address.text.trim();
    if (isNetplayRoomCode(text)) {
      Navigator.of(context).pop(NetplaySetup.joinViaMaTv(text));
      return;
    }
    final parsed = parseNetplayAddress(text);
    if (parsed == null) {
      setState(() => _error = 'Code illisible. Exemple : 4827');
      return;
    }
    Navigator.of(context).pop(NetplaySetup.join(parsed.host, port: parsed.port));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      minimum: MediaQuery.viewInsetsOf(context),
      // Le clavier (celui de la télé surtout) prend la moitié de l'écran : le
      // reste défile, et le champ où l'on tape reste visible.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              NetplayButton.label,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              _viaMaTv
                  ? 'Chacun chez soi, rien à installer : la partie passe par '
                        'le serveur. Jusqu\'à 4 joueurs, et plusieurs par appareil '
                        'avec des manettes. Celui qui crée la partie est le '
                        'joueur 1.'
                  : 'Chacun chez soi, avec Tailscale allumé sur vos deux '
                        'appareils et le même jeu partout. Jusqu\'à 4 joueurs. '
                        'Celui qui crée la partie est le joueur 1.',
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(
                _viaMaTv
                    ? const NetplaySetup.hostViaMaTv()
                    : const NetplaySetup.host(),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Créer une partie'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Un code s\'affiche : tes amis le tapent, ou trouvent la '
              'partie dans Jeux › Jouer en ligne.',
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _address,
              keyboardType: TextInputType.visiblePassword,
              autocorrect: false,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _join(),
              decoration: InputDecoration(
                labelText: 'Code de ton ami',
                hintText: '4827',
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

/// VJOD 5.57 : « Rejoindre une partie » depuis Jeux. Les parties ouvertes
/// par Ma TV, la plus récente d'abord ; un appui ouvre le jeu et rejoint.
Future<void> showJoinRoomsSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const JoinRoomsSheet(),
    );

class JoinRoomsSheet extends StatefulWidget {
  const JoinRoomsSheet({super.key, this.api});

  final NetplayRelayApi? api;

  @override
  State<JoinRoomsSheet> createState() => _JoinRoomsSheetState();
}

class _JoinRoomsSheetState extends State<JoinRoomsSheet> {
  late final NetplayRelayApi _api = widget.api ?? NetplayRelayApi();
  final TextEditingController _code = TextEditingController();
  List<NetplayRoom>? _rooms;
  bool _failed = false;
  bool _searching = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _rooms = null;
      _failed = false;
    });
    final rooms = await _api.list();
    if (!mounted) return;
    setState(() {
      _rooms = rooms ?? const [];
      _failed = rooms == null;
    });
  }

  void _open(NetplayRoom room) {
    final route = netplayJoinRoute(room.route, room.code);
    if (route.isEmpty) {
      setState(
        () => _error =
            'Ce jeu est sur l\'appareil de ${room.who.isEmpty ? 'ton ami' : room.who}. '
            'Ouvre le même jeu chez toi, « Jouer en ligne », puis '
            'tape le code ${room.code}.',
      );
      return;
    }
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push(route);
  }

  Future<void> _openCode() async {
    final code = _code.text.trim();
    if (!isNetplayRoomCode(code)) {
      setState(() => _error = 'Le code a 4 chiffres. Exemple : 4827');
      return;
    }
    if (_searching) return;
    NetplayRoom? find() => _rooms?.where((r) => r.code == code).firstOrNull;
    var room = find();
    if (room == null) {
      // L'ami vient peut-être de créer sa partie : la liste date d'avant.
      _searching = true;
      await _refresh();
      _searching = false;
      if (!mounted) return;
      room = find();
    }
    if (room == null) {
      setState(
        () => _error = _failed
            ? 'Ma TV ne répond pas. Réessaie dans un moment.'
            : 'Aucune partie avec ce code pour l\'instant.',
      );
      return;
    }
    _open(room);
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _rooms;
    return SafeArea(
      minimum: MediaQuery.viewInsetsOf(context),
      // Le clavier (celui de la télé surtout) prend la moitié de l'écran : le
      // reste défile, et le champ où l'on tape reste visible.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rejoindre une partie',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Les parties ouvertes par tes amis. Pour en créer une : ouvre '
              'un jeu, puis « Jouer en ligne ».',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            if (rooms == null)
              const Center(child: CircularProgressIndicator())
            else if (_failed)
              const Text(
                'Ma TV ne répond pas (il faut Ma TV 3.127 sur le serveur).',
                style: TextStyle(color: Colors.white70),
              )
            else if (rooms.isEmpty)
              const Text(
                'Aucune partie ouverte pour l\'instant.',
                style: TextStyle(color: Colors.white70),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (i, r) in rooms.indexed)
                      ListTile(
                        autofocus: i == 0,
                        leading: const Icon(Icons.people_alt_outlined),
                        title: Text(r.title.isEmpty ? 'Partie ${r.code}' : r.title),
                        subtitle: Text(
                          [
                            if (r.who.isNotEmpty) 'par ${r.who}',
                            'code ${r.code}',
                          ].join(' · '),
                        ),
                        onTap: () => _open(r),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _openCode(),
              decoration: InputDecoration(
                labelText: 'Ou tape le code de la partie',
                hintText: '4827',
                errorText: _error,
                errorMaxLines: 4,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Actualiser'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openCode,
                    icon: const Icon(Icons.login),
                    label: const Text('Rejoindre'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
