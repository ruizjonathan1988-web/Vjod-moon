import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../util/games/freebox_service.dart';
import '../../../util/games/freebox_wol.dart';
import '../../../util/games/game_pc_share.dart';
import '../../../util/games/game_pc.dart';
import '../../../util/games/game_pc_apps.dart';
import '../../../util/games/game_pc_presence.dart';
import '../../../util/games/game_pc_service.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_widgets.dart';

/// « PC de jeu » : le PC d'un ami, avec Sunshine, joué depuis VJOD par
/// Moonlight. VJOD montre s'il est libre, liste ses jeux et lance Moonlight
/// sur celui choisi. Seuls les jeux sont proposés, jamais le bureau.
class GamePcScreen extends StatefulWidget {
  const GamePcScreen({super.key, this.playTitle});

  /// Petites box : le jeu de la bibliothèque à lancer sur le PC dès
  /// l'ouverture (bouton « Jouer depuis le PC » d'une fiche de jeu).
  final String? playTitle;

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
  bool _tailscale = false;
  final List<GamePcApp> _apps = gamePcApps(android: MoonlightLauncher.supported);
  String? _gamesError;
  final Map<int, Future<Uint8List?>> _covers = {};
  Timer? _poll;

  /// La Freebox de l'ami, pour allumer le PC à distance.
  FreeboxLink _freebox = const FreeboxLink();
  bool _waking = false;

  /// VJOD 5.61 : ce que le détecteur du PC du pote dit (null : rien reçu).
  GamePcPresence? _presence;
  bool _presenceLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
    // Le voyant se met à jour tout seul tant que l'écran est ouvert.
    // Et les applis installées entre-temps (retour du magasin) se cochent.
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      _refreshStatus();
      _checkApps();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    // VJOD 5.57 : le réglage fait par l'autre joueur arrive par Ma TV.
    await GamePcShare.pull();
    final config = await GamePcStore.load();
    final password = await GamePcStore.password();
    final moonlight = await MoonlightLauncher.isInstalled();
    final tailscale = await MoonlightLauncher.isInstalled(tailscalePackages);
    final freebox = await FreeboxStore.load();
    if (!mounted) return;
    setState(() {
      _freebox = freebox;
      _config = config;
      _password = password;
      _moonlight = moonlight;
      _tailscale = tailscale;
      _loading = false;
    });
    await _refresh();
    await _playRequested();
  }

  /// Petites box : lance le jeu demandé par la fiche, s'il est sur le PC ;
  /// sinon la liste reste affichée pour le choisir.
  Future<void> _playRequested() async {
    final title = widget.playTitle?.trim() ?? '';
    if (title.isEmpty || !mounted || !_config.isSet) return;
    final match = matchGamePcGame(title, _config.games);
    if (match != null) {
      await _play(match);
    } else {
      _toast('« $title » n\'est pas dans la liste du PC : choisis un jeu ci-dessous, ou ouvre le bureau.');
    }
  }

  Future<void> _refreshStatus() async {
    if (!_config.isSet || _checking) return;
    final status = await GamePcSunshine.status(_config);
    if (!mounted) return;
    setState(() => _status = status);
    unawaited(_refreshPresence());
  }

  Future<void> _refreshPresence() async {
    final presence = await GamePcPresenceClient.fetch();
    if (!mounted) return;
    setState(() {
      _presence = presence;
      _presenceLoaded = true;
    });
  }

  /// État du PC puis liste des jeux. La dernière liste lue reste affichée
  /// quand le PC ne répond pas.
  Future<void> _refresh() async {
    if (!_config.isSet) return;
    setState(() => _checking = true);
    unawaited(_refreshPresence());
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
      unawaited(GamePcShare.push());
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
    unawaited(GamePcShare.push());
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
    // VJOD 5.61 : le pote est peut-être devant son PC. On prévient, on ne
    // bloque pas.
    final presence = await GamePcPresenceClient.fetch();
    if (!mounted) return;
    setState(() {
      _presence = presence;
      _presenceLoaded = true;
    });
    final warning = gamePcPresenceWarning(
      presence,
      busy: _status.state == GamePcState.busy,
    );
    if (warning != null) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColorScheme.surface,
          title: Text('Ton pote est sur son PC', style: TextStyle(color: vjodInk)),
          content: Text(
            '$warning\nSi tu te connectes, tu risques de lui couper sa partie.',
            style: TextStyle(color: vjodInk),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Jouer quand même'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    if (_status.state == GamePcState.busy && game != null) {
      _toast('Le PC est occupé : Moonlight va te demander quoi faire.');
    }
    final ok = await MoonlightLauncher.launch(pc, game?.name);
    if (!ok) _toast('Impossible d\'ouvrir Moonlight.');
  }

  /// VJOD 5.61 : le détecteur à poser chez le pote (une ligne PowerShell).
  Future<void> _openDetector() async {
    final url = await GamePcPresenceClient.detectorUrl();
    if (!mounted) return;
    if (url == null) {
      _toast('Ma TV ne répond pas (il faut Ma TV 3.129).');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _DetectorDialog(url: url, onToast: _toast),
    );
    await _refreshPresence();
  }

  Future<void> _openFreebox() async {
    final link = await showDialog<FreeboxLink>(
      context: context,
      builder: (_) => _FreeboxDialog(link: _freebox),
    );
    if (link == null || !mounted) return;
    setState(() => _freebox = link);
    unawaited(GamePcShare.push());
  }

  /// Demande à la Freebox de réveiller le PC, puis surveille le voyant
  /// jusqu'à ce qu'il s'allume (3 minutes au plus).
  Future<void> _wake() async {
    if (_waking) return;
    setState(() => _waking = true);
    final token = await FreeboxStore.token();
    final outcome = await FreeboxClient.wake(_freebox, token);
    if (!mounted) return;
    if (!outcome.ok) {
      setState(() => _waking = false);
      _toast(freeboxErrorText(outcome.error));
      return;
    }
    _toast('Signal envoyé : le PC démarre, compte une à deux minutes.');
    for (var i = 0; i < 36 && mounted; i++) {
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted) return;
      final status = await GamePcSunshine.status(_config);
      if (!mounted) return;
      if (status.state != GamePcState.offline) {
        setState(() => _waking = false);
        await _refresh();
        return;
      }
    }
    if (!mounted) return;
    setState(() => _waking = false);
    _toast('Le PC ne répond toujours pas. Vérifie son réglage de réveil '
        'par le réseau et qu\'il est branché en câble.');
  }

  Future<void> _checkApps() async {
    if (!MoonlightLauncher.supported) return;
    final moonlight = await MoonlightLauncher.isInstalled();
    final tailscale = await MoonlightLauncher.isInstalled(tailscalePackages);
    if (!mounted || (moonlight == _moonlight && tailscale == _tailscale)) return;
    setState(() {
      _moonlight = moonlight;
      _tailscale = tailscale;
    });
  }

  bool _isInstalled(GamePcApp app) => switch (app.name) {
    'Moonlight' => _moonlight,
    'Tailscale' => _tailscale,
    _ => false,
  };

  /// Un appui : le magasin de l'appareil sur Android, sinon la page de
  /// téléchargement.
  Future<void> _install(GamePcApp app) async {
    var opened = false;
    if (app.fromStore) {
      opened = await MoonlightLauncher.openStore(app.androidPackages.first);
    }
    if (!opened) {
      try {
        opened = await launchUrl(
          Uri.parse(app.url),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        opened = false;
      }
    }
    if (!opened) _toast('Impossible d\'ouvrir ${app.url}');
  }

  Future<void> _copyFriendMessage() async {
    // VJOD 5.61 : la ligne du détecteur sur place, si Ma TV la donne.
    final detector = await GamePcPresenceClient.detectorUrl();
    await Clipboard.setData(
      ClipboardData(text: gamePcFriendMessage(detectorUrl: detector)),
    );
    _toast('Message copié : colle-le au pote (SMS, WhatsApp…).');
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
        ..addAll(_appsSection(s, hint, full: true))
        ..add(Text(
          'Puis appaire le PC une fois dans Moonlight et donne son adresse '
          'Tailscale ici.',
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
            if (_status.state == GamePcState.offline &&
                !_checking &&
                _freebox.ready)
              _button(
                Icons.power_settings_new_rounded,
                _waking ? 'Démarrage…' : 'Allumer le PC',
                s,
                autofocus: true,
                onTap: _waking ? null : _wake,
              ),
            _button(Icons.refresh_rounded, 'Actualiser', s,
                onTap: _checking ? null : _refresh),
            _button(Icons.grid_view_rounded, 'Ouvrir Moonlight', s,
                onTap: () => _play(null)),
            _button(Icons.settings_rounded, 'Réglages', s, onTap: _openSettings),
            _button(Icons.router_rounded, 'Freebox', s, onTap: _openFreebox),
            _button(Icons.sensors_rounded, 'Détecteur sur place', s,
                onTap: _openDetector),
          ],
        ))
        ..add(SizedBox(height: 10 * s));
      if (_presenceLoaded) {
        final warn = gamePcPresenceWarning(
              _presence,
              busy: _status.state == GamePcState.busy,
            ) !=
            null;
        children
          ..add(Text(
            gamePcPresenceLine(
              _presence,
              busy: _status.state == GamePcState.busy,
            ),
            style: hint.copyWith(color: warn ? const Color(0xFFFFB020) : null),
          ))
          ..add(SizedBox(height: 10 * s));
      }
      children.addAll(_appsSection(s, hint, full: false));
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

  /// VJOD 5.60 : les applis nécessaires, chacune installée en un appui.
  /// Celles de cet appareil se cochent toutes seules une fois installées ;
  /// celles du PC du pote s'ouvrent ou s'envoient en un message. [full] :
  /// tout montrer (PC pas encore réglé) ; sinon seulement ce qui manque ici.
  List<Widget> _appsSection(double s, TextStyle hint, {required bool full}) {
    final android = MoonlightLauncher.supported;
    final here = [
      for (final app in _apps)
        if (app.place == GamePcAppPlace.here) app,
    ];
    final missing = here.where((a) => !_isInstalled(a)).toList();
    // Réglé : rien à dire si tout est là (ou si l'appareil ne peut pas le
    // savoir, hors Android).
    if (!full && (missing.isEmpty || !android)) return const [];
    final title = hint.copyWith(color: vjodInk, fontWeight: FontWeight.w700);
    final tv = PlatformDetection.isTV;
    return [
      Text(missing.isEmpty ? 'Cet appareil est prêt' : 'Sur cet appareil',
          style: title),
      SizedBox(height: 10 * s),
      Wrap(
        spacing: 12 * s,
        runSpacing: 12 * s,
        children: [
          for (final app in full ? here : missing)
            _isInstalled(app)
                ? _button(Icons.check_circle_rounded, '${app.name} installé', s)
                : _button(Icons.download_rounded, 'Installer ${app.name}', s,
                    onTap: () => _install(app)),
        ],
      ),
      if (android && missing.isNotEmpty) ...[
        SizedBox(height: 6 * s),
        Text('Reviens ici après : VJOD voit tout seul quand c\'est installé.',
            style: hint),
      ],
      SizedBox(height: 22 * s),
      if (full) ...[
        Text('Sur le PC du pote', style: title),
        SizedBox(height: 10 * s),
        if (tv)
          // Sur la TV, pas de navigateur ni de copier-coller : les liens.
          Text(
            'Sunshine : $sunshineUrl\nTailscale : $tailscaleWindowsUrl',
            style: hint,
          )
        else
          Wrap(
            spacing: 12 * s,
            runSpacing: 12 * s,
            children: [
              _button(Icons.send_rounded, 'Copier le message pour le pote', s,
                  onTap: _copyFriendMessage),
              for (final app in _apps)
                if (app.place == GamePcAppPlace.friendPc)
                  _button(Icons.open_in_new_rounded, app.name, s,
                      onTap: () => _install(app)),
            ],
          ),
        SizedBox(height: 22 * s),
      ],
    ];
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

/// VJOD 5.61 : poser le détecteur chez le pote. Il colle une ligne dans
/// PowerShell ; Ma TV lui sert le script. Changer le jeton coupe l'ancien.
class _DetectorDialog extends StatefulWidget {
  final String url;
  final void Function(String) onToast;

  const _DetectorDialog({required this.url, required this.onToast});

  @override
  State<_DetectorDialog> createState() => _DetectorDialogState();
}

class _DetectorDialogState extends State<_DetectorDialog> {
  late String _url = widget.url;
  bool _renewing = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: gamePcDetectorMessage(_url)));
    widget.onToast('Message copié : colle-le au pote (SMS, WhatsApp…).');
  }

  Future<void> _renew() async {
    setState(() => _renewing = true);
    final url = await GamePcPresenceClient.detectorUrl(renew: true);
    if (!mounted) return;
    setState(() {
      _renewing = false;
      if (url != null) _url = url;
    });
    widget.onToast(url == null
        ? 'Ma TV ne répond pas.'
        : 'Nouveau jeton : l’ancien détecteur n’envoie plus rien. Renvoie la ligne au pote.');
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: vjodInk);
    final hint = TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 13);
    return AlertDialog(
      backgroundColor: AppColorScheme.surface,
      title: Text('Détecteur sur place', style: style),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Pour savoir si ton pote est devant son PC, il colle une fois '
              'cette ligne dans PowerShell (touche Windows, « PowerShell », '
              'Entrée). Rien à installer, aucun port ouvert : chaque minute, '
              'son PC dit seulement le jeu ouvert et depuis quand clavier et '
              'souris n’ont pas bougé.',
              style: style,
            ),
            const SizedBox(height: 12),
            SelectableText(gamePcDetectorCommand(_url), style: hint),
            const SizedBox(height: 12),
            Text('Pour l’enlever :', style: style),
            const SizedBox(height: 4),
            SelectableText(gamePcDetectorCommand(_url, retirer: true), style: hint),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _renewing ? null : _renew,
          child: const Text('Changer le jeton'),
        ),
        if (!PlatformDetection.isTV)
          TextButton(
            autofocus: true,
            onPressed: _copy,
            child: const Text('Copier le message pour le pote'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

/// L'association avec la Freebox de l'ami et le choix du PC à réveiller.
/// Rend le lien mis à jour, ou null si rien n'a changé.
class _FreeboxDialog extends StatefulWidget {
  final FreeboxLink link;

  const _FreeboxDialog({required this.link});

  @override
  State<_FreeboxDialog> createState() => _FreeboxDialogState();
}

class _FreeboxDialogState extends State<_FreeboxDialog> {
  late FreeboxLink _link = widget.link;
  late final _mac = TextEditingController(text: widget.link.mac);
  bool _busy = false;
  String? _info;
  String? _error;
  List<FreeboxHost>? _hosts;
  bool _cancelled = false;

  @override
  void dispose() {
    _cancelled = true;
    _mac.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = 'Recherche de la Freebox…';
    });
    final access = await FreeboxClient.discoverLocal();
    if (!mounted) return;
    if (access == null) {
      setState(() {
        _busy = false;
        _info = null;
        _error = freeboxErrorText('not_local');
      });
      return;
    }
    final asked = await FreeboxClient.authorize(access, 'VJOD');
    if (!mounted) return;
    if (!asked.ok) {
      setState(() {
        _busy = false;
        _info = null;
        _error = freeboxErrorText(asked.error);
      });
      return;
    }
    setState(() => _info =
        'Sur l\'écran de la Freebox, ton ami valide l\'accès de VJOD '
        '(flèche de droite puis OK).');
    var grant = FreeboxGrant.pending;
    for (var i = 0; i < 60 && grant == FreeboxGrant.pending; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_cancelled) return;
      grant = await FreeboxClient.grantStatus(access, asked.value!.trackId);
    }
    if (!mounted) return;
    if (grant != FreeboxGrant.granted) {
      setState(() {
        _busy = false;
        _info = null;
        _error = grant == FreeboxGrant.denied
            ? 'Accès refusé sur la Freebox.'
            : 'Pas de validation sur la Freebox : recommence.';
      });
      return;
    }
    await FreeboxStore.setToken(asked.value!.token);
    _link = _link.copyWith(access: access);
    await FreeboxStore.save(_link);
    if (!mounted) return;
    if (access.remoteBase == null) {
      _error = 'Associée. Active l\'accès à distance dans Freebox OS pour '
          'allumer le PC depuis chez toi.';
    }
    await _loadHosts();
  }

  Future<void> _loadHosts() async {
    final access = _link.access;
    if (access == null) return;
    setState(() {
      _busy = true;
      _info = 'Liste des appareils de la Freebox…';
    });
    final token = await FreeboxStore.token();
    final hosts = await FreeboxClient.hosts(access, token);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _info = null;
      if (hosts.ok) {
        _hosts = hosts.value;
      } else {
        _error = hosts.error == 'unreachable'
            ? 'La liste des appareils ne se lit que depuis chez ton ami. Tu '
                'peux aussi taper l\'adresse MAC du PC.'
            : freeboxErrorText(hosts.error);
      }
    });
  }

  Future<void> _pick(FreeboxHost host) async {
    _link = _link.copyWith(mac: host.mac, hostName: host.name);
    _mac.text = host.mac;
    await FreeboxStore.save(_link);
    if (mounted) Navigator.of(context).pop(_link);
  }

  Future<void> _saveMac() async {
    final mac = normalizeMac(_mac.text);
    if (mac == null) {
      setState(() => _error = 'Adresse MAC invalide (exemple : a1:b2:c3:d4:e5:f6).');
      return;
    }
    _link = _link.copyWith(mac: mac, hostName: mac == _link.mac ? _link.hostName : '');
    await FreeboxStore.save(_link);
    if (mounted) Navigator.of(context).pop(_link);
  }

  Future<void> _forget() async {
    await FreeboxStore.forget();
    if (mounted) Navigator.of(context).pop(const FreeboxLink());
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 14);
    final hosts = _hosts;
    return AlertDialog(
      backgroundColor: AppColorScheme.surface,
      title: Text('Allumer le PC par la Freebox', style: TextStyle(color: vjodInk)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_link.paired) ...[
                Text(
                  'Une seule fois, depuis la Wi-Fi de ton ami : associe VJOD '
                  'à sa Freebox, il valide sur l\'écran de la Freebox. Il '
                  'active aussi l\'accès à distance dans Freebox OS.',
                  style: hint,
                ),
                const SizedBox(height: 8),
                Text(
                  'Sur le PC : réveil par le réseau activé dans le BIOS, '
                  'démarrage rapide de Windows désactivé, câble réseau '
                  'branché à la Freebox.',
                  style: hint,
                ),
              ] else
                Text(
                  _link.ready
                      ? 'Freebox associée. PC à réveiller : '
                          '${_link.hostName.isEmpty ? _link.mac : _link.hostName}.'
                      : 'Freebox associée. Choisis le PC à réveiller.',
                  style: hint,
                ),
              if (_info != null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(right: 10),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    Expanded(child: Text(_info!, style: TextStyle(color: vjodInk))),
                  ],
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: vjodRed)),
              ],
              if (hosts != null) ...[
                const SizedBox(height: 12),
                if (hosts.isEmpty)
                  Text('La Freebox ne voit aucun appareil.', style: hint)
                else
                  for (final h in hosts)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.computer_rounded,
                        color: h.reachable
                            ? const Color(0xFF3DDC84)
                            : vjodInk.withValues(alpha: 0.4),
                      ),
                      title: Text(h.name, style: TextStyle(color: vjodInk)),
                      subtitle: Text(h.mac, style: hint),
                      onTap: () => _pick(h),
                    ),
              ],
              if (_link.paired) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _mac,
                  autocorrect: false,
                  style: TextStyle(color: vjodInk),
                  decoration: InputDecoration(
                    labelText: 'Adresse MAC du PC',
                    labelStyle: TextStyle(color: vjodInk.withValues(alpha: 0.6)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_link.paired)
          TextButton(
            onPressed: _busy ? null : _forget,
            child: const Text('Oublier la Freebox'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
        if (!_link.paired)
          TextButton(
            onPressed: _busy ? null : _pair,
            child: const Text('Associer la Freebox'),
          )
        else ...[
          TextButton(
            onPressed: _busy ? null : _loadHosts,
            child: const Text('Choisir le PC'),
          ),
          TextButton(
            onPressed: _busy ? null : _saveMac,
            child: const Text('Enregistrer'),
          ),
        ],
      ],
    );
  }
}
