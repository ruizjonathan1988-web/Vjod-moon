import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../data/services/games/local_game_thumbnails.dart';
import '../../data/services/games/local_games.dart';
import 'device_games_access.dart';

/// Pure logic behind the « Jeux sur l'appareil » settings screen: which
/// folders to offer, which one to recommend, and the French labels. The
/// screen itself lives in
/// `lib/ui/screens/settings/device_games_settings_screen.dart`.
///
/// Two kinds of folders exist on Android:
/// - the shared « Jeux » folder at the root of a volume, which needs « Accès
///   à tous les fichiers » (missing on many Android TV boxes);
/// - VJOD's own folder on each volume (`<volume>/Android/data/<id>/files`),
///   which VJOD reads and writes without any permission and a computer
///   reaches when the stick, or the device itself, is plugged in over USB.

/// The kind of device, as far as the device games settings care.
enum DeviceGamesPlatform {
  /// Android on a TV: driven with a remote, no folder picker.
  androidTv,

  /// Android phone or tablet.
  androidMobile,

  /// Windows, Linux, macOS.
  desktop,

  /// Web, iOS, tvOS: no device games.
  unsupported,
}

/// The [DeviceGamesPlatform] for the given flags, as `PlatformDetection`
/// reports them.
DeviceGamesPlatform deviceGamesPlatformFrom({
  required bool isAndroid,
  required bool isTv,
  required bool isDesktop,
}) {
  if (isAndroid) {
    return isTv
        ? DeviceGamesPlatform.androidTv
        : DeviceGamesPlatform.androidMobile;
  }
  if (isDesktop) return DeviceGamesPlatform.desktop;
  return DeviceGamesPlatform.unsupported;
}

/// Whether the screen offers « Choisir un autre dossier… ». A TV has no
/// usable folder picker with a remote.
bool deviceGamesCanPickFolder(DeviceGamesPlatform platform) =>
    platform == DeviceGamesPlatform.androidMobile ||
    platform == DeviceGamesPlatform.desktop;

/// The kind of a folder offered on the screen.
enum DeviceGamesFolderKind {
  /// « Jeux » at the root of a volume (Android), needs the files access.
  shared,

  /// « Jeux » inside VJOD's own folder on a volume, no permission needed.
  appFolder,

  /// « Jeux » in the Documents folder (Windows, Linux, macOS).
  documents,
}

/// A « Jeux » folder the screen offers, existing or to create.
@immutable
class DeviceGamesFolderOption {
  const DeviceGamesFolderOption({
    required this.kind,
    required this.path,
    required this.parent,
    required this.label,
    required this.exists,
    this.hint,
    this.removable = false,
  });

  final DeviceGamesFolderKind kind;

  /// Full path of the « Jeux » folder.
  final String path;

  /// The folder [path] sits in, to pass to [createDeviceGamesFolder].
  final String parent;

  /// French label shown on the tile.
  final String label;

  /// One more French sentence under the label, or null.
  final String? hint;

  final bool exists;

  /// On a USB stick or an SD card.
  final bool removable;

  /// Whether VJOD needs « Accès à tous les fichiers » to read it.
  bool get needsAccess => kind == DeviceGamesFolderKind.shared;

  @override
  String toString() => 'DeviceGamesFolderOption($kind, $path)';
}

/// "/storage/1A2B-3C4D/Android/data/org.moonfin.androidtv/files" →
/// "org.moonfin.androidtv". Null when [appDir] is not an app folder.
String? deviceGamesAppIdFromAppDir(String appDir) {
  final match = RegExp(r'/Android/data/([^/]+)').firstMatch(appDir);
  return match?.group(1);
}

/// The « Jeux » folder inside VJOD's own folder [appDir] on a volume.
String deviceGamesAppFolderPath(String appDir) =>
    p.join(appDir, deviceGamesFolderName);

/// [volumeLabel] with its French article, lower-cased after it:
/// « Mémoire de l'appareil » → « la mémoire de l'appareil ».
String _withArticle(String volumeLabel) {
  if (volumeLabel.isEmpty) return volumeLabel;
  final lowered = volumeLabel[0].toLowerCase() + volumeLabel.substring(1);
  for (final feminine in const ['Mémoire', 'Clé', 'Carte']) {
    if (volumeLabel.startsWith(feminine)) return 'la $lowered';
  }
  if (volumeLabel.startsWith('Stockage')) return 'le $lowered';
  return volumeLabel;
}

/// « Dossier de VJOD sur la clé USB SanDisk (sans autorisation) ».
String deviceGamesAppFolderLabel(String volumeLabel) =>
    'Dossier de VJOD sur ${_withArticle(volumeLabel)} (sans autorisation)';

/// How to fill VJOD's own folder from a computer.
String deviceGamesAppFolderHint({
  required String appId,
  required bool removable,
}) {
  final plug = removable
      ? 'branche la clé (ou l\'appareil) sur l\'ordinateur'
      : 'branche l\'appareil sur l\'ordinateur en USB';
  return 'À remplir depuis un ordinateur : $plug et copie tes jeux dans '
      'Android › data › $appId › files › $deviceGamesFolderName.';
}

/// « Mémoire de l'appareil — Jeux ».
String deviceGamesSharedFolderLabel(String volumeLabel) =>
    '$volumeLabel — $deviceGamesFolderName';

/// The folders to offer, in screen order.
///
/// Android: the shared « Jeux » folder of every volume ([suggestions], from
/// [suggestDeviceGamesFolders]), then VJOD's own folder on every volume
/// ([appDirs], from path_provider's `getExternalStorageDirectories`), named
/// after the matching suggestion. Desktop: the Documents suggestion. Nothing
/// elsewhere.
List<DeviceGamesFolderOption> buildDeviceGamesFolderOptions({
  required DeviceGamesPlatform platform,
  required List<DeviceGamesFolderSuggestion> suggestions,
  List<String> appDirs = const [],
  required bool Function(String path) exists,
}) {
  switch (platform) {
    case DeviceGamesPlatform.unsupported:
      return const [];
    case DeviceGamesPlatform.desktop:
      return [
        for (final s in suggestions)
          DeviceGamesFolderOption(
            kind: DeviceGamesFolderKind.documents,
            path: s.path,
            parent: s.volumeRoot,
            label: deviceGamesSharedFolderLabel(s.label),
            exists: s.exists,
          ),
      ];
    case DeviceGamesPlatform.androidTv:
    case DeviceGamesPlatform.androidMobile:
      final byRoot = {
        for (final s in suggestions) p.normalize(s.volumeRoot): s,
      };
      final seen = <String>{};
      final appOptions = <DeviceGamesFolderOption>[];
      for (var i = 0; i < appDirs.length; i++) {
        final appDir = p.normalize(appDirs[i]);
        final appId = deviceGamesAppIdFromAppDir(appDir);
        final root = volumeRootFromAppDir(appDir);
        if (appId == null || root == null || !seen.add(appDir)) continue;
        final suggestion = byRoot[p.normalize(root)];
        // path_provider lists the main storage first.
        final removable = suggestion?.removable ?? i > 0;
        final volumeLabel =
            suggestion?.label ??
            (removable ? 'Clé USB ou carte SD' : 'Mémoire de l\'appareil');
        final path = deviceGamesAppFolderPath(appDir);
        appOptions.add(
          DeviceGamesFolderOption(
            kind: DeviceGamesFolderKind.appFolder,
            path: path,
            parent: appDir,
            label: deviceGamesAppFolderLabel(volumeLabel),
            hint: deviceGamesAppFolderHint(appId: appId, removable: removable),
            exists: exists(path),
            removable: removable,
          ),
        );
      }
      return [
        for (final s in suggestions)
          DeviceGamesFolderOption(
            kind: DeviceGamesFolderKind.shared,
            path: s.path,
            parent: s.volumeRoot,
            label: deviceGamesSharedFolderLabel(s.label),
            exists: s.exists,
            removable: s.removable,
          ),
        ...appOptions,
      ];
  }
}

/// Whether [path] lies in one of VJOD's own folders [appDirs] (or is one),
/// where no permission is needed.
bool deviceGamesPathInAppFolder(String path, List<String> appDirs) {
  final target = p.normalize(path);
  for (final dir in appDirs) {
    final base = p.normalize(dir);
    if (target == base || p.isWithin(base, target)) return true;
  }
  return false;
}

/// Whether VJOD must ask for « Accès à tous les fichiers » before reading
/// [path]: only on Android, only outside VJOD's own folders, and only while
/// [access] is neither granted nor needless.
bool deviceGamesFolderNeedsAccess({
  required DeviceGamesPlatform platform,
  required String path,
  required List<String> appDirs,
  required DeviceGamesAccessState access,
}) {
  if (platform != DeviceGamesPlatform.androidTv &&
      platform != DeviceGamesPlatform.androidMobile) {
    return false;
  }
  if (access == DeviceGamesAccessState.granted ||
      access == DeviceGamesAccessState.notNeeded) {
    return false;
  }
  return !deviceGamesPathInAppFolder(path, appDirs);
}

/// Whether the files access is out of reach: the device has no screen to
/// give it, or the viewer came back from that screen without giving it.
bool deviceGamesAccessUnavailable(
  DeviceGamesAccessState access, {
  required bool asked,
}) =>
    access == DeviceGamesAccessState.unsupported ||
    (asked && access == DeviceGamesAccessState.denied);

/// The option to mark « Conseillé ».
///
/// - When the files access is usable (granted, not needed, or not asked yet):
///   an existing shared « Jeux » folder, a USB stick first; else an existing
///   VJOD folder that is filled; else the main storage's shared folder (or
///   Documents on a computer).
/// - When it is out of reach ([accessUnavailable]): VJOD's own folder, the
///   one that already exists first, then a USB stick's (easiest to fill from
///   a computer), then the main storage's.
///
/// Null when [options] is empty.
DeviceGamesFolderOption? recommendDeviceGamesFolder(
  List<DeviceGamesFolderOption> options, {
  required bool accessUnavailable,
}) {
  if (options.isEmpty) return null;
  final shared = options
      .where((o) => o.kind != DeviceGamesFolderKind.appFolder)
      .toList();
  final own = options
      .where((o) => o.kind == DeviceGamesFolderKind.appFolder)
      .toList();

  DeviceGamesFolderOption? first(
    Iterable<DeviceGamesFolderOption> list,
    bool Function(DeviceGamesFolderOption) test,
  ) {
    for (final o in list) {
      if (test(o)) return o;
    }
    return null;
  }

  if (accessUnavailable && own.isNotEmpty) {
    return first(own, (o) => o.exists && o.removable) ??
        first(own, (o) => o.exists) ??
        first(own, (o) => o.removable) ??
        own.first;
  }
  return first(shared, (o) => o.exists && o.removable) ??
      first(shared, (o) => o.exists) ??
      first(own, (o) => o.exists) ??
      (shared.isNotEmpty ? shared.first : own.first);
}

/// The label of the folder in use: the matching option's, « Autre dossier »
/// for a folder picked by hand, « Aucun dossier » when there is none.
String deviceGamesCurrentFolderLabel(
  String? rootPath,
  List<DeviceGamesFolderOption> options,
) {
  if (rootPath == null) return 'Aucun dossier';
  final root = p.normalize(rootPath);
  for (final o in options) {
    if (p.normalize(o.path) == root) return o.label;
  }
  return 'Autre dossier';
}

/// Number of device games per console, most games first, then by name.
/// Each entry is the console's label and its count.
List<MapEntry<String, int>> deviceGamesCountBySystem(List<LocalGame> games) {
  final counts = <String, int>{};
  for (final game in games) {
    final label = localGameSystemLabel(game.system);
    counts[label] = (counts[label] ?? 0) + 1;
  }
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return entries;
}

/// « 12 jeux : 5 NES, 4 Super Nintendo, 3 PlayStation » or « Aucun jeu
/// trouvé ».
String deviceGamesCountSummary(List<LocalGame> games) {
  if (games.isEmpty) return 'Aucun jeu trouvé';
  final total = games.length == 1 ? '1 jeu' : '${games.length} jeux';
  final parts = [
    for (final e in deviceGamesCountBySystem(games)) '${e.value} ${e.key}',
  ];
  return '$total : ${parts.join(', ')}';
}

/// Les fichiers vus mais laissés de côté faute de savoir les lire, ou null.
/// [archives] : combien sont des .7z ou des .rar.
String? deviceGamesUnsupportedLabel(int files, int archives) {
  if (files <= 0) return null;
  final ignored = files == 1 ? '1 fichier ignoré' : '$files fichiers ignorés';
  final said = '$ignored : ce format n\'est pas pris en charge.';
  if (archives <= 0) return said;
  return '$said Pour un .7z ou un .rar, décompresse-le puis relance la '
      'recherche.';
}

String _twoDigits(int n) => n.toString().padLeft(2, '0');

/// « Dernière recherche : à l'instant », « il y a 5 min », « aujourd'hui à
/// 14:05 », « hier à 09:30 », « le 03/12 à 18:00 », or « jamais ».
String deviceGamesLastScanLabel(DateTime? lastScan, {required DateTime now}) {
  if (lastScan == null) return 'Dernière recherche : jamais';
  final elapsed = now.difference(lastScan);
  final time = '${_twoDigits(lastScan.hour)}:${_twoDigits(lastScan.minute)}';
  final String when;
  if (elapsed.inMinutes < 1) {
    when = 'à l\'instant';
  } else if (elapsed.inMinutes < 60) {
    when = 'il y a ${elapsed.inMinutes} min';
  } else {
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(lastScan.year, lastScan.month, lastScan.day);
    final days = today.difference(day).inDays;
    if (days == 0) {
      when = 'aujourd\'hui à $time';
    } else if (days == 1) {
      when = 'hier à $time';
    } else {
      when =
          'le ${_twoDigits(lastScan.day)}/${_twoDigits(lastScan.month)} à $time';
    }
  }
  return 'Dernière recherche : $when';
}

/// Shown when the files access cannot be given, next to VJOD's own folders.
const deviceGamesNoAccessExplanation =
    'Pas de souci : VJOD a aussi son propre dossier sur chaque mémoire et '
    'chaque clé USB, qu\'il lit sans aucune autorisation. Choisis ci-dessous '
    '« Dossier de VJOD », puis remplis-le depuis un ordinateur.';
