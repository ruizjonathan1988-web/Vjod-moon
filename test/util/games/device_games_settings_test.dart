import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:moonfin/util/games/device_games_access.dart';
import 'package:moonfin/util/games/device_games_settings.dart';

const _appId = 'org.moonfin.androidtv';
const _internal = '/storage/emulated/0';
const _usb = '/storage/1A2B-3C4D';
const _internalAppDir = '$_internal/Android/data/$_appId/files';
const _usbAppDir = '$_usb/Android/data/$_appId/files';

DeviceGamesFolderSuggestion _suggestion(
  String root,
  String label, {
  bool exists = false,
  bool removable = false,
}) => DeviceGamesFolderSuggestion(
  path: '$root/Jeux',
  volumeRoot: root,
  label: label,
  exists: exists,
  removable: removable,
);

List<DeviceGamesFolderOption> _androidOptions({
  bool internalShared = false,
  bool usbShared = false,
  Set<String> existing = const {},
  DeviceGamesPlatform platform = DeviceGamesPlatform.androidTv,
}) => buildDeviceGamesFolderOptions(
  platform: platform,
  suggestions: [
    _suggestion(_internal, 'Mémoire de l\'appareil', exists: internalShared),
    _suggestion(_usb, 'Clé USB SanDisk', exists: usbShared, removable: true),
  ],
  appDirs: const [_internalAppDir, _usbAppDir],
  exists: existing.contains,
);

LocalGame _game(String system, String title) => LocalGame(
  id: LocalGame.idFor('/roms/$system/$title'),
  path: '/roms/$system/$title',
  title: title,
  fileName: title,
  system: system,
  sizeBytes: 1,
  modified: DateTime(2026),
);

void main() {
  group('Plateforme', () {
    test('Android TV, téléphone, ordinateur et le reste', () {
      expect(
        deviceGamesPlatformFrom(isAndroid: true, isTv: true, isDesktop: false),
        DeviceGamesPlatform.androidTv,
      );
      expect(
        deviceGamesPlatformFrom(isAndroid: true, isTv: false, isDesktop: false),
        DeviceGamesPlatform.androidMobile,
      );
      expect(
        deviceGamesPlatformFrom(isAndroid: false, isTv: false, isDesktop: true),
        DeviceGamesPlatform.desktop,
      );
      expect(
        deviceGamesPlatformFrom(isAndroid: false, isTv: true, isDesktop: false),
        DeviceGamesPlatform.unsupported,
      );
    });

    test('« Choisir un autre dossier… » seulement sur téléphone et ordinateur',
        () {
      expect(deviceGamesCanPickFolder(DeviceGamesPlatform.androidMobile), true);
      expect(deviceGamesCanPickFolder(DeviceGamesPlatform.desktop), true);
      expect(deviceGamesCanPickFolder(DeviceGamesPlatform.androidTv), false);
      expect(deviceGamesCanPickFolder(DeviceGamesPlatform.unsupported), false);
    });
  });

  group('Dossier de VJOD sur un volume', () {
    test('l\'identifiant de l\'appli se lit dans le chemin', () {
      expect(deviceGamesAppIdFromAppDir(_usbAppDir), _appId);
      expect(deviceGamesAppIdFromAppDir('/storage/1A2B-3C4D/Jeux'), isNull);
    });

    test('le dossier Jeux est dans files', () {
      expect(deviceGamesAppFolderPath(_usbAppDir), '$_usbAppDir/Jeux');
    });

    test('les libellés prennent le bon article', () {
      expect(
        deviceGamesAppFolderLabel('Clé USB SanDisk'),
        'Dossier de VJOD sur la clé USB SanDisk (sans autorisation)',
      );
      expect(
        deviceGamesAppFolderLabel('Mémoire de l\'appareil'),
        'Dossier de VJOD sur la mémoire de l\'appareil (sans autorisation)',
      );
      expect(
        deviceGamesAppFolderLabel('Stockage interne'),
        'Dossier de VJOD sur le stockage interne (sans autorisation)',
      );
    });

    test('la phrase explique comment le remplir depuis un ordinateur', () {
      final hint = deviceGamesAppFolderHint(appId: _appId, removable: true);
      expect(hint, startsWith('À remplir depuis un ordinateur : branche la clé'));
      expect(hint, contains('Android › data › $_appId › files › Jeux'));
      expect(
        deviceGamesAppFolderHint(appId: _appId, removable: false),
        contains('branche l\'appareil'),
      );
    });

    test('aucun texte ne parle d\'ADB', () {
      for (final text in [
        deviceGamesAppFolderHint(appId: _appId, removable: true),
        deviceGamesAppFolderHint(appId: _appId, removable: false),
        deviceGamesNoAccessExplanation,
      ]) {
        expect(text.toLowerCase(), isNot(contains('adb')));
      }
    });
  });

  group('Options proposées', () {
    test('Android : dossiers Jeux partagés, puis dossiers de VJOD', () {
      final options = _androidOptions(existing: {'$_usbAppDir/Jeux'});
      expect(options.map((o) => o.kind), [
        DeviceGamesFolderKind.shared,
        DeviceGamesFolderKind.shared,
        DeviceGamesFolderKind.appFolder,
        DeviceGamesFolderKind.appFolder,
      ]);
      expect(options[0].label, 'Mémoire de l\'appareil — Jeux');
      expect(options[1].label, 'Clé USB SanDisk — Jeux');
      expect(options[0].needsAccess, isTrue);

      final usbOwn = options[3];
      expect(usbOwn.path, '$_usbAppDir/Jeux');
      expect(usbOwn.parent, _usbAppDir);
      expect(usbOwn.exists, isTrue);
      expect(usbOwn.removable, isTrue);
      expect(usbOwn.needsAccess, isFalse);
      expect(
        usbOwn.label,
        'Dossier de VJOD sur la clé USB SanDisk (sans autorisation)',
      );
      expect(usbOwn.hint, contains('Android › data › $_appId'));
      expect(options[2].exists, isFalse);
    });

    test('sans libellé du système, le premier volume est la mémoire', () {
      final options = buildDeviceGamesFolderOptions(
        platform: DeviceGamesPlatform.androidMobile,
        suggestions: const [],
        appDirs: const [_internalAppDir, _usbAppDir, _usbAppDir, '/bizarre'],
        exists: (_) => false,
      );
      expect(options, hasLength(2));
      expect(options[0].label, contains('la mémoire de l\'appareil'));
      expect(options[0].removable, isFalse);
      expect(options[1].label, contains('la clé USB ou carte SD'));
      expect(options[1].removable, isTrue);
    });

    test('ordinateur : le dossier Documents, sans autorisation', () {
      final options = buildDeviceGamesFolderOptions(
        platform: DeviceGamesPlatform.desktop,
        suggestions: [_suggestion('/home/jon/Documents', 'Dossier Documents')],
        exists: (_) => true,
      );
      expect(options.single.kind, DeviceGamesFolderKind.documents);
      expect(options.single.label, 'Dossier Documents — Jeux');
      expect(options.single.needsAccess, isFalse);
    });

    test('ailleurs : rien', () {
      expect(
        buildDeviceGamesFolderOptions(
          platform: DeviceGamesPlatform.unsupported,
          suggestions: [_suggestion(_internal, 'Mémoire de l\'appareil')],
          exists: (_) => true,
        ),
        isEmpty,
      );
    });
  });

  group('Autorisation', () {
    const appDirs = [_internalAppDir, _usbAppDir];

    test('le dossier de VJOD n\'en demande jamais', () {
      expect(
        deviceGamesPathInAppFolder('$_usbAppDir/Jeux', appDirs),
        isTrue,
      );
      expect(deviceGamesPathInAppFolder(_usbAppDir, appDirs), isTrue);
      expect(deviceGamesPathInAppFolder('$_usb/Jeux', appDirs), isFalse);
      expect(
        deviceGamesFolderNeedsAccess(
          platform: DeviceGamesPlatform.androidTv,
          path: '$_usbAppDir/Jeux',
          appDirs: appDirs,
          access: DeviceGamesAccessState.unsupported,
        ),
        isFalse,
      );
    });

    test('un dossier partagé en demande tant qu\'elle n\'est pas donnée', () {
      for (final state in [
        DeviceGamesAccessState.denied,
        DeviceGamesAccessState.unsupported,
      ]) {
        expect(
          deviceGamesFolderNeedsAccess(
            platform: DeviceGamesPlatform.androidMobile,
            path: '$_usb/Jeux',
            appDirs: appDirs,
            access: state,
          ),
          isTrue,
          reason: '$state',
        );
      }
      expect(
        deviceGamesFolderNeedsAccess(
          platform: DeviceGamesPlatform.androidTv,
          path: '$_usb/Jeux',
          appDirs: appDirs,
          access: DeviceGamesAccessState.granted,
        ),
        isFalse,
      );
    });

    test('jamais sur ordinateur', () {
      expect(
        deviceGamesFolderNeedsAccess(
          platform: DeviceGamesPlatform.desktop,
          path: '/home/jon/Documents/Jeux',
          appDirs: const [],
          access: DeviceGamesAccessState.denied,
        ),
        isFalse,
      );
    });

    test('hors de portée : pas d\'écran, ou refus après la demande', () {
      expect(
        deviceGamesAccessUnavailable(
          DeviceGamesAccessState.unsupported,
          asked: false,
        ),
        isTrue,
      );
      expect(
        deviceGamesAccessUnavailable(DeviceGamesAccessState.denied, asked: false),
        isFalse,
      );
      expect(
        deviceGamesAccessUnavailable(DeviceGamesAccessState.denied, asked: true),
        isTrue,
      );
      expect(
        deviceGamesAccessUnavailable(DeviceGamesAccessState.granted, asked: true),
        isFalse,
      );
    });
  });

  group('Option conseillée', () {
    test('accès possible : un dossier Jeux existant, la clé d\'abord', () {
      final both = _androidOptions(internalShared: true, usbShared: true);
      expect(
        recommendDeviceGamesFolder(both, accessUnavailable: false)?.path,
        '$_usb/Jeux',
      );
      final internalOnly = _androidOptions(internalShared: true);
      expect(
        recommendDeviceGamesFolder(internalOnly, accessUnavailable: false)
            ?.path,
        '$_internal/Jeux',
      );
    });

    test('accès possible, rien n\'existe : le dossier Jeux de la mémoire', () {
      expect(
        recommendDeviceGamesFolder(_androidOptions(), accessUnavailable: false)
            ?.path,
        '$_internal/Jeux',
      );
    });

    test('accès possible : un dossier de VJOD déjà rempli passe avant', () {
      final options = _androidOptions(existing: {'$_internalAppDir/Jeux'});
      expect(
        recommendDeviceGamesFolder(options, accessUnavailable: false)?.path,
        '$_internalAppDir/Jeux',
      );
    });

    test('accès impossible : le dossier de VJOD sur la clé', () {
      final options = _androidOptions(usbShared: true);
      final pick = recommendDeviceGamesFolder(options, accessUnavailable: true);
      expect(pick?.kind, DeviceGamesFolderKind.appFolder);
      expect(pick?.path, '$_usbAppDir/Jeux');
    });

    test('accès impossible : un dossier de VJOD existant passe avant', () {
      final options = _androidOptions(existing: {'$_internalAppDir/Jeux'});
      expect(
        recommendDeviceGamesFolder(options, accessUnavailable: true)?.path,
        '$_internalAppDir/Jeux',
      );
    });

    test('ordinateur : Documents ; aucune option : rien', () {
      final desktop = buildDeviceGamesFolderOptions(
        platform: DeviceGamesPlatform.desktop,
        suggestions: [_suggestion('/home/jon/Documents', 'Dossier Documents')],
        exists: (_) => false,
      );
      expect(
        recommendDeviceGamesFolder(desktop, accessUnavailable: false)?.kind,
        DeviceGamesFolderKind.documents,
      );
      expect(
        recommendDeviceGamesFolder(const [], accessUnavailable: true),
        isNull,
      );
    });
  });

  group('État', () {
    test('libellé du dossier utilisé', () {
      final options = _androidOptions();
      expect(deviceGamesCurrentFolderLabel(null, options), 'Aucun dossier');
      expect(
        deviceGamesCurrentFolderLabel('$_usb/Jeux/', options),
        'Clé USB SanDisk — Jeux',
      );
      expect(
        deviceGamesCurrentFolderLabel('/sdcard/Download/roms', options),
        'Autre dossier',
      );
    });

    test('nombre de jeux par console, le plus fourni d\'abord', () {
      final games = [
        _game('snes', 'A'),
        _game('nes', 'B'),
        _game('nes', 'C'),
        _game('psx', 'D'),
      ];
      expect(
        deviceGamesCountBySystem(games).map((e) => '${e.key}=${e.value}'),
        ['NES=2', 'PlayStation=1', 'Super Nintendo=1'],
      );
      expect(
        deviceGamesCountSummary(games),
        '4 jeux : 2 NES, 1 PlayStation, 1 Super Nintendo',
      );
      expect(deviceGamesCountSummary([_game('gba', 'E')]), startsWith('1 jeu :'));
      expect(deviceGamesCountSummary(const []), 'Aucun jeu trouvé');
    });

    test('fichiers ignorés : le format, et quoi faire d\'une archive', () {
      expect(deviceGamesUnsupportedLabel(0, 0), isNull);
      expect(
        deviceGamesUnsupportedLabel(1, 0),
        '1 fichier ignoré : ce format n\'est pas pris en charge.',
      );
      expect(
        deviceGamesUnsupportedLabel(2, 1),
        '2 fichiers ignorés : ce format n\'est pas pris en charge. Pour un '
        '.7z ou un .rar, décompresse-le puis relance la recherche.',
      );
    });

    test('date du dernier scan', () {
      final now = DateTime(2026, 12, 11, 15, 30);
      expect(
        deviceGamesLastScanLabel(null, now: now),
        'Dernière recherche : jamais',
      );
      expect(
        deviceGamesLastScanLabel(now.subtract(const Duration(seconds: 20)), now: now),
        'Dernière recherche : à l\'instant',
      );
      expect(
        deviceGamesLastScanLabel(now.subtract(const Duration(minutes: 5)), now: now),
        'Dernière recherche : il y a 5 min',
      );
      expect(
        deviceGamesLastScanLabel(DateTime(2026, 12, 11, 9, 5), now: now),
        'Dernière recherche : aujourd\'hui à 09:05',
      );
      expect(
        deviceGamesLastScanLabel(DateTime(2026, 12, 10, 22, 0), now: now),
        'Dernière recherche : hier à 22:00',
      );
      expect(
        deviceGamesLastScanLabel(DateTime(2026, 12, 3, 18, 0), now: now),
        'Dernière recherche : le 03/12 à 18:00',
      );
    });
  });
}
