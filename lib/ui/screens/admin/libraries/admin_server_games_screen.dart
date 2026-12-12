import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../../util/game_library.dart';
import '../../../../util/games/server_games_setup.dart';
import '../widgets/admin_form_styles.dart';
import '../widgets/filesystem_browser.dart';
import 'library_options_defaults.dart';

/// « Jeux du serveur » (administrateur) : choisir le dossier des jeux, créer
/// la médiathèque « Contenu mixte », la cocher dans Moonbase et lancer
/// l'analyse, sans passer par le tableau de bord de Jellyfin.
///
/// Rien ici ne redémarre Jellyfin ni ne met à jour un plugin : tout passe par
/// l'API des médiathèques et la configuration de Moonbase.
class AdminServerGamesScreen extends StatefulWidget {
  const AdminServerGamesScreen({super.key, this.setup});

  /// Pour les tests ; sinon construit depuis le client du serveur.
  final ServerGamesSetup? setup;

  @override
  State<AdminServerGamesScreen> createState() => _AdminServerGamesScreenState();
}

class _AdminServerGamesScreenState extends State<AdminServerGamesScreen> {
  late final ServerGamesSetup _setup =
      widget.setup ?? ServerGamesSetup.of(GetIt.instance<MediaServerClient>());

  bool _loading = true;
  String? _loadError;
  bool _moonbase = false;
  Map<String, dynamic> _config = const {};
  List<VirtualFolderInfo> _folders = const [];

  bool _browsing = false;
  String? _path;
  List<String>? _consoles;
  String? _consolesError;
  final _name = TextEditingController(text: defaultServerGamesLibraryName);

  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final moonbase = await _setup.moonbaseInstalled();
      final folders = await _setup.libraries.getVirtualFolders();
      final config = moonbase
          ? await _setup.readMoonbaseConfig()
          : const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _moonbase = moonbase;
        _folders = folders;
        _config = config;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e is ServerGamesSetupException
            ? e.message
            : 'Le serveur ne répond pas. Réessaie dans un instant.';
        _loading = false;
      });
    }
  }

  void _say(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _messageIsError = error;
    });
  }

  /// La liste des bibliothèques de jeux de l'appli suit le serveur.
  void _refreshRegistry() {
    if (GetIt.instance.isRegistered<GameLibraryRegistry>()) {
      GetIt.instance<GameLibraryRegistry>().refresh();
    }
  }

  Future<void> _pick(String path) async {
    setState(() {
      _path = path;
      _browsing = false;
      _consoles = null;
      _consolesError = null;
      _message = null;
    });
    try {
      final entries = await _setup.environment.getDirectoryContents(
        path,
        includeFiles: false,
        includeDirectories: true,
      );
      if (!mounted || _path != path) return;
      setState(() => _consoles = consoleFolderNames(entries));
    } catch (_) {
      if (!mounted || _path != path) return;
      setState(() => _consolesError = 'Impossible de lire ce dossier.');
    }
  }

  Future<void> _setUp() async {
    final path = _path;
    if (path == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      // Les réglages d'une nouvelle médiathèque, comme « Ajouter » le fait.
      final available = await _setup.libraries
          .getAvailableLibraryOptions(null)
          .catchError((_) => <String, dynamic>{});
      final result = await _setup.setUp(
        path: path,
        name: _name.text,
        libraryOptions: newLibraryOptions(available),
      );
      _refreshRegistry();
      await _load();
      _say(
        '${result.created ? 'Médiathèque « ${result.library.name} » créée' : 'Dossier ajouté à « ${result.library.name} »'}, '
        'cochée dans Moonbase et analyse lancée. Les jeux arrivent d\'ici '
        'quelques minutes.',
      );
    } on ServerGamesSetupException catch (e) {
      _say(e.message, error: true);
    } catch (_) {
      _say(
        'Le serveur a refusé la demande. Vérifie que ton compte est '
        'administrateur, puis réessaie.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(VirtualFolderInfo folder, bool marked) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _setup.setGameLibrary(folder.itemId, marked: marked);
      _refreshRegistry();
      await _load();
      _say(
        marked
            ? '« ${folder.name} » est maintenant une bibliothèque de jeux.'
            : '« ${folder.name} » n\'est plus une bibliothèque de jeux.',
      );
    } catch (e) {
      _say(
        e is ServerGamesSetupException
            ? e.message
            : 'Moonbase n\'a pas accepté le changement.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan(VirtualFolderInfo folder) async {
    try {
      await _setup.scan(folder.itemId);
      _say('Analyse de « ${folder.name} » lancée.');
    } catch (_) {
      _say('L\'analyse n\'a pas pu être lancée.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom + 32;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 20, 16, bottom),
      children: [
        adminScreenHeader(
          context,
          title: 'Jeux du serveur',
          subtitle: 'Dossier des jeux, médiathèque et Moonbase, au même endroit',
          icon: gameLibraryIcon,
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_loadError != null)
          _error(context, _loadError!)
        else ...[
          if (!_moonbase) _noMoonbase(context),
          if (_message != null) _banner(context),
          ..._setupSection(context),
          ..._librariesSection(context),
        ],
      ],
    );
  }

  Widget _error(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        Text(text, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton.tonal(onPressed: _load, child: const Text('Réessayer')),
      ],
    ),
  );

  Widget _noMoonbase(BuildContext context) => adminListCard(
    margin: const EdgeInsets.only(bottom: 12),
    child: const ListTile(
      leading: Icon(Icons.extension_off_outlined),
      title: Text('Moonbase n\'est pas installé sur le serveur'),
      subtitle: Text(
        'Sans ce plugin, le serveur ne propose pas de jeux. VJOD ne '
        'l\'installe pas lui-même.',
      ),
    ),
  );

  Widget _banner(BuildContext context) => adminListCard(
    margin: const EdgeInsets.only(bottom: 12),
    child: ListTile(
      leading: Icon(
        _messageIsError ? Icons.error_outline : Icons.check_circle_outline,
        color: _messageIsError ? Colors.redAccent : AppColorScheme.accent,
      ),
      title: Text(_message!),
    ),
  );

  List<Widget> _setupSection(BuildContext context) {
    final muted = AppColorScheme.onSurface.withValues(alpha: 0.6);
    final path = _path;
    return [
      adminSectionLabel(
        context,
        'Ajouter un dossier de jeux',
        icon: Icons.create_new_folder_outlined,
      ),
      adminListCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Choisis le dossier « Jeux » de la seedbox : un sous-dossier '
                'par console (snes, psx, gba…). Il doit déjà exister : '
                'Jellyfin ne sait pas créer de dossier.',
                style: TextStyle(fontSize: 13, color: muted),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      path ?? 'Aucun dossier choisi',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _browsing = !_browsing),
                    icon: Icon(_browsing ? Icons.close : Icons.folder_open),
                    label: Text(_browsing ? 'Fermer' : 'Choisir le dossier'),
                  ),
                ],
              ),
              if (_browsing)
                SizedBox(
                  height: 340,
                  child: FilesystemBrowser(
                    initialPath: path,
                    onPathSelected: _pick,
                  ),
                ),
              if (path != null && !_browsing) ...[
                const SizedBox(height: 8),
                _consolesView(muted),
                const SizedBox(height: 12),
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Nom de la médiathèque',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy || !_moonbase ? null : _setUp,
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: const Text('Mettre en place'),
                ),
                const SizedBox(height: 6),
                Text(
                  'Crée la médiathèque (Contenu mixte), la coche dans '
                  'Moonbase et lance l\'analyse. Aucun redémarrage.',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  Widget _consolesView(Color muted) {
    if (_consolesError != null) {
      return Text(_consolesError!, style: TextStyle(color: muted));
    }
    final consoles = _consoles;
    if (consoles == null) return const LinearProgressIndicator();
    if (consoles.isEmpty) {
      return Text(
        'Ce dossier n\'a pas de sous-dossier. Range les jeux dans un '
        'dossier par console.',
        style: TextStyle(color: muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          consoles.length == 1
              ? '1 dossier de console :'
              : '${consoles.length} dossiers de console :',
          style: TextStyle(fontSize: 13, color: muted),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final name in consoles)
              Chip(label: Text(name), visualDensity: VisualDensity.compact),
          ],
        ),
      ],
    );
  }

  List<Widget> _librariesSection(BuildContext context) {
    final auto = configuredGameLibraryIds(_config).isEmpty;
    final enabled = moonbaseGamesEnabled(_config);
    return [
      adminSectionLabel(
        context,
        'Bibliothèques de jeux',
        icon: Icons.sports_esports_outlined,
      ),
      if (_moonbase && !enabled)
        adminListCard(
          margin: const EdgeInsets.only(bottom: 8),
          child: const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Les jeux sont désactivés dans Moonbase'),
            subtitle: Text('Cocher une médiathèque les active.'),
          ),
        ),
      if (_folders.isEmpty)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Aucune médiathèque sur le serveur.'),
        )
      else
        adminGlassGroup(
          context,
          children: [
            for (final folder in _folders)
              Row(
                children: [
                  Expanded(
                    child: adminSwitchRow(
                      title: folder.name,
                      subtitle: folder.locations.isEmpty
                          ? null
                          : folder.locations.join('\n'),
                      value: isMarkedGameLibrary(
                        _config,
                        _folders,
                        folder.itemId,
                      ),
                      onChanged: !_moonbase || _busy || folder.itemId.isEmpty
                          ? (_) {}
                          : (v) => _toggle(folder, v),
                    ),
                  ),
                  if (isMarkedGameLibrary(_config, _folders, folder.itemId))
                    IconButton(
                      tooltip: 'Analyser',
                      icon: const Icon(Icons.refresh),
                      onPressed: _busy ? null : () => _scan(folder),
                    ),
                ],
              ),
          ],
        ),
      if (_moonbase && auto)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Text(
            'Aucune médiathèque cochée : Moonbase prend celles dont le nom '
            'contient « game », « rom » ou « emulat ».',
            style: TextStyle(
              fontSize: 12,
              color: AppColorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ),
    ];
  }
}
