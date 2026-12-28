import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../../playback/local_game_saves.dart';
import '../../../playback/native_game_player.dart';
import '../../../util/game_cores.dart';
import '../../../util/game_storage.dart';
import '../../../util/games/romm_service.dart';
import '../../widgets/focus/dpad_list_tile.dart';
import '../../widgets/overlay_sheet.dart';

/// Emulator settings for a core that is not running.
///
/// The in-game options menu needs a loaded session, so a core that will not
/// start was previously unconfigurable -- including by the very setting that
/// would fix it. Reads definitions with [NativeGamePlayer.probeOptions] and
/// writes the same blob the in-game menu does.
class EmulatorCoreSettingsScreen extends StatefulWidget {
  const EmulatorCoreSettingsScreen({
    super.key,
    required this.coreId,
    required this.system,
    this.games,
    this.saveId,
  });

  final String coreId;

  /// The user-facing system name ("Nintendo 64"), for the title.
  final String system;

  /// Ouvert depuis un jeu qui ne démarre pas : là où il garde ses réglages, et
  /// sous quel nom. Ils passent devant ceux de la console, qui ne le
  /// répareraient donc pas.
  final GamesApi? games;
  final String? saveId;

  @override
  State<EmulatorCoreSettingsScreen> createState() =>
      _EmulatorCoreSettingsScreenState();
}

class _EmulatorCoreSettingsScreenState
    extends State<EmulatorCoreSettingsScreen> {
  /// Les endroits où un jeu de cette console cherche ses réglages, et qui ont
  /// répondu.
  List<GamesApi> _stores = const [];

  List<GameCoreOption> _options = const [];
  Map<String, String> _values = {};

  /// Saved entries for options this core only publishes once content is
  /// loaded. Every write carries them along, so saving from a screen that cant
  /// show them leaves them intact. Empty after a reset.
  Map<String, String> _loadTimeOnly = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<GamesApi>> _findStores() async {
    final own = widget.games;
    if (own != null) return [own];
    final server = GetIt.instance<MediaServerClient>().gamesApi;
    final romm = await RommGamesApi.deviceSaves();
    final device = await GameStorage.saveDir();
    return [?server, ?romm, LocalDeviceGamesApi(device.path)];
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final corePath = await installedCorePath(widget.coreId);
      if (corePath == null) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Ce moteur n\'est pas encore téléchargé.';
        });
        return;
      }
      final systemDir = await GameStorage.systemDir();
      final player = NativeGamePlayer.create();
      final probed = [
        for (final o in await player.probeOptions(corePath, systemDir.path))
          if (!isRequiredCoreOption(widget.coreId, o.id)) o,
      ];

      // Saved values win over defaults, as a real load does.
      final found = await readCoreSettingsEverywhere(
        await _findStores(),
        widget.coreId,
        saveId: widget.saveId,
      );
      final saved = found.values;
      final effective = withCoreOptionDefaults(widget.coreId, saved) ?? saved;

      if (!mounted) return;
      setState(() {
        _stores = found.stores;
        _options = probed;
        _values = {
          for (final o in probed) o.id: effective[o.id] ?? o.current,
        };
        _loadTimeOnly = {
          for (final e in saved.entries)
            if (!_values.containsKey(e.key)) e.key: e.value,
        };
        _loading = false;
        // Empty covers both "the core has no options" and "this platform
        // cannot probe" -- only Android implements it so far. Reset still
        // works either way, so point at that rather than dead-ending.
        _error = probed.isEmpty
            ? 'Les réglages de ce moteur ne se lisent pas sur cet appareil. '
                'Tu peux quand même les remettre par défaut, en bas.'
            : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de lire les réglages de ce moteur.';
      });
    }
  }

  /// Opens [option]'s values as a radio list, using the same d-pad pattern as
  /// the download settings.
  Future<void> _pickChoice(GameCoreOption option) async {
    final current = _values[option.id] ?? option.current;
    final chosen = await showFocusRestoringModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
          ),
          child: DpadRadioGroup<String>(
            groupValue: current,
            onChanged: (v) => Navigator.pop(ctx, v),
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Text(
                    option.label,
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                ),
                for (final choice in option.choices)
                  DpadRadioListTile<String>(
                    autofocus: choice == current,
                    title: Text(choice),
                    value: choice,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (chosen == null || chosen == current || !mounted) return;
    setState(() => _values[option.id] = chosen);
    await _save();
  }

  Future<void> _save() async {
    if (_stores.isEmpty) return;
    setState(() => _saving = true);
    try {
      await writeCoreSettingsEverywhere(
        _stores,
        widget.coreId,
        {..._loadTimeOnly, ..._values},
        saveId: widget.saveId,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Réglage pas enregistré. Réessaie.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resetToDefaults() async {
    if (_stores.isEmpty) return;
    setState(() => _saving = true);
    // Show what the next load will actually use.
    final defaults =
        withCoreOptionDefaults(widget.coreId, const {}) ?? const {};
    final values = {
      for (final o in _options) o.id: defaults[o.id] ?? o.current,
    };
    try {
      await writeCoreSettingsEverywhere(
        _stores,
        widget.coreId,
        // Vide, un jeu reprendrait ceux de sa console : écrits en toutes
        // lettres pour lui.
        widget.saveId == null ? const {} : values,
        saveId: widget.saveId,
      );
      if (!mounted) return;
      setState(() {
        _values = values;
        _loadTimeOnly = {};
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Réglages remis par défaut.')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Réglages pas remis par défaut. Réessaie.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('Réglages de l\'émulateur · ${widget.system}'),
        actions: [
          if (_saving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _WarningBanner(theme: theme),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, style: theme.textTheme.bodyLarge),
                  ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final option in _options)
                        ListTile(
                          title: Text(option.label),
                          subtitle: Text(_values[option.id] ?? option.current),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _saving ? null : () => _pickChoice(option),
                        ),
                    ],
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : _resetToDefaults,
                      icon: const Icon(Icons.settings_backup_restore),
                      label: const Text('Remettre par défaut'),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Cores run in-process, so a bad value can stop a game starting or take the
/// app down with it. Say so before anything is changed.
class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final color = theme.colorScheme.tertiaryContainer;
    return Container(
      width: double.infinity,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: theme.colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Ce sont les réglages techniques de l\'émulateur. Certains '
              'peuvent empêcher un jeu de démarrer, ou fermer l\'appli pendant '
              'qu\'il tourne. Si quelque chose ne va plus, choisis « Remettre '
              'par défaut » en bas.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onTertiaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
