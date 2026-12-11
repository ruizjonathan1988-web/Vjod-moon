import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../data/services/games/local_games.dart';
import '../util/game_cores.dart';
import '../util/platform_detection.dart';

/// Pure decisions behind launching a game that lives on the device (a
/// [LocalGame]) in the native player, with no server involved. Everything here
/// is free of IO so it can be unit tested; the player screen does the reading,
/// copying and downloading.

/// Library id used for device games wherever a server library id is expected
/// (ROM extraction cache, storage screen metadata).
const String localGameLibraryId = 'local';

/// Name of the folder, inside `GameStorage.saveDir()`, that holds every save
/// of a device game: battery saves (.srm), save states and emulator settings.
/// Server games keep their battery saves at the root of the save directory,
/// so the two never share a file.
const String localGameSaveFolder = 'local';

/// What kind of core this platform can give a device game.
enum LocalCorePlatform {
  /// tvOS and iOS: a fixed, bundled set of interpreter cores.
  appleBundled,

  /// macOS: the cores fetched into the app bundle.
  macOSBundled,

  /// Android, Windows and Linux: cores downloaded on demand.
  downloads,

  /// No native backend here (web, or an architecture without builds).
  unsupported,
}

/// The [LocalCorePlatform] of the running device.
LocalCorePlatform currentLocalCorePlatform() {
  if (!nativeGameBackendSupported) return LocalCorePlatform.unsupported;
  if (PlatformDetection.isAppleTV || PlatformDetection.isIOS) {
    return LocalCorePlatform.appleBundled;
  }
  if (PlatformDetection.isMacOS) return LocalCorePlatform.macOSBundled;
  return supportsCoreDownloads
      ? LocalCorePlatform.downloads
      : LocalCorePlatform.unsupported;
}

/// The core a device game runs on, or why it can't run here.
class LocalCoreChoice {
  const LocalCoreChoice.core(String this.coreId) : error = null;
  const LocalCoreChoice.error(String this.error) : coreId = null;

  /// The libretro core id, null when the game can't be launched.
  final String? coreId;

  /// Message for the user, in French, when [coreId] is null.
  final String? error;
}

/// Picks the libretro core for [system] (a [LocalGame.system] key) with the
/// same table the server games use ([libretroCoreId]). Device games always go
/// through the native backend: EmulatorJS needs the server to serve the ROM.
LocalCoreChoice chooseLocalGameCore(
  String system, {
  required LocalCorePlatform platform,
}) {
  final coreId = libretroCoreId(system);
  if (coreId == null) {
    return const LocalCoreChoice.error(
      "Cette console n'est pas encore prise en charge par le lecteur.",
    );
  }
  switch (platform) {
    case LocalCorePlatform.unsupported:
      return const LocalCoreChoice.error(
        'Cet appareil ne peut pas lancer de jeux sans serveur.',
      );
    case LocalCorePlatform.appleBundled:
      if (!appleBundledCores.contains(coreId)) {
        return const LocalCoreChoice.error(
          'Cette console ne peut pas être lancée sur cet appareil.',
        );
      }
    case LocalCorePlatform.macOSBundled:
      if (!macosBundledCores.contains(coreId)) {
        return const LocalCoreChoice.error(
          'Cette console ne peut pas être lancée sur cet appareil.',
        );
      }
    case LocalCorePlatform.downloads:
      break;
  }
  return LocalCoreChoice.core(coreId);
}

// ---------------------------------------------------------------------------
// Saves
// ---------------------------------------------------------------------------

/// The game id handed to the native host for a device game. It names the
/// battery save (`<saveDir>/<id>.srm`), so it must be a single safe path
/// segment: the 'local:' prefix of [LocalGame.id] has a colon, which Windows
/// refuses in file names.
String localGameSaveId(LocalGame game) => localGameSaveIdFor(game.id);

/// [localGameSaveId] from a bare [LocalGame.id].
String localGameSaveIdFor(String localGameId) {
  const prefix = 'local:';
  final digest = localGameId.startsWith(prefix)
      ? localGameId.substring(prefix.length)
      : sha1.convert(utf8.encode(localGameId)).toString();
  return 'local-${_safeSegment(digest)}';
}

/// The save-state key of a device game. Fixed to the native backend and to
/// the game's system, whatever the EmulatorJS preference says, since device
/// games only ever run natively.
String localGameStateKey(LocalGame game) =>
    'lr-${game.system}-${localGameSaveId(game)}';

/// The folder holding every device-game save, given `GameStorage.saveDir()`.
String localGameSaveDirPath(String saveDirPath) =>
    p.join(saveDirPath, localGameSaveFolder);

/// Where a save blob ([kind] is 'state' or 'settings') with [key] lives, given
/// `GameStorage.saveDir()`. Keys are app-made ids that may hold characters a
/// file name can't (':' on Windows); those are replaced, and a short digest of
/// the original key keeps two such keys apart.
String localGameSaveFilePath(
  String saveDirPath,
  String key, {
  String kind = 'state',
}) {
  final safeKey = _safeSegment(key);
  final name = safeKey == key
      ? key
      : '$safeKey-${sha1.convert(utf8.encode(key)).toString().substring(0, 8)}';
  return p.join(
    localGameSaveDirPath(saveDirPath),
    _safeSegment(kind),
    '$name.bin',
  );
}

String _safeSegment(String value) {
  final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  // '.' and '..' would point at a parent folder.
  if (cleaned.isEmpty || RegExp(r'^\.+$').hasMatch(cleaned)) return '_';
  return cleaned;
}

// ---------------------------------------------------------------------------
// BIOS
// ---------------------------------------------------------------------------

/// The name a BIOS must have in the system directory for its core to find
/// it, relative to that directory. The cores look for exact, mostly lower
/// case, names, and Android and Linux file systems are case sensitive, so a
/// `SCPH5501.BIN` copied as is would go unseen. Names no core is known to
/// look for keep their own spelling.
String localBiosTargetName(String system, String fileName) {
  final lower = fileName.toLowerCase();
  if (system == 'arcade' && lower == 'neogeo.zip') {
    // FBNeo looks in its own sub-folder of the system directory (it also
    // finds it next to the game, where it already is).
    return 'fbneo/neogeo.zip';
  }
  if (lower == 'psxonpsp660.bin') return 'PSXONPSP660.bin';
  if (_isPsxBiosName(lower) || _lowerCaseBiosNames.contains(lower)) {
    return lower;
  }
  return fileName;
}

/// BIOS names the cores read in lower case.
const Set<String> _lowerCaseBiosNames = {
  'lynxboot.img',
  'syscard1.pce',
  'syscard2.pce',
  'syscard3.pce',
  'gexpress.pce',
  'bios7.bin',
  'bios9.bin',
  'firmware.bin',
  'gba_bios.bin',
  'gb_bios.bin',
  'gbc_bios.bin',
  'bios_cd_e.bin',
  'bios_cd_j.bin',
  'bios_cd_u.bin',
  'bios_md.bin',
  'bios_e.sms',
  'bios_j.sms',
  'bios_u.sms',
  'bios.gg',
};

bool _isPsxBiosName(String lower) =>
    (lower.startsWith('scph') && lower.endsWith('.bin')) ||
    lower == 'psxonpsp660.bin' ||
    lower == 'ps1_rom.bin';

/// One file to copy from the game's console folder into the system directory.
class LocalBiosCopy {
  const LocalBiosCopy({required this.source, required this.target});

  /// Absolute path of the BIOS next to the games.
  final String source;

  /// Path relative to the system directory ([localBiosTargetName]).
  final String target;
}

/// The copies that put [game]'s BIOS files where its core looks for them.
/// Several sources landing on the same name keep the first one.
List<LocalBiosCopy> localBiosCopyPlan(LocalGame game) {
  final seen = <String>{};
  final plan = <LocalBiosCopy>[];
  for (final source in game.biosPaths) {
    final target = localBiosTargetName(game.system, p.basename(source));
    if (seen.add(target.toLowerCase())) {
      plan.add(LocalBiosCopy(source: source, target: target));
    }
  }
  return plan;
}

/// A BIOS a core cannot start without.
class _RequiredBios {
  const _RequiredBios({
    required this.consoleName,
    required this.folderName,
    required this.example,
    required this.accepts,
    this.onlyForDiscs = false,
  });

  /// "la PlayStation", with its article, as it reads in the message.
  final String consoleName;

  /// The console folder as the user named it, roughly.
  final String folderName;

  /// The file name the message suggests.
  final String example;

  /// Whether a lower-case file name is an acceptable BIOS.
  final bool Function(String lowerName) accepts;

  /// Required only for CD games (PC Engine CD).
  final bool onlyForDiscs;
}

bool _isLynxBios(String lower) => lower == 'lynxboot.img';
bool _isPceCdBios(String lower) => lower == 'syscard3.pce';

/// The BIOS each system's core cannot do without. Systems whose core boots
/// without one (high-level emulation, or a BIOS only some games use) are not
/// listed: their BIOS is still copied when present, but never demanded.
const Map<String, _RequiredBios> _requiredBios = {
  'psx': _RequiredBios(
    consoleName: 'la PlayStation',
    folderName: 'PlayStation',
    example: 'scph5501.bin',
    accepts: _isPsxBiosName,
  ),
  'lynx': _RequiredBios(
    consoleName: "l'Atari Lynx",
    folderName: 'Atari Lynx',
    example: 'lynxboot.img',
    accepts: _isLynxBios,
  ),
  'pce': _RequiredBios(
    consoleName: 'la PC Engine CD',
    folderName: 'PC Engine',
    example: 'syscard3.pce',
    accepts: _isPceCdBios,
    onlyForDiscs: true,
  ),
};

const Set<String> _discExtensions = {'cue', 'ccd', 'chd', 'm3u', 'iso', 'pbp'};

/// The message to show when [system]'s core needs a BIOS that is missing, or
/// null when nothing is missing. [availableFileNames] are the file names
/// present in the system directory (after the copy) and next to the games;
/// [contentPath] is the game file, used to tell a CD game from a cartridge.
String? localMissingBiosMessage(
  String system,
  String contentPath,
  Iterable<String> availableFileNames,
) {
  final rule = _requiredBios[system];
  if (rule == null) return null;
  if (rule.onlyForDiscs) {
    final ext = p.extension(contentPath).replaceFirst('.', '').toLowerCase();
    if (!_discExtensions.contains(ext)) return null;
  }
  for (final name in availableFileNames) {
    if (rule.accepts(p.basename(name).toLowerCase())) return null;
  }
  if (system == 'psx') {
    return 'Il manque le BIOS de ${rule.consoleName} : pose le fichier '
        '${rule.example} (ou un autre fichier scph….bin) à la racine du '
        'dossier ${rule.folderName} de tes jeux.';
  }
  return 'Il manque le BIOS de ${rule.consoleName} : pose le fichier '
      '${rule.example} à la racine du dossier ${rule.folderName} de tes jeux.';
}
