import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/iptv_exo_policy.dart';
import 'package:moonfin/playback/media3_fallback.dart';
import 'package:moonfin/util/vjod_build.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('IPTV : ExoPlayer n\'est quitté pour mpv que quand il est en cause', () {
    test('démarrage lent sans erreur : on reste sur ExoPlayer, avec le même temps que mpv', () {
      expect(IptvExoPolicy.firstPictureWait, const Duration(seconds: 60));
      // 25 s, 45 s, 59 s sans image et sans son : Ma TV cherche encore une source.
      for (final s in [25, 45, 59]) {
        expect(
          IptvExoPolicy.onNoPicture(onExo: true, waited: Duration(seconds: s)),
          IptvStep.wait,
          reason: '$s s sans image',
        );
      }
      // Au bout du même temps que mpv : le message clair, pas mpv.
      expect(IptvExoPolicy.onNoPicture(onExo: true, waited: const Duration(seconds: 60)), IptvStep.giveUp);
      expect(IptvExoPolicy.onNoPicture(onExo: false, waited: const Duration(seconds: 60)), IptvStep.giveUp);
      // Le serveur qui attend sans fin, peu de données : pas de mpv avant l'image.
      expect(
        IptvExoPolicy.onExoStall(picture: false, bufferedAhead: const Duration(seconds: 2), retried: false),
        IptvStep.wait,
      );
    });

    test('ExoPlayer qui joue le son sans image : mpv', () {
      expect(
        IptvExoPolicy.onNoPicture(onExo: true, waited: const Duration(seconds: 12), soundFor: const Duration(seconds: 8)),
        IptvStep.toMpv,
      );
      expect(
        IptvExoPolicy.onNoPicture(onExo: true, waited: const Duration(seconds: 12), soundFor: const Duration(seconds: 2)),
        IptvStep.wait,
      );
      // mpv n'a rien vers quoi basculer.
      expect(
        IptvExoPolicy.onNoPicture(onExo: false, waited: const Duration(seconds: 12), soundFor: const Duration(seconds: 8)),
        IptvStep.wait,
      );
    });

    test('erreur de décodage d\'ExoPlayer : mpv tout de suite', () {
      final decode = IptvExoPolicy.classify({'event': 'error', 'errorCodeName': 'ERROR_CODE_DECODING_FAILED'});
      expect(decode, ExoTrouble.exo);
      expect(IptvExoPolicy.onExoError(decode, retried: false), IptvStep.toMpv);
      for (final name in [
        'ERROR_CODE_DECODER_INIT_FAILED',
        'ERROR_CODE_DECODING_FORMAT_UNSUPPORTED',
        'ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES',
        'ERROR_CODE_AUDIO_TRACK_INIT_FAILED',
        'ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED',
        'ERROR_CODE_IO_CLEARTEXT_NOT_PERMITTED',
      ]) {
        expect(IptvExoPolicy.classify({'errorCodeName': name}), ExoTrouble.exo, reason: name);
      }
      for (final kind in ['unsupported_video', 'unsupported_audio', 'unsupported_container', 'playback_stalled']) {
        expect(IptvExoPolicy.classify({'event': 'playerError', 'kind': kind}), ExoTrouble.exo, reason: kind);
      }
      expect(IptvExoPolicy.classify({'code': 4001}), ExoTrouble.exo);
    });

    test('erreur de la source (réseau, HTTP) : ExoPlayer rouvert une fois, puis le message, jamais mpv', () {
      for (final name in [
        'ERROR_CODE_IO_BAD_HTTP_STATUS',
        'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED',
        'ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT',
        'ERROR_CODE_IO_FILE_NOT_FOUND',
      ]) {
        expect(IptvExoPolicy.classify({'errorCodeName': name}), ExoTrouble.source, reason: name);
      }
      expect(IptvExoPolicy.classify({'code': 2004}), ExoTrouble.source);
      expect(IptvExoPolicy.onExoError(ExoTrouble.source, retried: false), IptvStep.retryExo);
      expect(IptvExoPolicy.onExoError(ExoTrouble.source, retried: true), IptvStep.giveUp);
    });

    test('erreur qui ne dit rien : une fois de plus, puis mpv (comme avant)', () {
      expect(IptvExoPolicy.classify({'message': 'boum'}), ExoTrouble.unknown);
      expect(IptvExoPolicy.classify({'errorCodeName': 'ERROR_CODE_IO_UNSPECIFIED'}), ExoTrouble.unknown);
      expect(IptvExoPolicy.onExoError(ExoTrouble.unknown, retried: false), IptvStep.retryExo);
      expect(IptvExoPolicy.onExoError(ExoTrouble.unknown, retried: true), IptvStep.toMpv);
    });

    test('attente sans fin pendant le film : mpv seulement si ExoPlayer a les données', () {
      expect(
        IptvExoPolicy.onExoStall(picture: true, bufferedAhead: const Duration(seconds: 15), retried: false),
        IptvStep.toMpv,
      );
      expect(
        IptvExoPolicy.onExoStall(picture: false, bufferedAhead: const Duration(seconds: 15), retried: false),
        IptvStep.toMpv,
      );
      expect(
        IptvExoPolicy.onExoStall(picture: true, bufferedAhead: const Duration(seconds: 1), retried: false),
        IptvStep.retryExo,
      );
      expect(
        IptvExoPolicy.onExoStall(picture: true, bufferedAhead: const Duration(seconds: 1), retried: true),
        IptvStep.toMpv,
      );
    });
  });

  group('IPTV : après un plantage d\'ExoPlayer, « Auto » le réessaie', () {
    const day = 24 * 3600 * 1000;
    final now = DateTime(2026, 12, 12).millisecondsSinceEpoch;

    test('plantage récent, même version : mpv', () {
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: now - day,
          crashedVersion: '5.25',
          nowMs: now,
          currentVersion: '5.25',
        ),
        isTrue,
      );
    });

    test('plantage de plus de 3 jours : Auto réessaie ExoPlayer', () {
      expect(Media3Fallback.iptvRetryAfter, const Duration(days: 3));
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: now - 3 * day - 1,
          crashedVersion: '5.25',
          nowMs: now,
          currentVersion: '5.25',
        ),
        isFalse,
      );
    });

    test('nouvelle version de VJOD, ou plantage noté sans date (ancienne version) : Auto réessaie', () {
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: now - day,
          crashedVersion: '5.24',
          nowMs: now,
          currentVersion: '5.25',
        ),
        isFalse,
      );
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: null,
          crashedVersion: null,
          nowMs: now,
          currentVersion: '5.25',
        ),
        isFalse,
      );
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: false,
          crashedAtMs: now,
          crashedVersion: '5.25',
          nowMs: now,
          currentVersion: '5.25',
        ),
        isFalse,
      );
    });

    test('un nouveau plantage est noté avec sa date et sa version : 3 jours de mpv, pas de boucle', () async {
      SharedPreferences.setMockInitialValues({Media3Fallback.iptvAvoidKey: true});
      final f = Media3Fallback.instance;
      await f.load();
      expect(f.iptvAvoidsExo, isFalse, reason: 'ancien plantage sans date : on réessaie');
      await f.playing(Media3Fallback.iptvMark);
      expect(
        await f.afterExit({'reason': 'native crash', 'state': 'hc=media3-main route=/player/iptv'}),
        'IPTV',
      );
      expect(f.iptvAvoidsExo, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(Media3Fallback.iptvAvoidVersionKey), VjodBuild.version);
      expect(prefs.getInt(Media3Fallback.iptvAvoidAtKey), isNotNull);
      await f.load();
      expect(f.iptvAvoidsExo, isTrue, reason: 'retenu après un redémarrage');
    });

    test('deuxième plantage sous la même version : mpv jusqu\'à la version suivante, plus d\'essai tous les 3 jours', () {
      expect(Media3Fallback.iptvCrashesForVersion, 2);
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: now - 30 * day,
          crashedVersion: '5.65',
          nowMs: now,
          currentVersion: '5.65',
          crashes: 2,
        ),
        isTrue,
      );
      // Une seule fois : l'essai au bout de 3 jours reste.
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: now - 3 * day - 1,
          crashedVersion: '5.65',
          nowMs: now,
          currentVersion: '5.65',
          crashes: 1,
        ),
        isFalse,
      );
      // Nouvelle version : on réessaie, même après deux plantages.
      expect(
        Media3Fallback.iptvStillAvoided(
          crashed: true,
          crashedAtMs: now - day,
          crashedVersion: '5.65',
          nowMs: now,
          currentVersion: '5.66',
          crashes: 2,
        ),
        isFalse,
      );
    });

    test('le compte des plantages IPTV repart à 1 avec une nouvelle version', () {
      expect(
        Media3Fallback.nextIptvCrashCount(previousCount: null, previousVersion: null, currentVersion: '5.65'),
        1,
      );
      expect(
        Media3Fallback.nextIptvCrashCount(previousCount: 1, previousVersion: '5.65', currentVersion: '5.65'),
        2,
      );
      expect(
        Media3Fallback.nextIptvCrashCount(previousCount: 3, previousVersion: '5.64', currentVersion: '5.65'),
        1,
      );
    });

    test('deux plantages notés de suite : retenu même au-delà de 3 jours', () async {
      SharedPreferences.setMockInitialValues({});
      final f = Media3Fallback.instance;
      await f.load();
      const exit = {'reason': 'native crash', 'state': 'hc=media3-main route=/player/iptv'};
      expect(await f.afterExit(exit), 'IPTV');
      expect(await f.afterExit(exit), 'IPTV');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(Media3Fallback.iptvAvoidCountKey), 2);
      // Le premier plantage date d'il y a 10 jours : l'attente seule ne suffit plus.
      await prefs.setInt(
        Media3Fallback.iptvAvoidAtKey,
        DateTime.now().subtract(const Duration(days: 10)).millisecondsSinceEpoch,
      );
      await f.load();
      expect(f.iptvAvoidsExo, isTrue);
    });
  });
}
