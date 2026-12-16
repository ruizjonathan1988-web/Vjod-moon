// VJOD 5.48 : prépare un jeu sur l'appareil et l'ouvre dans l'émulateur
// installé (Dolphin, PPSSPP, melonDS, Flycast). Le jeu est gardé : la partie
// suivante démarre tout de suite. Au retour dans VJOD, l'écran se ferme.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:server_core/server_core.dart';

import '../../../playback/game_archive.dart';
import '../../../util/game_library.dart';
import '../../../util/game_storage.dart';
import '../../../util/games/external_emulators.dart';
import '../../../util/games/game_keep.dart';
import '../../widgets/vjod/vjod_widgets.dart';

class ExternalGameLaunchScreen extends StatefulWidget {
  const ExternalGameLaunchScreen({
    super.key,
    required this.libraryId,
    required this.gameId,
    required this.title,
    required this.emulator,
    required this.package,
    this.onUseBuiltIn,
  });

  final String libraryId;
  final String gameId;
  final String title;
  final ExternalEmulator emulator;
  final String package;

  /// Le jeu ne peut pas s'ouvrir ailleurs (plusieurs fichiers) : jouer dans
  /// VJOD à la place.
  final VoidCallback? onUseBuiltIn;

  @override
  State<ExternalGameLaunchScreen> createState() => _ExternalGameLaunchScreenState();
}

class _ExternalGameLaunchScreenState extends State<ExternalGameLaunchScreen> with WidgetsBindingObserver {
  String _status = 'Préparation…';
  double? _progress;
  String? _error;
  bool _launched = false;
  bool _multiFile = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_run());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // De retour de l'émulateur : la fiche du jeu reprend la main.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _launched && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _run() async {
    setState(() {
      _error = null;
      _status = 'Préparation…';
      _progress = null;
    });
    try {
      final path = await _prepare();
      if (!mounted || path == null) return;
      if (!externalCanOpen(path)) {
        setState(() {
          _multiFile = true;
          _error = 'Ce jeu est fait de plusieurs fichiers : ${widget.emulator.name} ne peut pas l\'ouvrir depuis VJOD. Il se lance dans VJOD.';
        });
        return;
      }
      setState(() => _status = 'Ouverture dans ${widget.emulator.name}…');
      final ok = await ExternalEmulators.launch(widget.emulator, widget.package, path);
      if (!mounted) return;
      if (!ok) {
        setState(() => _error = '${widget.emulator.name} n\'a pas pu ouvrir le jeu. Mets-le à jour, ou choisis l\'émulateur intégré dans Réglages › Émulateurs.');
        return;
      }
      setState(() {
        _launched = true;
        _status = 'Bon jeu dans ${widget.emulator.name} !';
      });
    } on GameArchiveException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('[Émulateur installé] $e');
      if (mounted) setState(() => _error = 'Le jeu n\'a pas pu être préparé. Vérifie la connexion et réessaie.');
    }
  }

  /// Le fichier à ouvrir, téléchargé et décompressé une seule fois.
  Future<String?> _prepare() async {
    final games = gamesApiForLibrary(widget.libraryId);
    if (games == null) {
      setState(() => _error = 'Ce serveur ne gère pas les jeux.');
      return null;
    }
    final dir = await GameStorage.romDir(widget.libraryId, widget.gameId);
    final reused = await reusableGameExtraction(dir);
    if (reused != null) {
      await markGameUsed(dir);
      return reused;
    }
    final detail = await games.getGame(widget.libraryId, widget.gameId);
    if (detail == null) {
      setState(() => _error = 'Jeu introuvable.');
      return null;
    }
    await GameStorage.writeMeta(dir, detail.title, detail.system);
    final String name;
    try {
      name = sanitizeDownloadFileName(detail.fileName);
    } on FormatException {
      setState(() => _error = 'Le nom du fichier de ce jeu n\'est pas valide.');
      return null;
    }
    final rom = File(p.join(dir.path, name));
    if (!await rom.exists() || await File('${rom.path}.part').exists()) {
      // Place d'abord : les jeux les plus anciens partent si besoin.
      await trimKeptGames(keep: dir);
      if (!mounted) return null;
      setState(() => _status = 'Téléchargement…');
      final part = File('${rom.path}.part');
      await part.writeAsString('');
      await games.downloadRom(
        widget.libraryId,
        widget.gameId,
        rom.path,
        onProgress: (received, total) {
          if (mounted && total > 0) setState(() => _progress = received / total);
        },
      );
      await part.delete();
    }
    if (!mounted) return null;
    setState(() {
      _status = 'Préparation…';
      _progress = null;
    });
    String path = rom.path;
    if (await _isZip(rom)) {
      final extracted = await extractGameArchive(rom, dir, removeArchive: true);
      if (extracted == null) {
        setState(() => _error = 'L\'archive de ce jeu est vide.');
        return null;
      }
      path = extracted;
    }
    await markGameUsed(dir);
    return path;
  }

  static Future<bool> _isZip(File f) async {
    final h = await f.open();
    try {
      final s = await h.read(4);
      return s.length == 4 && s[0] == 0x50 && s[1] == 0x4B && s[2] == 0x03 && s[3] == 0x04;
    } finally {
      await h.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      backgroundColor: vjodPage,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.title.toUpperCase(), maxLines: 2, overflow: TextOverflow.ellipsis, style: vjodDisplay(34)),
                  const SizedBox(height: 6),
                  Text('avec ${widget.emulator.name}', style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16)),
                  const SizedBox(height: 28),
                  if (error == null) ...[
                    Text(_status, style: TextStyle(color: vjodInk, fontSize: 17, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: _launched ? 1 : _progress,
                        minHeight: 5,
                        backgroundColor: const Color(0xFF2A2A2D),
                        valueColor: AlwaysStoppedAnimation(vjodInk),
                      ),
                    ),
                  ] else
                    Text(error, style: TextStyle(color: vjodInk, fontSize: 16, height: 1.35)),
                  const SizedBox(height: 28),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      if (error != null && _multiFile && widget.onUseBuiltIn != null)
                        VjodFocusable(
                          autofocus: true,
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onUseBuiltIn!();
                          },
                          builder: (context, focused) => VjodButton(
                            label: 'Jouer dans VJOD',
                            icon: Icons.play_arrow_rounded,
                            light: true,
                            ringed: focused,
                            onTap: () {
                              Navigator.of(context).pop();
                              widget.onUseBuiltIn!();
                            },
                          ),
                        )
                      else if (error != null)
                        VjodFocusable(
                          autofocus: true,
                          onTap: _run,
                          builder: (context, focused) => VjodButton(
                            label: 'Réessayer',
                            icon: Icons.refresh_rounded,
                            light: true,
                            ringed: focused,
                            onTap: _run,
                          ),
                        ),
                      VjodFocusable(
                        autofocus: error == null,
                        onTap: () => Navigator.of(context).maybePop(),
                        builder: (context, focused) => VjodButton(
                          label: _launched ? 'Fermer' : 'Annuler',
                          ringed: focused,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
