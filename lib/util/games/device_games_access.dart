import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Access to the "Jeux" folder the viewer fills with their own games, on the
/// device's memory or a USB stick, one sub-folder per console. The emulator
/// needs a real file path, so on Android 11+ VJOD asks for "All files
/// access" (MANAGE_EXTERNAL_STORAGE), which is fine because VJOD is installed
/// outside the Play Store. Android 10 and older use the plain storage
/// permission.
///
/// No screen lives here: this file only checks and asks for the access, lists
/// candidate folders and creates the folder with its example sub-folders.

/// Whether VJOD can read the "Jeux" folder.
///
/// - [granted]: Android, access given.
/// - [denied]: Android, access not given (yet).
/// - [notNeeded]: Windows, Linux, macOS, where any folder the user owns can
///   be read without asking.
/// - [unsupported]: web (no file system), iOS and tvOS (apps are sandboxed,
///   there is no shared folder to read), or an Android device with no screen
///   at all to give the access.
enum DeviceGamesAccessState { granted, denied, notNeeded, unsupported }

/// The settings screen [requestDeviceGamesAccess] managed to open last.
enum DeviceGamesAccessScreen {
  /// VJOD's own "All files access" switch.
  app,

  /// The list of apps with "All files access".
  list,

  /// VJOD's app info page, the fallback on boxes without the two above.
  details,

  /// The plain storage permission prompt (Android 10 and older).
  prompt,
}

/// Name of the folder VJOD looks for at the root of each volume.
const deviceGamesFolderName = 'Jeux';

/// Example console folders created inside a new "Jeux" folder.
const deviceGamesExampleConsoles = [
  'NES',
  'Super Nintendo',
  'Game Boy Advance',
  'PlayStation',
  'PSP',
];

/// Name of the short guide written inside a new "Jeux" folder.
const deviceGamesReadmeName = 'LISEZ-MOI.txt';

/// Content of [deviceGamesReadmeName].
const deviceGamesReadme = '''Dossier Jeux de VJOD

VJOD cherche tes jeux dans ce dossier.

Comment ranger :
- un sous-dossier par console, par exemple « NES », « Super Nintendo » ou « PlayStation » ;
- les fichiers de jeu directement dans le dossier de leur console ;
- les fichiers BIOS, pour les consoles qui en demandent un (la PlayStation par exemple), à la racine du dossier de cette console, à côté des jeux.

Tu peux ajouter d'autres dossiers de console ou supprimer ceux dont tu n'as pas besoin.

Quand tu as ajouté des jeux, ouvre dans VJOD : Réglages › Lecture › Jeux › « Jeux sur l'appareil », puis « Rechercher de nouveaux jeux ». La bibliothèque Jeux refait aussi la recherche d'elle-même, au plus toutes les 10 minutes.
''';

const _channel = MethodChannel('org.moonfin.vjod/device_games');

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool get _isDesktop =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

DeviceGamesAccessScreen? _lastScreen;

/// The screen the last [requestDeviceGamesAccess] opened, or null when it
/// opened none. Feed it to [deviceGamesAccessMessage].
DeviceGamesAccessScreen? get lastDeviceGamesAccessScreen => _lastScreen;

Future<int> _androidSdk() async {
  try {
    return (await DeviceInfoPlugin().androidInfo).version.sdkInt;
  } catch (_) {
    return 0;
  }
}

/// Where the access stands now, without asking anything.
Future<DeviceGamesAccessState> deviceGamesAccess() async {
  if (_isDesktop) return DeviceGamesAccessState.notNeeded;
  if (!_isAndroid) return DeviceGamesAccessState.unsupported;
  try {
    final permission = await _androidSdk() >= 30
        ? Permission.manageExternalStorage
        : Permission.storage;
    return await permission.isGranted
        ? DeviceGamesAccessState.granted
        : DeviceGamesAccessState.denied;
  } catch (_) {
    return DeviceGamesAccessState.unsupported;
  }
}

/// Asks for the access.
///
/// Android 11+: opens VJOD's "All files access" switch; on boxes without it,
/// the list of apps with that access, then VJOD's app info page. These are
/// opened natively rather than through permission_handler's request, which
/// only knows the first screen and fails outright when the box lacks it. The
/// call waits for the viewer to come back to VJOD (10 minutes at most) and
/// then reads the access again. When no screen at all could be opened, it
/// returns [DeviceGamesAccessState.unsupported].
///
/// Android 10 and older: the usual storage permission prompt.
Future<DeviceGamesAccessState> requestDeviceGamesAccess() async {
  _lastScreen = null;
  if (_isDesktop) return DeviceGamesAccessState.notNeeded;
  if (!_isAndroid) return DeviceGamesAccessState.unsupported;
  try {
    if (await _androidSdk() < 30) {
      _lastScreen = DeviceGamesAccessScreen.prompt;
      return await Permission.storage.request().isGranted
          ? DeviceGamesAccessState.granted
          : DeviceGamesAccessState.denied;
    }
    if (await Permission.manageExternalStorage.isGranted) {
      return DeviceGamesAccessState.granted;
    }
    final back = _nextResume();
    final opened = await _channel.invokeMethod<String>('openAllFilesAccess');
    _lastScreen = deviceGamesAccessScreenFromName(opened);
    if (_lastScreen == null) {
      back.cancel();
      return DeviceGamesAccessState.unsupported;
    }
    await back.future.timeout(const Duration(minutes: 10), onTimeout: () {});
    back.cancel();
    return await Permission.manageExternalStorage.isGranted
        ? DeviceGamesAccessState.granted
        : DeviceGamesAccessState.denied;
  } catch (_) {
    return DeviceGamesAccessState.unsupported;
  }
}

/// Maps the native answer of "openAllFilesAccess" to a screen.
@visibleForTesting
DeviceGamesAccessScreen? deviceGamesAccessScreenFromName(String? name) =>
    switch (name) {
      'app' => DeviceGamesAccessScreen.app,
      'list' => DeviceGamesAccessScreen.list,
      'details' => DeviceGamesAccessScreen.details,
      _ => null,
    };

class _Resume {
  final Completer<void> _done = Completer<void>();
  AppLifecycleListener? _listener;

  Future<void> get future => _done.future;

  void cancel() {
    _listener?.dispose();
    _listener = null;
  }
}

/// Completes the next time VJOD comes back to the foreground.
_Resume _nextResume() {
  final resume = _Resume();
  try {
    resume._listener = AppLifecycleListener(
      onResume: () {
        if (!resume._done.isCompleted) resume._done.complete();
      },
    );
  } catch (_) {
    // No binding (tests): the timeout ends the wait.
    resume._done.complete();
  }
  return resume;
}

/// A sentence in French telling the viewer where the access stands and what
/// to do next.
String deviceGamesAccessMessage(
  DeviceGamesAccessState state, {
  DeviceGamesAccessScreen? openedScreen,
}) {
  switch (state) {
    case DeviceGamesAccessState.granted:
      return 'VJOD peut lire tes jeux sur cet appareil.';
    case DeviceGamesAccessState.notNeeded:
      return 'Aucune autorisation n\'est nécessaire sur cet appareil.';
    case DeviceGamesAccessState.unsupported:
      if (_isAndroid) {
        return 'Cet appareil ne propose aucun écran pour autoriser l\'accès '
            'aux fichiers. Les jeux posés dans un dossier Jeux ne pourront '
            'pas être lus.';
      }
      return 'Les jeux posés sur l\'appareil ne sont pas disponibles ici.';
    case DeviceGamesAccessState.denied:
      if (openedScreen == DeviceGamesAccessScreen.details) {
        return 'Cet appareil n\'a pas l\'écran « Accès à tous les fichiers ». '
            'Dans les informations de l\'appli VJOD, ouvre Autorisations et '
            'autorise les fichiers ou le stockage, s\'il est proposé.';
      }
      if (openedScreen == DeviceGamesAccessScreen.prompt) {
        return 'Autorise VJOD à accéder au stockage pour lire tes jeux.';
      }
      return 'Active « Accès à tous les fichiers » pour VJOD pour lire tes '
          'jeux.';
  }
}

/// A storage volume as the native side describes it.
@immutable
class DeviceStorageVolume {
  final String path;

  /// The name the system gives the volume, such as "Clé USB SanDisk" or
  /// "SanDisk USB drive", in the device's language. Null when unknown.
  final String? description;
  final bool primary;
  final bool removable;
  final bool mounted;

  const DeviceStorageVolume({
    required this.path,
    this.description,
    this.primary = false,
    this.removable = false,
    this.mounted = true,
  });

  static DeviceStorageVolume? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path'];
    if (path is! String || path.isEmpty) return null;
    final description = raw['description'];
    return DeviceStorageVolume(
      path: path,
      description: description is String && description.trim().isNotEmpty
          ? description.trim()
          : null,
      primary: raw['primary'] == true,
      removable: raw['removable'] == true,
      mounted: raw['mounted'] != false,
    );
  }
}

/// A place where the "Jeux" folder is, or could be created.
@immutable
class DeviceGamesFolderSuggestion {
  /// Full path of the "Jeux" folder.
  final String path;

  /// The volume (or parent folder) it sits in, to pass to
  /// [createDeviceGamesFolder].
  final String volumeRoot;

  /// French label, such as « Mémoire de l'appareil » or « Clé USB SanDisk ».
  final String label;
  final bool exists;
  final bool removable;

  const DeviceGamesFolderSuggestion({
    required this.path,
    required this.volumeRoot,
    required this.label,
    required this.exists,
    this.removable = false,
  });
}

const _genericWords = {
  'usb',
  'drive',
  'clé',
  'cle',
  'carte',
  'card',
  'sd',
  'microsd',
  'stick',
  'flash',
  'de',
  'storage',
  'stockage',
};

/// French label for a volume: « Mémoire de l'appareil » for the main
/// storage, « Clé USB <marque> » or « Carte SD <marque> » for removable ones,
/// built from the system's description in whatever language it comes.
String deviceStorageLabel(DeviceStorageVolume volume) {
  if (volume.primary) return 'Mémoire de l\'appareil';
  final description = volume.description ?? '';
  final words = description.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final lower = words.map((w) => w.toLowerCase()).toList();
  final brand = words
      .where((w) => !_genericWords.contains(w.toLowerCase()))
      .join(' ');
  final isUsb = lower.contains('usb');
  final isSd = lower.contains('sd') || lower.contains('microsd');
  String kind;
  if (isUsb) {
    kind = 'Clé USB';
  } else if (isSd) {
    kind = 'Carte SD';
  } else if (volume.removable) {
    kind = brand.isEmpty ? 'Clé USB ou carte SD' : 'Stockage amovible';
  } else {
    kind = 'Stockage interne';
  }
  return brand.isEmpty ? kind : '$kind $brand';
}

/// One suggestion per mounted volume: the main storage first, then the
/// removable ones in the order given. Labels shared by two volumes get the
/// volume's folder name, such as « Clé USB SanDisk (1A2B-3C4D) ».
List<DeviceGamesFolderSuggestion> buildDeviceGamesFolderSuggestions(
  List<DeviceStorageVolume> volumes, {
  required bool Function(String path) exists,
}) {
  final mounted = volumes.where((v) => v.mounted).toList();
  final seen = <String>{};
  final ordered = [
    ...mounted.where((v) => v.primary),
    ...mounted.where((v) => !v.primary),
  ].where((v) => seen.add(p.normalize(v.path))).toList();
  final labels = ordered.map(deviceStorageLabel).toList();
  return [
    for (var i = 0; i < ordered.length; i++)
      () {
        final volume = ordered[i];
        final shared = labels.where((l) => l == labels[i]).length > 1;
        final path = p.join(volume.path, deviceGamesFolderName);
        return DeviceGamesFolderSuggestion(
          path: path,
          volumeRoot: volume.path,
          label: shared
              ? '${labels[i]} (${p.basename(volume.path)})'
              : labels[i],
          exists: exists(path),
          removable: volume.removable,
        );
      }(),
  ];
}

/// Volumes from the native side; when that fails, the app's own folders on
/// each volume from path_provider, cut back to the volume root (no names
/// then, the first one being the main storage).
Future<List<DeviceStorageVolume>> _androidVolumes() async {
  try {
    final raw = await _channel.invokeMethod<List<Object?>>('volumes');
    final volumes = (raw ?? const [])
        .map(DeviceStorageVolume.fromMap)
        .whereType<DeviceStorageVolume>()
        .toList();
    if (volumes.isNotEmpty) return volumes;
  } catch (_) {}
  try {
    final dirs = await getExternalStorageDirectories() ?? const [];
    final roots = dirs
        .map((d) => volumeRootFromAppDir(d.path))
        .whereType<String>()
        .toList();
    return [
      for (var i = 0; i < roots.length; i++)
        DeviceStorageVolume(path: roots[i], primary: i == 0, removable: i > 0),
    ];
  } catch (_) {
    return const [];
  }
}

/// "/storage/1A2B-3C4D/Android/data/<app>/files" → "/storage/1A2B-3C4D".
String? volumeRootFromAppDir(String appDir) {
  final cut = appDir.indexOf('/Android/');
  if (cut <= 0) return null;
  return appDir.substring(0, cut);
}

/// Candidate "Jeux" folders, existing or to create: on Android the main
/// storage and every mounted USB stick or SD card; on Windows, Linux and
/// macOS the Documents folder. Empty on web, iOS and tvOS.
Future<List<DeviceGamesFolderSuggestion>> suggestDeviceGamesFolders() async {
  if (kIsWeb) return const [];
  bool exists(String path) {
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  try {
    if (_isAndroid) {
      return buildDeviceGamesFolderSuggestions(
        await _androidVolumes(),
        exists: exists,
      );
    }
    if (_isDesktop) {
      final documents = await getApplicationDocumentsDirectory();
      final path = p.join(documents.path, deviceGamesFolderName);
      return [
        DeviceGamesFolderSuggestion(
          path: path,
          volumeRoot: documents.path,
          label: 'Dossier Documents',
          exists: exists(path),
        ),
      ];
    }
  } catch (_) {}
  return const [];
}

/// Creates "Jeux" in [volumeRoot] with the example console folders and the
/// guide, keeping whatever is already there. [volumeRoot] may be any parent
/// folder, such as VJOD's own folder on a volume
/// (`<volume>/Android/data/<id>/files`), which needs no permission. Returns the folder's path, or
/// null when it could not be created (no access, read-only stick, web).
Future<String?> createDeviceGamesFolder(String volumeRoot) async {
  if (kIsWeb) return null;
  try {
    final root = Directory(p.join(volumeRoot, deviceGamesFolderName));
    await root.create(recursive: true);
    for (final console in deviceGamesExampleConsoles) {
      await Directory(p.join(root.path, console)).create();
    }
    final readme = File(p.join(root.path, deviceGamesReadmeName));
    if (!await readme.exists()) {
      await readme.writeAsString(deviceGamesReadme);
    }
    return root.path;
  } catch (_) {
    return null;
  }
}
