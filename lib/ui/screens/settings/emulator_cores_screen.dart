import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/core_download_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/game_cores.dart';
import '../../../util/game_storage.dart';
import '../../../util/games/emulator_install.dart';
import '../../../util/games/external_emulators.dart';
import '../../../util/games/game_keep.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/adaptive/adaptive_list_section.dart';
import '../../widgets/focus/focusable_button.dart';
import '../../widgets/focus/request_initial_focus.dart';
import 'device_games_settings_screen.dart';
import 'downloaded_games_screen.dart';
import 'emulator_core_settings_screen.dart';
import '../../widgets/settings/clean_settings_typography.dart';
import '../../widgets/settings/preference_tiles.dart';
import 'settings_app_bar.dart';

/// Lets the user download libretro cores so games play natively on Android and
/// desktop. Cores are not bundled, so each system is fetched on demand from the
/// libretro buildbot and can be removed to reclaim space.
class EmulatorCoresScreen extends StatefulWidget {
  const EmulatorCoresScreen({super.key});

  @override
  State<EmulatorCoresScreen> createState() => _EmulatorCoresScreenState();
}

class _EmulatorCoresScreenState extends State<EmulatorCoresScreen> with WidgetsBindingObserver {
  late final CoreDownloadService _service =
      CoreDownloadService(GetIt.instance<PreferenceStore>());

  final Set<String> _installed = {};
  final Map<String, double> _downloading = {};
  final Map<String, CancelToken> _cancelTokens = {};

  final FocusNode _firstTileFocusNode = FocusNode(debugLabel: 'first_core_tile');

  /// VJOD 5.48 : les paquets des émulateurs installés et la place prise
  /// par les jeux gardés sur l'appareil.
  Set<String> _externalInstalled = const {};
  int? _keptBytes;

  @override
  void initState() {
    super.initState();
    _installed.addAll(_service.installed);
    if (ExternalEmulators.supported) {
      WidgetsBinding.instance.addObserver(this);
      ExternalEmulators.refresh().then((v) {
        if (mounted) setState(() => _externalInstalled = v);
      });
      _measureKept();
    }
  }

  Future<void> _measureKept() async {
    try {
      final games = await GameStorage.list();
      final total = games.fold<int>(0, (s, g) => s + g.bytes);
      if (mounted) setState(() => _keptBytes = total);
    } catch (_) {}
  }

  // De retour d'une installation : l'émulateur apparaît tout de suite.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !ExternalEmulators.supported) return;
    ExternalEmulators.refresh().then((v) {
      if (mounted) setState(() => _externalInstalled = v);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final token in _cancelTokens.values) {
      token.cancel();
    }
    _firstTileFocusNode.dispose();
    super.dispose();
  }

  Future<void> _toggle(GameCore core, bool enable) async {
    if (enable) {
      await _install(core);
    } else {
      await _service.remove(core.coreId);
      if (mounted) setState(() => _installed.remove(core.coreId));
    }
  }

  Future<void> _install(GameCore core) async {
    final token = CancelToken();
    setState(() {
      _downloading[core.coreId] = 0;
      _cancelTokens[core.coreId] = token;
    });
    try {
      await _service.download(
        core.coreId,
        cancelToken: token,
        onProgress: (p) {
          if (mounted) setState(() => _downloading[core.coreId] = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _installed.add(core.coreId);
        _downloading.remove(core.coreId);
        _cancelTokens.remove(core.coreId);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _downloading.remove(core.coreId);
        _cancelTokens.remove(core.coreId);
      });
      if (token.isCancelled) return;
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.emulatorCoreDownloadFailed)),
      );
    }
  }

  void _openSettings(GameCore core) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmulatorCoreSettingsScreen(
          coreId: core.coreId,
          system: core.system,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => RequestInitialFocus(
        targetNode: PlatformDetection.isTV && !ExternalEmulators.supported ? _firstTileFocusNode : null,
        child: _buildContent(context),
      );

  Widget _buildContent(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return withCleanSettingsTypography(
      context,
      Scaffold(
        // VJOD 5.50 : un seul écran « Jeux ». L'essentiel en haut, les
        // moteurs intégrés (téléchargés tout seuls) en bas, sous « Avancé ».
        appBar: buildSettingsAppBar(context, const Text('Jeux')),
        body: ListView(
          children: [
            if (ExternalEmulators.supported) ..._buildExternalSection(),
            adaptiveListSection(
              children: [
                _buildKeptTile(),
                if (deviceGamesSettingsAvailable)
                  TvFocusHighlight(
                    builder: (_, focused) => ListTile(
                      leading: Icon(
                        Icons.folder_special,
                        color: focused ? AppColors.black.withValues(alpha: 0.54) : null,
                      ),
                      title: Text(
                        'Jeux sur l\'appareil',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: focused
                              ? AppColors.black.withValues(alpha: 0.87)
                              : AppColorScheme.onSurface,
                        ),
                      ),
                      subtitle: Text(
                        'Dossier de tes jeux, recherche de nouveaux jeux',
                        style: TextStyle(color: focused ? AppColors.black.withValues(alpha: 0.54) : null),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const DeviceGamesSettingsScreen()),
                      ),
                    ),
                  ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 28, 16, 4),
              child: Text('Avancé', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            adaptiveListSection(
              children: [
                SwitchPreferenceTile(
                  preference: UserPreferences.vjodGamesAdvanced,
                  title: 'Options techniques sur la fiche des jeux',
                  subtitle: 'Choix du moteur et rendu matériel. Sinon, VJOD choisit tout seul.',
                  icon: Icons.tune,
                ),
              ],
            ),
            if (supportsCoreDownloads) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Moteurs intégrés. VJOD les télécharge tout seul au premier lancement d\'une console ; '
                  'rien à faire ici, sauf pour en retirer un. ${l10n.emulatorCoresDescription}',
                ),
              ),
              adaptiveListSection(
                children: [
                  for (final core in downloadableCores) _buildCoreTile(core),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCoreTile(GameCore core) {
    final l10n = AppLocalizations.of(context);
    final available = _service.isAvailable(core.coreId);
    final progress = _downloading[core.coreId];
    final downloading = progress != null;
    final installed = _installed.contains(core.coreId);
    final isFirst = core.coreId == downloadableCores.first.coreId;

    final String subtitle;
    if (!available) {
      subtitle = l10n.emulatorCoreUnavailable;
    } else if (downloading) {
      subtitle = l10n.emulatorCoreDownloading;
    } else {
      subtitle = '~${core.approxSizeMb.toStringAsFixed(0)} MB';
    }

    return Row(
      children: [
        Expanded(
          child: TvFocusHighlight(
            builder: (_, focused) => SwitchListTile.adaptive(
              focusNode: isFirst ? _firstTileFocusNode : null,
              secondary: downloading
                  ? SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        value: progress > 0 ? progress : null,
                        strokeWidth: 2,
                      ),
                    )
                  : Icon(
                      Icons.videogame_asset,
                      color: focused
                          ? AppColors.black.withValues(alpha: 0.54)
                          : null,
                    ),
              title: Text(
                core.system,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: focused
                      ? AppColors.black.withValues(alpha: 0.87)
                      : AppColorScheme.onSurface,
                ),
              ),
              subtitle: Text(
                subtitle,
                style: TextStyle(
                  color: focused ? AppColors.black.withValues(alpha: 0.54) : null,
                ),
              ),
              value: installed || downloading,
              onChanged: (available && !downloading)
                  ? (v) => _toggle(core, v)
                  : null,
            ),
          ),
        ),
        // Reset now lives inside this screen, alongside editing.
        Tooltip(
          message: l10n.emulatorCoreResetSettings(core.system),
          child: FocusableButton(
            semanticLabel: l10n.emulatorCoreResetSettings(core.system),
            onPressed: installed ? () => _openSettings(core) : null,
            child: const Icon(Icons.tune),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // VJOD 5.48 : émulateurs installés sur l'appareil

  List<Widget> _buildExternalSection() => [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 28, 16, 4),
          child: Text(
            'Émulateurs de l\'appareil',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            'Pour les consoles lourdes, VJOD ouvre le jeu directement dans '
            'l\'émulateur installé : il tourne mieux et garde ses réglages et '
            'ses sauvegardes. Le jeu reste sur l\'appareil pour la fois suivante.',
          ),
        ),
        adaptiveListSection(
          children: [
            for (final core in externalEmulatorsByCore.keys) _buildExternalTile(core),
          ],
        ),
      ];

  String _externalSubtitle(String core) {
    final emulator = externalEmulatorsByCore[core]!.first;
    final choice = ExternalEmulators.choiceFor(core);
    final strong = ExternalEmulators.strongDevice;
    final picked = pickExternalEmulator(core, choice, _externalInstalled, strongDevice: strong);
    if (picked != null) return 'Avec ${picked.emulator.name}';
    if (choice == externalChoiceBuiltIn) return 'Dans VJOD (choisi)';
    if (builtInIsEnough(core, strongDevice: strong)) return 'Dans VJOD · cet appareil est assez puissant';
    return 'Dans VJOD · ${emulator.name} n\'est pas installé';
  }

  Widget _buildExternalTile(String core) {
    return TvFocusHighlight(
      builder: (_, focused) => ListTile(
        leading: Icon(
          Icons.open_in_new,
          color: focused ? AppColors.black.withValues(alpha: 0.54) : null,
        ),
        title: Text(
          externalEmulatorConsoleNames[core] ?? core,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: focused
                ? AppColors.black.withValues(alpha: 0.87)
                : AppColorScheme.onSurface,
          ),
        ),
        subtitle: Text(
          _externalSubtitle(core),
          style: TextStyle(
            color: focused ? AppColors.black.withValues(alpha: 0.54) : null,
          ),
        ),
        onTap: () => _chooseExternal(core),
      ),
    );
  }

  Future<void> _chooseExternal(String core) async {
    final emulators = externalEmulatorsByCore[core]!;
    final current = ExternalEmulators.choiceFor(core);
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(externalEmulatorConsoleNames[core] ?? core),
        children: [
          _choiceOption(dialogContext, externalChoiceAuto,
              'Automatique (le plus fluide pour cet appareil)', current),
          _choiceOption(dialogContext, externalChoiceBuiltIn, 'Toujours dans VJOD', current),
          for (final e in emulators)
            if (e.packages.any(_externalInstalled.contains))
              _choiceOption(dialogContext, e.id, 'Toujours avec ${e.name}', current)
            else
              SimpleDialogOption(
                onPressed: () => Navigator.of(dialogContext).pop('install:${e.id}'),
                child: Text('Installer ${e.name} (gratuit, site officiel)'),
              ),
        ],
      ),
    );
    if (picked == null) return;
    if (picked.startsWith('install:')) {
      final e = emulators.firstWhere((x) => x.id == picked.substring(8));
      if (!mounted) return;
      await installEmulatorWithProgress(context, e);
      return;
    }
    await ExternalEmulators.setChoice(core, picked);
    if (mounted) setState(() {});
  }

  Widget _choiceOption(BuildContext dialogContext, String value, String label, String current) =>
      SimpleDialogOption(
        onPressed: () => Navigator.of(dialogContext).pop(value),
        child: Row(
          children: [
            Icon(value == current ? Icons.radio_button_checked : Icons.radio_button_off, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(label)),
          ],
        ),
      );

  static String _gb(int bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    return gb < 1 ? '${(bytes / (1024 * 1024)).round()} Mo' : '${gb.toStringAsFixed(1).replaceAll('.', ',')} Go';
  }

  int get _keepGb => GetIt.instance.isRegistered<UserPreferences>()
      ? GetIt.instance<UserPreferences>().get(UserPreferences.vjodGameKeepGb)
      : 20;

  Widget _buildKeptTile() {
    final used = _keptBytes;
    return TvFocusHighlight(
      builder: (_, focused) => ListTile(
        leading: Icon(
          Icons.sd_storage_outlined,
          color: focused ? AppColors.black.withValues(alpha: 0.54) : null,
        ),
        title: Text(
          'Jeux gardés sur l\'appareil',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: focused
                ? AppColors.black.withValues(alpha: 0.87)
                : AppColorScheme.onSurface,
          ),
        ),
        subtitle: Text(
          '${used == null ? '…' : _gb(used)} sur $_keepGb Go au plus · les plus anciens partent d\'eux-mêmes',
          style: TextStyle(
            color: focused ? AppColors.black.withValues(alpha: 0.54) : null,
          ),
        ),
        onTap: _chooseKeep,
      ),
    );
  }

  Future<void> _chooseKeep() async {
    final current = _keepGb;
    final picked = await showDialog<int>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Jeux gardés sur l\'appareil'),
        children: [
          for (final gb in const [5, 10, 20, 50, 100])
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(gb),
              child: Row(
                children: [
                  Icon(gb == current ? Icons.radio_button_checked : Icons.radio_button_off, size: 20),
                  const SizedBox(width: 12),
                  Text('$gb Go au plus'),
                ],
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(-1),
            child: const Text('Voir les jeux gardés'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(0),
            child: const Text('Tout libérer maintenant'),
          ),
        ],
      ),
    );
    if (picked == null) return;
    if (picked == -1) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const DownloadedGamesScreen()),
      );
    } else if (picked == 0) {
      await GameStorage.deleteAll();
    } else if (GetIt.instance.isRegistered<UserPreferences>()) {
      await GetIt.instance<UserPreferences>().set(UserPreferences.vjodGameKeepGb, picked);
      await trimKeptGames();
    }
    await _measureKept();
  }
}
