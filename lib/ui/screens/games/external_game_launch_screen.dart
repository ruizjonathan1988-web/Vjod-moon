// VJOD 5.48 : prépare un jeu sur l'appareil et l'ouvre dans l'émulateur
// installé (Dolphin, PPSSPP, melonDS, Flycast). Le jeu est gardé : la partie
// suivante démarre tout de suite. Au retour dans VJOD, l'écran se ferme.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../util/games/external_emulators.dart';
import '../../../util/games/game_download.dart';
import '../../../util/games/game_ready.dart';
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
  bool _instant = false;

  /// Le jeu est en train d'arriver : partir l'arrête.
  bool _preparing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_run());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_preparing) GameReady.cancel(widget.libraryId, widget.gameId);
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
    final progress = GameReady.progressOf(widget.libraryId, widget.gameId);
    void onProgress() {
      final v = progress.value;
      if (!mounted || v == null) return;
      setState(() {
        _status = 'Téléchargement…';
        _progress = v < 0 ? null : v;
      });
    }

    progress.addListener(onProgress);
    try {
      // VJOD 5.49 : un jeu déjà sur l'appareil part tout de suite, sans
      // écran d'attente (juste le titre le temps que l'émulateur s'ouvre).
      final ready = await GameReady.readyPath(widget.libraryId, widget.gameId);
      if (!mounted) return;
      setState(() => _instant = ready != null);
      _preparing = true;
      final path = await GameReady.prepare(widget.libraryId, widget.gameId);
      _preparing = false;
      if (!mounted) return;
      if (!externalCanOpen(path)) {
        setState(() {
          _instant = false;
          _multiFile = true;
          _error = 'Ce jeu est fait de plusieurs fichiers : ${widget.emulator.name} ne peut pas l\'ouvrir depuis VJOD. Il se lance dans VJOD.';
        });
        return;
      }
      setState(() => _status = 'Ouverture dans ${widget.emulator.name}…');
      final ok = await ExternalEmulators.launch(widget.emulator, widget.package, path);
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _instant = false;
          _error = '${widget.emulator.name} n\'a pas pu ouvrir le jeu. Mets-le à jour, ou choisis l\'émulateur intégré dans Réglages › Émulateurs.';
        });
        return;
      }
      setState(() {
        _launched = true;
        _status = 'Bon jeu dans ${widget.emulator.name} !';
      });
    } on GameDownloadCancelled {
      return; // « Annuler » : l'écran se ferme.
    } on GameReadyException catch (e) {
      if (mounted) setState(() { _instant = false; _error = e.message; });
    } catch (e) {
      debugPrint('[Émulateur installé] $e');
      if (mounted) {
        setState(() {
          _instant = false;
          _error = 'Le jeu n\'a pas pu être préparé. Vérifie la connexion et réessaie.';
        });
      }
    } finally {
      _preparing = false;
      progress.removeListener(onProgress);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (_instant && error == null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              widget.title.toUpperCase(),
              textAlign: TextAlign.center,
              maxLines: 3,
              style: vjodDisplay(40),
            ),
          ),
        ),
      );
    }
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
