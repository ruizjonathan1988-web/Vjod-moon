import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../data/services/games/local_games.dart';
import '../../../util/games/device_games_access.dart';
import '../../../util/games/device_games_settings.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/adaptive/adaptive_list_section.dart';
import '../../widgets/focus/dpad_list_tile.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/settings/clean_settings_typography.dart';
import '../../widgets/settings/settings_section_header.dart';
import 'settings_app_bar.dart';

/// Whether this device shows the « Jeux sur l'appareil » settings: Android
/// and computers, where games stored on the device can be played.
bool get deviceGamesSettingsAvailable =>
    _currentPlatform() != DeviceGamesPlatform.unsupported;

DeviceGamesPlatform _currentPlatform() => deviceGamesPlatformFrom(
  isAndroid: PlatformDetection.isAndroid,
  isTv: PlatformDetection.isTV,
  isDesktop: PlatformDetection.isDesktop,
);

/// « Jeux sur l'appareil »: the games found in the device's « Jeux » folder,
/// a new search, and the choice of that folder (shared « Jeux » folder,
/// VJOD's own folder that needs no permission, Documents on a computer, or
/// any folder picked by hand). Every row is a tile, so a remote reaches all
/// of it.
class DeviceGamesSettingsScreen extends StatefulWidget {
  const DeviceGamesSettingsScreen({super.key});

  @override
  State<DeviceGamesSettingsScreen> createState() =>
      _DeviceGamesSettingsScreenState();
}

class _DeviceGamesSettingsScreenState extends State<DeviceGamesSettingsScreen> {
  final LocalGamesStore _store = LocalGamesStore.instance;
  final DeviceGamesPlatform _platform = _currentPlatform();
  late final AppLifecycleListener _lifecycle;

  bool _loaded = false;
  DeviceGamesAccessState _access = DeviceGamesAccessState.unsupported;
  DeviceGamesAccessScreen? _openedScreen;

  /// The viewer went through « Donner l'accès » at least once here.
  bool _asked = false;
  bool _requesting = false;

  /// Path of the folder being created, to show a spinner on its tile.
  String? _creating;

  /// A one-off French notice, such as a folder that could not be created.
  String? _notice;

  List<String> _appDirs = const [];
  List<DeviceGamesFolderOption> _options = const [];

  bool get _isAndroid =>
      _platform == DeviceGamesPlatform.androidTv ||
      _platform == DeviceGamesPlatform.androidMobile;

  bool get _accessUnavailable =>
      deviceGamesAccessUnavailable(_access, asked: _asked);

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    // Back from the system settings, or a USB stick plugged in meanwhile.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_refresh()));
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  Future<List<String>> _loadAppDirs() async {
    if (!_isAndroid) return const [];
    try {
      final dirs = await getExternalStorageDirectories() ?? const [];
      return [for (final d in dirs) d.path];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _refresh() async {
    await _store.load();
    final results = await Future.wait<Object>([
      deviceGamesAccess(),
      suggestDeviceGamesFolders(),
      _loadAppDirs(),
    ]);
    if (!mounted) return;
    final access = results[0] as DeviceGamesAccessState;
    final suggestions = results[1] as List<DeviceGamesFolderSuggestion>;
    final appDirs = results[2] as List<String>;
    setState(() {
      // A later grant from the system settings clears an earlier refusal.
      if (access == DeviceGamesAccessState.granted) _asked = false;
      _access = access;
      _appDirs = appDirs;
      _options = buildDeviceGamesFolderOptions(
        platform: _platform,
        suggestions: suggestions,
        appDirs: appDirs,
        exists: _exists,
      );
      _loaded = true;
    });
  }

  static bool _exists(String path) {
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  bool _needsAccess(String path) => deviceGamesFolderNeedsAccess(
    platform: _platform,
    path: path,
    appDirs: _appDirs,
    access: _access,
  );

  /// Asks for the files access. True once VJOD may read shared folders.
  Future<bool> _requestAccess() async {
    if (_requesting) return false;
    setState(() {
      _requesting = true;
      _notice = null;
    });
    final result = await requestDeviceGamesAccess();
    if (!mounted) return false;
    setState(() {
      _requesting = false;
      _access = result;
      _asked = true;
      _openedScreen = lastDeviceGamesAccessScreen;
    });
    return result == DeviceGamesAccessState.granted ||
        result == DeviceGamesAccessState.notNeeded;
  }

  Future<void> _useOption(DeviceGamesFolderOption option) async {
    if (_creating != null) return;
    if (_needsAccess(option.path) && !await _requestAccess()) return;
    if (!mounted) return;
    var path = option.path;
    if (!_exists(path)) {
      setState(() {
        _creating = option.path;
        _notice = null;
      });
      final created = await createDeviceGamesFolder(option.parent);
      if (!mounted) return;
      setState(() => _creating = null);
      if (created == null) {
        setState(
          () => _notice =
              'Impossible de créer le dossier ici (support plein ou en '
              'lecture seule ?). Essaie un autre emplacement.',
        );
        return;
      }
      path = created;
    }
    setState(() => _notice = null);
    unawaited(_store.setRoot(path));
    unawaited(_refresh());
  }

  Future<void> _pickOtherFolder() async {
    String? picked;
    try {
      picked = await FilePicker.getDirectoryPath();
    } catch (_) {
      picked = null;
    }
    if (picked == null || picked.trim().isEmpty || !mounted) return;
    if (_needsAccess(picked) && !await _requestAccess()) return;
    if (!mounted) return;
    setState(() => _notice = null);
    unawaited(_store.setRoot(picked));
  }

  void _forgetFolder() {
    setState(() => _notice = null);
    unawaited(_store.setRoot(null));
  }

  @override
  Widget build(BuildContext context) => RequestInitialFocus(
    child: withCleanSettingsTypography(
      context,
      Scaffold(
        appBar: buildSettingsAppBar(context, const Text('Jeux sur l\'appareil')),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(children: _buildChildren(context)),
      ),
    ),
  );

  List<Widget> _buildChildren(BuildContext context) {
    final root = _store.rootPath;
    final recommended = recommendDeviceGamesFolder(
      _options,
      accessUnavailable: _accessUnavailable,
    );
    final shared = _options
        .where((o) => o.kind != DeviceGamesFolderKind.appFolder)
        .toList();
    final own = _options
        .where((o) => o.kind == DeviceGamesFolderKind.appFolder)
        .toList();
    final showAccess =
        _isAndroid &&
        ((root != null && _needsAccess(root)) ||
            (_asked && _access != DeviceGamesAccessState.granted));

    return [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Text(
          'VJOD cherche tes jeux dans un dossier « Jeux » rangé par console '
          '(un sous-dossier par console, par exemple « NES » ou '
          '« PlayStation »).',
        ),
      ),
      const SettingsSectionHeader('État'),
      adaptiveListSection(children: _buildStatus(root)),
      if (showAccess) ...[
        const SettingsSectionHeader('Autorisation'),
        adaptiveListSection(children: _buildAccess(own, recommended)),
      ],
      if (_notice != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
            _notice!,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      if (shared.isNotEmpty) ...[
        SettingsSectionHeader(
          _isAndroid ? 'Dossier Jeux de l\'appareil' : 'Choisir le dossier',
        ),
        adaptiveListSection(
          children: [
            for (final o in shared) _buildOption(o, root, recommended),
          ],
        ),
      ],
      if (own.isNotEmpty) ...[
        const SettingsSectionHeader('Dossier de VJOD, sans autorisation'),
        adaptiveListSection(
          children: [for (final o in own) _buildOption(o, root, recommended)],
        ),
      ],
      if (deviceGamesCanPickFolder(_platform) || root != null) ...[
        const SettingsSectionHeader('Autres choix'),
        adaptiveListSection(
          children: [
            if (deviceGamesCanPickFolder(_platform))
              DpadListTile(
                useSettingsIconShell: true,
                leading: const Icon(Icons.folder_open),
                title: const Text('Choisir un autre dossier…'),
                subtitle: const Text(
                  'N\'importe quel dossier de l\'appareil, rangé par console.',
                ),
                onTap: _pickOtherFolder,
              ),
            if (root != null)
              DpadListTile(
                useSettingsIconShell: true,
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('Ne plus utiliser de dossier'),
                subtitle: const Text(
                  'Les jeux restent sur l\'appareil mais n\'apparaissent plus '
                  'dans VJOD.',
                ),
                onTap: _forgetFolder,
              ),
          ],
        ),
      ],
      const SizedBox(height: 24),
    ];
  }

  List<Widget> _buildStatus(String? root) {
    final ignored = deviceGamesUnsupportedLabel(
      _store.unsupportedFiles,
      _store.unsupportedArchives,
    );
    final scanning = _store.scanning;
    final missing = root != null && !_exists(root);
    final String folder;
    if (root == null) {
      folder = 'Aucun dossier pour l\'instant : choisis-en un ci-dessous.';
    } else {
      final label = deviceGamesCurrentFolderLabel(root, _options);
      folder = missing
          ? '$label\n$root\nIntrouvable pour l\'instant (clé débranchée ?).'
          : '$label\n$root';
    }
    return [
      DpadListTile(
        useSettingsIconShell: true,
        leading: const Icon(Icons.folder),
        title: const Text('Dossier utilisé'),
        subtitle: Text(folder),
      ),
      DpadListTile(
        useSettingsIconShell: true,
        leading: const Icon(Icons.sports_esports),
        title: Text(deviceGamesCountSummary(_store.games)),
        subtitle: Text([
          deviceGamesLastScanLabel(_store.lastScan, now: DateTime.now()),
          ?ignored,
        ].join('\n')),
      ),
      DpadListTile(
        useSettingsIconShell: true,
        enabled: root != null,
        leading: const Icon(Icons.refresh),
        title: Text(
          scanning ? 'Recherche en cours…' : 'Rechercher de nouveaux jeux',
        ),
        subtitle: root == null
            ? const Text('Choisis d\'abord un dossier.')
            : null,
        trailing: scanning
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : null,
        onTap: () {
          if (!_store.scanning) unawaited(_store.rescan());
        },
      ),
    ];
  }

  List<Widget> _buildAccess(
    List<DeviceGamesFolderOption> own,
    DeviceGamesFolderOption? recommended,
  ) {
    final fallback = recommended != null &&
            recommended.kind == DeviceGamesFolderKind.appFolder
        ? recommended
        : (own.isNotEmpty ? own.first : null);
    return [
      DpadListTile(
        useSettingsIconShell: true,
        leading: const Icon(Icons.lock_outline),
        title: const Text('Accès aux fichiers'),
        subtitle: Text(
          deviceGamesAccessMessage(_access, openedScreen: _openedScreen),
        ),
      ),
      if (_access == DeviceGamesAccessState.denied)
        DpadListTile(
          useSettingsIconShell: true,
          leading: const Icon(Icons.lock_open),
          title: const Text('Donner l\'accès'),
          subtitle: const Text(
            'Ouvre l\'écran des réglages où autoriser VJOD, puis reviens ici.',
          ),
          trailing: _requesting
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: () => unawaited(_requestAccess()),
        ),
      if (_accessUnavailable && fallback != null) ...[
        const DpadListTile(
          useSettingsIconShell: true,
          leading: Icon(Icons.lightbulb_outline),
          title: Text('Autre solution'),
          subtitle: Text(deviceGamesNoAccessExplanation),
        ),
        DpadListTile(
          useSettingsIconShell: true,
          leading: const Icon(Icons.check_circle_outline),
          title: Text(fallback.label),
          subtitle: Text(fallback.hint ?? fallback.path),
          onTap: () => unawaited(_useOption(fallback)),
        ),
      ],
    ];
  }

  Widget _buildOption(
    DeviceGamesFolderOption option,
    String? root,
    DeviceGamesFolderOption? recommended,
  ) {
    final current = root != null && p.equals(root, option.path);
    final isRecommended = !current && identical(option, recommended);
    final creating = _creating == option.path;
    final lines = [
      if (isRecommended) 'Conseillé',
      option.path,
      if (option.hint != null) option.hint!,
      if (option.needsAccess && _needsAccess(option.path))
        'Demande l\'accès aux fichiers.',
    ];
    final Widget trailing;
    if (creating) {
      trailing = const SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (current) {
      trailing = const Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(Icons.check), SizedBox(width: 6), Text('Utilisé')],
      );
    } else {
      trailing = Text(option.exists ? 'Utiliser' : 'Créer le dossier');
    }
    return DpadListTile(
      useSettingsIconShell: true,
      leading: Icon(switch (option.kind) {
        DeviceGamesFolderKind.documents => Icons.folder,
        _ when option.removable => Icons.usb,
        DeviceGamesFolderKind.appFolder => Icons.folder_special,
        DeviceGamesFolderKind.shared => Icons.phone_android,
      }),
      title: Text(option.label),
      subtitle: Text(lines.join('\n')),
      trailing: trailing,
      onTap: current ? null : () => unawaited(_useOption(option)),
    );
  }
}
