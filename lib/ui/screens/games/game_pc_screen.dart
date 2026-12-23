import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:url_launcher/url_launcher.dart';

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
/// Moonlight. VJOD montre s'il est libre, liste les jeux notés par l'ami et
/// lance Moonlight sur celui choisi. Plusieurs amis : un bouton par PC. Seuls les jeux sont proposés, jamais le bureau.
class GamePcScreen extends StatefulWidget {
  const GamePcScreen({super.key, this.playTitle});

  /// Petites box : le jeu de la bibliothèque à lancer sur le PC dès
  /// l'ouverture (bouton « Jouer depuis le PC » d'une fiche de jeu).
  final String? playTitle;

  @override
  State<GamePcScreen> createState() => _GamePcScreenState();
}

class _GamePcScreenState extends State<GamePcScreen> {
  /// Les PC que ce profil voit, et celui affiché.
  List<GamePcConfig> _pcs = const [];
  GamePcConfig _config = const GamePcConfig();
  GamePcStatus _status = GamePcStatus.offline;
  bool _loading = true;
  bool _checking = false;
  bool _moonlight = false;
  bool _tailscale = false;
  final List<GamePcApp> _apps = gamePcApps(android: MoonlightLauncher.supported);
  Timer? _poll;
  late final AppLifecycleListener _life;

  /// VJOD 5.61 : ce que le détecteur du PC du pote dit (null : rien reçu).
  GamePcPresence? _presence;
  bool _presenceLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
    // Le voyant se met à jour tout seul tant que l'écran est ouvert.
    // Et les applis installées entre-temps (retour du magasin) se cochent.
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _look());
    _life = AppLifecycleListener(onResume: _look);
  }

  /// Rien tant que VJOD est caché : Moonlight joue par-dessus, la box et le
  /// Wi-Fi sont à lui. Au retour, tout de suite.
  void _look() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == AppLifecycleState.hidden || life == AppLifecycleState.paused) {
      return;
    }
    _refreshStatus();
    _checkApps();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Les PC réglés par les amis arrivent par Ma TV.
    await GamePcShare.pull();
    final pcs = await GamePcStore.loadVisible();
    final config = await GamePcStore.load();
    final moonlight = await MoonlightLauncher.isInstalled();
    final tailscale = await MoonlightLauncher.isInstalled(tailscalePackages);
    if (!mounted) return;
    setState(() {
      _pcs = pcs;
      _config = config;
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
      _toast('« $title » n\'est pas dans la liste du PC : choisis un jeu ci-dessous, ou ouvre Moonlight.');
    }
  }

  Future<void> _refreshStatus() async {
    if (!_config.isSet || _checking) return;
    final config = _config;
    final status = await GamePcSunshine.status(config);
    if (!mounted || config.id != _config.id) return;
    setState(() => _status = status);
    unawaited(_refreshPresence());
  }

  Future<void> _refreshPresence() async {
    final id = _config.id;
    final presence = await GamePcPresenceClient.fetch(pcId: id);
    if (!mounted || id != _config.id) return;
    setState(() {
      _presence = presence;
      _presenceLoaded = true;
    });
  }

  /// L'état du PC (libre, occupé, éteint), sans mot de passe.
  Future<void> _refresh() async {
    if (!_config.isSet) return;
    setState(() => _checking = true);
    unawaited(_refreshPresence());
    final config = _config;
    final status = await GamePcSunshine.status(config);
    if (!mounted) return;
    setState(() {
      if (config.id == _config.id) _status = status;
      _checking = false;
    });
  }

  Future<void> _select(GamePcConfig pc) async {
    if (pc.id == _config.id) return;
    await GamePcStore.select(pc.id);
    if (!mounted) return;
    setState(() {
      _config = pc;
      _status = GamePcStatus.offline;
      _presence = null;
      _presenceLoaded = false;
    });
    await _refresh();
  }

  /// Règle le PC affiché, ou en ajoute un ([add]).
  Future<void> _openSettings({bool add = false}) async {
    final me = gamePcProfile;
    final base = add || !_config.isSet
        ? GamePcConfig(
            id: gamePcNewId(DateTime.now()),
            profiles: me.isEmpty ? const [] : [me],
          )
        : _config;
    final result = await showDialog<_SettingsResult>(
      context: context,
      builder: (_) => _GamePcSettingsDialog(
        config: base,
        owner: me,
        canRemove: !add && _config.isSet,
      ),
    );
    if (result == null || !mounted) return;
    final Future<String?> sent;
    if (result.remove) {
      await GamePcStore.remove(base.id);
      sent = GamePcShare.remove(base.id);
    } else {
      final pc = result.config.copyWith(at: DateTime.now().millisecondsSinceEpoch);
      if (!pc.isSet) {
        _toast('Adresse du PC illisible : rien n\'a été changé.');
        return;
      }
      await GamePcStore.save(pc);
      sent = GamePcShare.push(pc);
    }
    // Sans attendre Ma TV : le PC est déjà réglé sur cet appareil.
    unawaited(sent.then((notice) {
      if (notice != null) _toast(notice);
    }));
    final pcs = await GamePcStore.loadVisible();
    final config = await GamePcStore.load();
    if (!mounted) return;
    setState(() {
      _pcs = pcs;
      _config = config;
      _status = GamePcStatus.offline;
      _presence = null;
      _presenceLoaded = false;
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
    final presence = await GamePcPresenceClient.fetch(pcId: _config.id);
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
    final id = _config.id;
    final url = await GamePcPresenceClient.detectorUrl(pcId: id);
    if (!mounted) return;
    if (url == null) {
      _toast('Ma TV ne répond pas (il faut Ma TV 3.131).');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _DetectorDialog(url: url, pcId: id, onToast: _toast),
    );
    await _refreshPresence();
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
    final detector = _config.isSet
        ? await GamePcPresenceClient.detectorUrl(pcId: _config.id)
        : null;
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

    // Plusieurs PC d'amis : un bouton par PC, et « Ajouter un PC ».
    if (_pcs.length > 1 || (_config.isSet && gamePcOwner)) {
      children
        ..add(Wrap(
          spacing: 12 * s,
          runSpacing: 12 * s,
          children: [
            for (final pc in _pcs)
              _button(
                pc.id == _config.id
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                pc.label,
                s,
                onTap: () => _select(pc),
              ),
            if (gamePcOwner)
              _button(Icons.add_rounded, 'Ajouter un PC', s,
                  onTap: () => _openSettings(add: true)),
          ],
        ))
        ..add(SizedBox(height: 18 * s));
    }

    if (!_config.isSet) {
      children
        ..addAll(_appsSection(s, hint, full: true))
        ..add(Text(
          gamePcOwner
              ? 'Puis appaire le PC une fois dans Moonlight et donne son '
                  'adresse Tailscale ici.'
              : 'Aucun ami ne t\'a encore ajouté à son PC.',
          style: hint,
        ))
        ..add(SizedBox(height: 18 * s));
      if (gamePcOwner) {
        children.add(_button(Icons.settings_rounded, 'Régler le PC de jeu', s,
            autofocus: true, onTap: () => _openSettings(add: true)));
      }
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
            _button(Icons.settings_rounded, 'Réglages', s,
                onTap: () => _openSettings()),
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
      children.add(SizedBox(height: 24 * s));
      if (_config.games.isEmpty) {
        children.add(Text(
          'Aucun jeu noté pour ce PC : ajoute leurs noms dans les réglages '
          '(les mêmes que dans Sunshine), ou ouvre Moonlight.',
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
            AspectRatio(aspectRatio: 3 / 4, child: _placeholder(game, s)),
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
  final GamePcConfig config;
  final bool remove;

  const _SettingsResult(this.config, {this.remove = false});
}

/// Les réglages d'un PC : rien de secret. Ni identifiant ni mot de passe
/// Sunshine : l'appairage Moonlight, validé chez l'ami, suffit.
class _GamePcSettingsDialog extends StatefulWidget {
  final GamePcConfig config;

  /// Le profil connecté, toujours gardé dans les profils autorisés.
  final String owner;
  final bool canRemove;

  const _GamePcSettingsDialog({
    required this.config,
    required this.owner,
    required this.canRemove,
  });

  @override
  State<_GamePcSettingsDialog> createState() => _GamePcSettingsDialogState();
}

class _GamePcSettingsDialogState extends State<_GamePcSettingsDialog> {
  late final _name = TextEditingController(text: widget.config.name);
  late final _address = TextEditingController(text: widget.config.address);
  late final _pcName = TextEditingController(text: widget.config.pcName);
  late final _games = TextEditingController(
    text: widget.config.games.map((g) => g.name).join('\n'),
  );
  late final _profiles = TextEditingController(
    text: widget.config.profiles.join(', '),
  );

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _pcName.dispose();
    _games.dispose();
    _profiles.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController c, String label,
      {TextInputType? keyboard, String? helper, int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        keyboardType: maxLines > 1 ? TextInputType.multiline : keyboard,
        maxLines: maxLines,
        minLines: 1,
        autocorrect: false,
        style: TextStyle(color: vjodInk),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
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

  Future<void> _confirmRemove() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColorScheme.surface,
        title: Text('Retirer ce PC ?', style: TextStyle(color: vjodInk)),
        content: Text(
          'Il disparaît pour tous les profils qui y avaient droit.',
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
            child: const Text('Retirer'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      Navigator.of(context).pop(_SettingsResult(widget.config, remove: true));
    }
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
            _field(_name, 'Nom affiché',
                helper: 'Par exemple « PC de Phil »'),
            _field(_address, 'Adresse du PC',
                keyboard: TextInputType.url,
                helper: 'Son adresse Tailscale, par exemple 100.101.102.103'),
            _field(_pcName, 'Nom du PC dans Moonlight',
                helper: 'Laisse vide pour prendre celui que Sunshine annonce'),
            _field(_games, 'Jeux (un par ligne)',
                maxLines: 6,
                helper: 'Le nom exact donné dans Sunshine. « Playnite plein '
                    'écran » ouvre toute la bibliothèque.'),
            _field(_profiles, 'Profils autorisés',
                helper: 'Profils VJOD séparés par des virgules. Le tien y '
                    'reste toujours.'),
          ],
        ),
      ),
      actions: [
        if (widget.canRemove)
          TextButton(
            onPressed: _confirmRemove,
            child: const Text('Retirer ce PC'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_SettingsResult(
            widget.config.copyWith(
              name: _name.text.trim(),
              address: _address.text.trim(),
              pcName: _pcName.text.trim(),
              games: parseGamePcGames(_games.text),
              profiles: parseGamePcProfiles(
                _profiles.text,
                owner: widget.owner,
              ),
            ),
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
  final String pcId;
  final void Function(String) onToast;

  const _DetectorDialog({
    required this.url,
    required this.pcId,
    required this.onToast,
  });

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
    final url = await GamePcPresenceClient.detectorUrl(
      pcId: widget.pcId,
      renew: true,
    );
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
