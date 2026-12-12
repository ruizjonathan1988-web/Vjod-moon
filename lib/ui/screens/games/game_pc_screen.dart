import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/games/game_pc.dart';
import '../../../util/games/game_pc_service.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_widgets.dart';

/// « PC de jeu » : le PC d'un ami, avec Sunshine, joué depuis VJOD par
/// Moonlight. VJOD montre s'il est libre, liste ses jeux et lance Moonlight
/// sur celui choisi. Seuls les jeux sont proposés, jamais le bureau.
class GamePcScreen extends StatefulWidget {
  const GamePcScreen({super.key});

  @override
  State<GamePcScreen> createState() => _GamePcScreenState();
}

class _GamePcScreenState extends State<GamePcScreen> {
  GamePcConfig _config = const GamePcConfig();
  String _password = '';
  GamePcStatus _status = GamePcStatus.offline;
  bool _loading = true;
  bool _checking = false;
  bool _moonlight = false;
  String? _gamesError;
  final Map<int, Future<Uint8List?>> _covers = {};
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    // Le voyant se met à jour tout seul tant que l'écran est ouvert.
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _refreshStatus());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await GamePcStore.load();
    final password = await GamePcStore.password();
    final moonlight = await MoonlightLauncher.isInstalled();
    if (!mounted) return;
    setState(() {
      _config = config;
      _password = password;
      _moonlight = moonlight;
      _loading = false;
    });
    await _refresh();
  }

  Future<void> _refreshStatus() async {
    if (!_config.isSet || _checking) return;
    final status = await GamePcSunshine.status(_config);
    if (!mounted) return;
    setState(() => _status = status);
  }

  /// État du PC puis liste des jeux. La dernière liste lue reste affichée
  /// quand le PC ne répond pas.
  Future<void> _refresh() async {
    if (!_config.isSet) return;
    setState(() => _checking = true);
    final status = await GamePcSunshine.status(_config);
    List<GamePcGame>? games;
    String? error;
    if (status.state != GamePcState.offline) {
      if (_config.sunshineUser.trim().isEmpty) {
        error = 'Ajoute l\'identifiant Sunshine dans les réglages pour voir les jeux.';
      } else {
        games = await GamePcSunshine.games(_config, _password);
        if (games == null) {
          error = 'Sunshine refuse la liste : vérifie l\'identifiant et le mot de passe.';
        }
      }
    }
    if (!mounted) return;
    var config = _config;
    if (games != null) {
      config = config.copyWith(games: games);
      _covers.clear();
      await GamePcStore.save(config);
    }
    if (!mounted) return;
    setState(() {
      _status = status;
      _config = config;
      _gamesError = error;
      _checking = false;
    });
  }

  Future<void> _openSettings() async {
    final result = await showDialog<_SettingsResult>(
      context: context,
      builder: (_) => _GamePcSettingsDialog(config: _config, password: _password),
    );
    if (result == null) return;
    final config = _config.copyWith(
      address: result.address,
      pcName: result.pcName,
      sunshineUser: result.user,
    );
    await GamePcStore.save(config);
    await GamePcStore.setPassword(result.password);
    if (!mounted) return;
    setState(() {
      _config = config;
      _password = result.password;
      _status = GamePcStatus.offline;
    });
    await _refresh();
  }

  Future<void> _play(GamePcGame? game) async {
    if (!_moonlight) {
      final opened = await MoonlightLauncher.openStore();
      _toast(opened
          ? 'Installe Moonlight, appaire le PC une fois, puis reviens ici.'
          : 'Moonlight est nécessaire pour jouer (gratuit, sur le Play Store).');
      // On revérifie au retour du magasin.
      Future.delayed(const Duration(seconds: 2), () async {
        final ok = await MoonlightLauncher.isInstalled();
        if (mounted) setState(() => _moonlight = ok);
      });
      return;
    }
    final pc = moonlightPcName(_config, _status);
    if (pc.isEmpty) {
      _toast('Le PC ne répond pas : donne son nom Moonlight dans les réglages.');
      return;
    }
    if (_status.state == GamePcState.busy && game != null) {
      _toast('Le PC est occupé : Moonlight va te demander quoi faire.');
    }
    final ok = await MoonlightLauncher.launch(pc, game?.name);
    if (!ok) _toast('Impossible d\'ouvrir Moonlight.');
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.gamePc,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final isMobile = PlatformDetection.useMobileUi;
    final width = MediaQuery.sizeOf(context).width;
    final s = isMobile ? 0.82 : (width / 1280).clamp(0.6, 1.2);
    final top = MediaQuery.paddingOf(context).top +
        (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0)) +
        16;
    final left = isMobile ? 16.0 : 64 * s;
    final hint = TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 17 * s);

    final children = <Widget>[
      Text('PC DE JEU', style: vjodDisplay(48 * s)),
      SizedBox(height: 8 * s),
      Text(
        'Joue sur le PC d\'un ami, à distance, avec Moonlight.',
        style: hint,
      ),
      SizedBox(height: 22 * s),
    ];

    if (!_config.isSet) {
      children
        ..add(Text(
          'Sur le PC : installe Sunshine et Tailscale. Ici : installe Moonlight, '
          'appaire le PC une fois, puis donne son adresse Tailscale.',
          style: hint,
        ))
        ..add(SizedBox(height: 18 * s))
        ..add(_button(Icons.settings_rounded, 'Régler le PC de jeu', s,
            autofocus: true, onTap: _openSettings));
    } else {
      children
        ..add(Wrap(
          spacing: 12 * s,
          runSpacing: 12 * s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _statusPill(s),
            _button(Icons.refresh_rounded, 'Actualiser', s,
                onTap: _checking ? null : _refresh),
            _button(Icons.grid_view_rounded, 'Ouvrir Moonlight', s,
                onTap: () => _play(null)),
            _button(Icons.settings_rounded, 'Réglages', s, onTap: _openSettings),
          ],
        ))
        ..add(SizedBox(height: 10 * s));
      if (!_moonlight && MoonlightLauncher.supported) {
        children.add(Text(
          'Moonlight n\'est pas installé : un appui sur un jeu ouvre le magasin.',
          style: hint,
        ));
      }
      if (_gamesError != null) {
        children.add(Padding(
          padding: EdgeInsets.only(top: 6 * s),
          child: Text(_gamesError!, style: hint.copyWith(color: vjodRed)),
        ));
      }
      children.add(SizedBox(height: 24 * s));
      if (_config.games.isEmpty) {
        children.add(Text(
          _status.state == GamePcState.offline
              ? 'Allume le PC pour voir ses jeux.'
              : 'Aucun jeu dans Sunshine pour l\'instant.',
          style: hint,
        ));
      } else {
        final tileW = isMobile ? (width - 2 * left - 12) / 2 : 210 * s;
        children.add(Wrap(
          spacing: 14 * s,
          runSpacing: 14 * s,
          children: [
            for (var i = 0; i < _config.games.length; i++)
              _gameTile(_config.games[i], tileW, s, autofocus: i == 0),
          ],
        ));
      }
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(left, top, left, 48),
      children: children,
    );
  }

  Widget _statusPill(double s) {
    final state = _status.state;
    final color = switch (state) {
      GamePcState.free => const Color(0xFF3DDC84),
      GamePcState.busy => const Color(0xFFFFB020),
      GamePcState.offline => vjodInk.withValues(alpha: 0.35),
    };
    final label = _checking ? 'Vérification…' : gamePcStateLabel(state);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 16 * s, vertical: 10 * s),
      decoration: BoxDecoration(
        color: AppColorScheme.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 12 * s,
            height: 12 * s,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          SizedBox(width: 10 * s),
          Text(
            label,
            style: TextStyle(
              color: vjodInk,
              fontSize: 17 * s,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(IconData icon, String label, double s,
      {VoidCallback? onTap, bool autofocus = false}) {
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 10 * s),
        decoration: BoxDecoration(
          color: vjodButton,
          borderRadius: BorderRadius.circular(999),
          boxShadow: vjodFocusRing(s * 0.6, on: focused),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: vjodInk, size: 20 * s),
            SizedBox(width: 8 * s),
            Text(
              label,
              style: TextStyle(
                color: vjodInk.withValues(alpha: onTap == null ? 0.4 : 1),
                fontSize: 16 * s,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gameTile(GamePcGame game, double width, double s,
      {bool autofocus = false}) {
    final cover = _covers.putIfAbsent(
      game.index,
      () => GamePcSunshine.cover(_config, _password, game),
    );
    return VjodFocusable(
      autofocus: autofocus,
      onTap: () => _play(game),
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: width,
        decoration: BoxDecoration(
          color: AppColorScheme.surface,
          borderRadius: BorderRadius.circular(8 * s),
          boxShadow: vjodFocusRing(s, on: focused),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: FutureBuilder<Uint8List?>(
                future: cover,
                builder: (context, snap) {
                  final bytes = snap.data;
                  if (bytes != null) {
                    return Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _placeholder(game, s),
                    );
                  }
                  return _placeholder(game, s);
                },
              ),
            ),
            Padding(
              padding: EdgeInsets.all(10 * s),
              child: Text(
                game.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: vjodInk,
                  fontSize: 16 * s,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(GamePcGame game, double s) => Container(
        color: HSLColor.fromAHSL(
          1,
          (game.name.hashCode % 360).abs().toDouble(),
          0.45,
          0.32,
        ).toColor(),
        alignment: Alignment.center,
        padding: EdgeInsets.all(10 * s),
        child: Text(
          game.name.toUpperCase(),
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: vjodDisplay(22 * s),
        ),
      );
}

class _SettingsResult {
  final String address;
  final String pcName;
  final String user;
  final String password;

  const _SettingsResult(this.address, this.pcName, this.user, this.password);
}

class _GamePcSettingsDialog extends StatefulWidget {
  final GamePcConfig config;
  final String password;

  const _GamePcSettingsDialog({required this.config, required this.password});

  @override
  State<_GamePcSettingsDialog> createState() => _GamePcSettingsDialogState();
}

class _GamePcSettingsDialogState extends State<_GamePcSettingsDialog> {
  late final _address = TextEditingController(text: widget.config.address);
  late final _pcName = TextEditingController(text: widget.config.pcName);
  late final _user = TextEditingController(text: widget.config.sunshineUser);
  late final _password = TextEditingController(text: widget.password);

  @override
  void dispose() {
    _address.dispose();
    _pcName.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController c, String label,
      {TextInputType? keyboard, bool obscure = false, String? helper}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        keyboardType: keyboard,
        obscureText: obscure,
        autocorrect: false,
        style: TextStyle(color: vjodInk),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 2,
          helperStyle: TextStyle(color: vjodInk.withValues(alpha: 0.5)),
          labelStyle: TextStyle(color: vjodInk.withValues(alpha: 0.6)),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: vjodInk.withValues(alpha: 0.2)),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: vjodRed),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColorScheme.surface,
      title: Text('PC de jeu', style: TextStyle(color: vjodInk)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_address, 'Adresse du PC',
                keyboard: TextInputType.url,
                helper: 'Son adresse Tailscale, par exemple 100.101.102.103'),
            _field(_pcName, 'Nom du PC dans Moonlight',
                helper: 'Laisse vide pour prendre celui que Sunshine annonce'),
            _field(_user, 'Identifiant Sunshine'),
            _field(_password, 'Mot de passe Sunshine', obscure: true),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_SettingsResult(
            _address.text.trim(),
            _pcName.text.trim(),
            _user.text.trim(),
            _password.text,
          )),
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
