import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/game_speed.dart';
import 'package:moonfin/util/game_cores.dart';
import 'package:moonfin/util/games/game_weight.dart';

void main() {
  group('petites box : verdict de vitesse', () {
    test('trop peu joué : pas de verdict', () {
      expect(
        gameSpeedVerdict(seconds: 30, frames: 1800, skipped: 0, late: 0, fps: 60),
        isNull,
      );
    });

    test('pleine vitesse sans saut : jouable', () {
      expect(
        gameSpeedVerdict(seconds: 60, frames: 3600, skipped: 20, late: 50, fps: 60),
        GameSpeedVerdict.playable,
      );
    });

    test('pleine vitesse mais beaucoup d\'images sautées : limite', () {
      expect(
        gameSpeedVerdict(seconds: 60, frames: 3600, skipped: 600, late: 900, fps: 60),
        GameSpeedVerdict.limit,
      );
    });

    test('jeu au ralenti : trop lourd', () {
      expect(
        gameSpeedVerdict(seconds: 60, frames: 3000, skipped: 0, late: 3000, fps: 60),
        GameSpeedVerdict.tooHeavy,
      );
    });

    test('plus d\'une image sur trois sautée : trop lourd', () {
      expect(
        gameSpeedVerdict(seconds: 60, frames: 3600, skipped: 1400, late: 2000, fps: 60),
        GameSpeedVerdict.tooHeavy,
      );
    });

    test('cadence PAL (50 images) jugée sur sa propre cadence', () {
      expect(
        gameSpeedVerdict(seconds: 60, frames: 3000, skipped: 0, late: 0, fps: 50),
        GameSpeedVerdict.playable,
      );
    });
  });

  group('petites box : relevés pendant la partie', () {
    test('seuls les moments de vrai jeu comptent', () async {
      var now = DateTime(2026, 12, 18, 18);
      var frames = 0;
      final meter = GameSpeedMeter(
        read: () async => GameSpeedSample(frames: frames, skipped: 0, late: 0, fps: 60),
        clock: () => now,
      );
      await meter.tick(active: true);
      // 30 s en pause (menu ouvert) : rien ne compte.
      now = now.add(const Duration(seconds: 30));
      await meter.tick(active: false);
      // Puis 75 s de jeu à pleine vitesse, relevées toutes les 15 s.
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(seconds: 15));
        frames += 900;
        await meter.tick(active: true);
      }
      // Le premier intervalle après la pause ne compte pas.
      expect(meter.seconds, 60);
      expect(meter.verdict, GameSpeedVerdict.playable);
    });

    test('un menu ouvert puis refermé entre deux relevés ne compte pas', () async {
      var now = DateTime(2026, 12, 18, 18);
      var frames = 0;
      final meter = GameSpeedMeter(
        read: () async => GameSpeedSample(frames: frames, skipped: 0, late: 0, fps: 60),
        clock: () => now,
      );
      await meter.tick(active: true);
      // 10 s de menu dans ces 15 s : le jeu n'est pas lent pour autant.
      meter.interrupt();
      now = now.add(const Duration(seconds: 15));
      frames += 300;
      await meter.tick(active: true);
      expect(meter.seconds, 0);
      for (var i = 0; i < 4; i++) {
        now = now.add(const Duration(seconds: 15));
        frames += 900;
        await meter.tick(active: true);
      }
      expect(meter.seconds, 60);
      expect(meter.verdict, GameSpeedVerdict.playable);
    });

    test('un émulateur qui ne répond pas ne casse rien', () async {
      final meter = GameSpeedMeter(read: () async => null);
      await meter.tick(active: true);
      await meter.tick(active: true);
      expect(meter.seconds, 0);
      expect(meter.verdict, isNull);
    });

    test('compteurs illisibles : rien', () {
      expect(GameSpeedSample.fromMap(null), isNull);
      expect(GameSpeedSample.fromMap({'frames': 10, 'fps': 0}), isNull);
      final s = GameSpeedSample.fromMap({'frames': 10, 'skipped': 2, 'late': 3, 'fps': 59.94})!;
      expect(s.skipped, 2);
      expect(s.fps, closeTo(59.94, 0.001));
    });
  });

  group('petites box : verdicts gardés et affichés', () {
    test('lecture et écriture', () {
      const speeds = {'n64': GameSpeedVerdict.tooHeavy, 'psp': GameSpeedVerdict.playable};
      expect(encodeGameSpeeds(speeds), 'n64=lourd|psp=ok');
      expect(decodeGameSpeeds('n64=lourd|psp=ok|nds=limite|x=inconnu|vide'), {
        'n64': GameSpeedVerdict.tooHeavy,
        'psp': GameSpeedVerdict.playable,
        'nds': GameSpeedVerdict.limit,
      });
      expect(decodeGameSpeeds(''), isEmpty);
    });

    test('une mesure l\'emporte sur l\'estimation', () {
      expect(
        gameSpeedFor('gamecube',
            measured: {'gamecube': GameSpeedVerdict.limit}, tier: GameDeviceTier.light),
        GameSpeedVerdict.limit,
      );
    });

    test('sur petite box sans mesure : GameCube trop lourde, consoles lourdes limites', () {
      expect(gameSpeedFor('gamecube', measured: const {}, tier: GameDeviceTier.light),
          GameSpeedVerdict.tooHeavy);
      for (final core in ['n64', 'psp', 'nds', 'dc']) {
        expect(gameSpeedFor(core, measured: const {}, tier: GameDeviceTier.light),
            GameSpeedVerdict.limit, reason: core);
      }
      expect(gameSpeedFor('snes', measured: const {}, tier: GameDeviceTier.light), isNull);
      expect(gameSpeedFor('psx', measured: const {}, tier: GameDeviceTier.light), isNull);
    });

    test('ailleurs sans mesure : rien à dire', () {
      expect(gameSpeedFor('gamecube', measured: const {}, tier: GameDeviceTier.strong), isNull);
      expect(gameSpeedFor('n64', measured: const {}, tier: GameDeviceTier.normal), isNull);
    });

    test('saut d\'images : plus sur petite box', () {
      expect(autoFrameskipFor(GameDeviceTier.light), 3);
      expect(autoFrameskipFor(GameDeviceTier.normal), 2);
      expect(autoFrameskipFor(GameDeviceTier.strong), 1);
    });

    test('libellés en français', () {
      expect(gameSpeedLabel(GameSpeedVerdict.tooHeavy), 'Trop lourd pour cet appareil');
      expect(gameSpeedShortLabel(GameSpeedVerdict.limit), 'Limite');
    });
  });

  group('petites box : réglages allégés', () {
    test('N64 en résolution d\'origine avec images doublées', () {
      final o = withCoreOptionDefaults('mupen64plus_next',
          {'mupen64plus-43screensize': '960x720'}, tier: GameDeviceTier.light)!;
      expect(o['mupen64plus-43screensize'], '320x240');
      expect(o['mupen64plus-FrameDuping'], 'True');
    });

    test('DS : recompilation et dessin sur un second cœur', () {
      final o = withCoreOptionDefaults('melonds', {'melonds_jit_enable': 'disabled'},
          tier: GameDeviceTier.light)!;
      expect(o['melonds_jit_enable'], 'enabled');
      expect(o['melonds_threaded_renderer'], 'enabled');
      expect(o['melonds_opengl_renderer'], 'disabled');
      // Les réglages tactiles restent.
      expect(o['melonds_touch_mode'], 'Touch');
    });

    test('PSP et Dreamcast sautent des images seulement en cas de retard', () {
      expect(withCoreOptionDefaults('ppsspp', null, tier: GameDeviceTier.light)!['ppsspp_auto_frameskip'],
          'enabled');
      expect(withCoreOptionDefaults('flycast', null, tier: GameDeviceTier.light)!['reicast_frame_skipping'],
          '1');
    });

    test('un appareil normal garde les réglages choisis', () {
      final o = withCoreOptionDefaults('mupen64plus_next',
          {'mupen64plus-43screensize': '960x720'}, tier: GameDeviceTier.normal)!;
      expect(o['mupen64plus-43screensize'], '960x720');
      expect(o.containsKey('mupen64plus-FrameDuping'), isFalse);
    });
  });

  group('petites box : console lourde jamais dans le lecteur web', () {
    test('moteur intégré, cœur téléchargé au premier jeu', () {
      expect(
        resolveNativeGameBackend(
          nativeSelected: false,
          nativeSupported: true,
          emulatorAvailable: true,
          nativeCoreAvailable: false,
          downloadOnDemand: true,
        ),
        isTrue,
      );
      // Une console que le moteur intégré ne connaît pas reste au web.
      expect(
        resolveNativeGameBackend(
          nativeSelected: true,
          nativeSupported: false,
          emulatorAvailable: true,
          nativeCoreAvailable: false,
          downloadOnDemand: true,
        ),
        isFalse,
      );
      // Ailleurs, rien ne change : cœur absent = lecteur web.
      expect(
        resolveNativeGameBackend(
          nativeSelected: true,
          nativeSupported: true,
          emulatorAvailable: true,
          nativeCoreAvailable: false,
        ),
        isFalse,
      );
    });

    test('consoles lourdes', () {
      for (final core in ['n64', 'psp', 'nds', 'dc', 'gamecube']) {
        expect(heavyNativeCore(core), isTrue, reason: core);
      }
      for (final core in ['nes', 'snes', 'psx', 'gba', 'arcade', 'mame']) {
        expect(heavyNativeCore(core), isFalse, reason: core);
      }
    });
  });

  group('jeu rangé dans la mauvaise console', () {
    const mo = 1024 * 1024;
    test('un disque de 1,8 Go dans le dossier PS1 : sûrement un jeu PS2', () {
      final m = misfiledGameMessage(
        core: 'psx',
        fileName: 'Legend of Spyro, The - A New Beginning (Europe).chd',
        sizeBytes: 1800 * mo,
      );
      expect(m, contains('PS2'));
    });

    test('un vrai disque PS1 passe', () {
      expect(misfiledGameMessage(core: 'psx', fileName: 'Spyro.chd', sizeBytes: 450 * mo), isNull);
      expect(misfiledGameMessage(core: 'psx', fileName: 'Spyro.bin', sizeBytes: 700 * mo), isNull);
    });

    test('plusieurs disques ensemble ou autre console : rien', () {
      expect(misfiledGameMessage(core: 'psx', fileName: 'FF7.zip', sizeBytes: 2000 * mo), isNull);
      expect(misfiledGameMessage(core: 'psx', fileName: 'FF7.m3u', sizeBytes: 2000 * mo), isNull);
      expect(misfiledGameMessage(core: 'psp', fileName: 'GoW.iso', sizeBytes: 1600 * mo), isNull);
    });
  });

  group('image plus jolie', () {
    test('consoles 3D lissées, consoles 2D nettes', () {
      for (final core in ['psx', 'n64', 'psp', 'dc', 'gamecube']) {
        expect(smoothGameDisplay(core), isTrue, reason: core);
      }
      for (final core in ['nes', 'snes', 'gba', 'gb', 'segaMD', 'arcade', 'nds', 'inconnue']) {
        expect(smoothGameDisplay(core), isFalse, reason: core);
      }
    });

    test('PS1 sans trame par défaut, mais un choix enregistré l\'emporte', () {
      expect(withCoreOptionDefaults('pcsx_rearmed', null, tier: GameDeviceTier.normal)!['pcsx_rearmed_dithering'],
          'disabled');
      expect(
          withCoreOptionDefaults('pcsx_rearmed', {'pcsx_rearmed_dithering': 'enabled'},
              tier: GameDeviceTier.light)!['pcsx_rearmed_dithering'],
          'enabled');
    });
  });
}

