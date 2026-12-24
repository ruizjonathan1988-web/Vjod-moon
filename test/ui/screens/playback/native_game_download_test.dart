// Repartir du lecteur pendant « Téléchargement… » arrête vraiment l'envoi :
// avant, il continuait dans le dos de la personne et le lancement suivant
// prenait le fichier à moitié écrit pour le jeu.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/retro_artwork/retro_artwork_activity_gate.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/playback/local_game_saves.dart';
import 'package:moonfin/playback/native_game_player.dart';
import 'package:moonfin/ui/screens/playback/native_game_player_screen.dart';
// Transitive via path_provider, seulement pour ce faux de test.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

class _FauxServeur extends Mock implements MediaServerClient {}

class _FauxDossiers extends PathProviderPlatform {
  _FauxDossiers(this._racine);

  final Directory _racine;

  @override
  Future<String?> getApplicationSupportPath() async => '${_racine.path}/support';

  @override
  Future<String?> getApplicationCachePath() async => '${_racine.path}/cache';
}

/// Le jeu ne démarre jamais ici : seul l'arrêt est demandé au lecteur.
class _FauxLecteur extends Fake implements NativeGamePlayer {
  @override
  Stream<Map<String, dynamic>> get events => const Stream.empty();

  @override
  Future<void> stop() async {}
}

class _FauxJeux extends LocalDeviceGamesApi {
  _FauxJeux() : super('');

  final List<String> envois = [];
  final List<String> arretes = [];

  /// Créé au téléchargement, pas dans `setUp` : une erreur ne passe pas d'une
  /// zone de test à l'autre, elle y compte comme jamais attrapée.
  late Completer<void> _fin;

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) async =>
      const GameDetail(
        id: 'game1',
        title: 'Jeu',
        system: 'snes',
        core: 'snes',
        fileName: 'game.sfc',
        sizeBytes: 3,
        bios: [],
      );

  @override
  Future<List<int>?> getSave(String gameId, {String kind = 'state'}) async =>
      null;

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) {
    envois.add(destPath);
    _fin = Completer<void>();
    return _fin.future;
  }

  @override
  void cancelRomDownload(String destPath) {
    arretes.add(destPath);
    _fin.completeError(StateError('arrêté'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory racine;
  late _FauxJeux jeux;

  setUp(() async {
    racine = await Directory.systemTemp.createTemp('vjod_lecteur_envoi');
    PathProviderPlatform.instance = _FauxDossiers(racine);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    await GetIt.instance.reset();
    jeux = _FauxJeux();
    final serveur = _FauxServeur();
    when(() => serveur.gamesApi).thenReturn(jeux);
    when(() => serveur.deviceInfo).thenReturn(
      const DeviceInfo(
        id: 'device-1',
        name: 'Test',
        appName: 'VJOD',
        appVersion: '0.0.0',
      ),
    );
    GetIt.instance.registerSingleton<PlaybackArbiter>(PlaybackArbiter());
    GetIt.instance.registerSingleton<MediaServerClient>(serveur);
    GetIt.instance.registerSingleton<RetroArtworkActivityGate>(
      RetroArtworkActivityGate(),
    );
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await racine.delete(recursive: true);
  });

  testWidgets('repartir pendant le téléchargement l\'arrête', (tester) async {
    // macOS embarque ses moteurs : le chemin le plus court vers le
    // téléchargement.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NativeGamePlayerScreen(
            libraryId: 'lib1',
            gameId: 'game1',
            core: 'snes',
            startFresh: true,
            hardwareRenderingEnabled: false,
            player: _FauxLecteur(),
          ),
        ),
      );
      for (var i = 0; i < 150 && jeux.envois.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(jeux.envois, hasLength(1));
      // Pas sous le nom du jeu : un envoi coupé ne se confond pas avec lui.
      expect(jeux.envois.single, endsWith('.part'));
      expect(jeux.arretes, isEmpty);

      await tester.pumpWidget(const SizedBox());
      expect(jeux.arretes, jeux.envois);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
