import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../util/platform_detection.dart';

/// Where a game comes from: the Moonbase plugin on the server, or a folder
/// on this device that the user filled themselves.
enum GameOrigin { server, device }

/// A ROM found on the device, read in place (never copied).
///
/// [system] uses the same keys as the server and the native cores (see
/// `GameCore.emulatorJsSystemCores` in `lib/util/game_cores.dart`):
///
/// | key         | system                         | core               |
/// |-------------|--------------------------------|--------------------|
/// | nes         | NES / Famicom                  | fceumm             |
/// | snes        | Super Nintendo / Super Famicom | snes9x             |
/// | gb          | Game Boy and Game Boy Color    | gambatte           |
/// | gba         | Game Boy Advance               | mgba               |
/// | segaMD      | Mega Drive / Genesis           | genesis_plus_gx    |
/// | segaMS      | Master System                  | genesis_plus_gx    |
/// | segaGG      | Game Gear                      | genesis_plus_gx    |
/// | psx         | PlayStation                    | pcsx_rearmed       |
/// | arcade      | Arcade (FBNeo)                 | fbneo              |
/// | n64         | Nintendo 64                    | mupen64plus_next   |
/// | psp         | PlayStation Portable           | ppsspp             |
/// | nds         | Nintendo DS                    | melonds            |
/// | pce         | PC Engine / TurboGrafx-16      | mednafen_pce_fast  |
/// | atari2600   | Atari 2600                     | stella             |
/// | atari7800   | Atari 7800                     | prosystem          |
/// | lynx        | Atari Lynx                     | handy              |
/// | ws          | WonderSwan (Color)             | mednafen_wswan     |
/// | ngp         | Neo Geo Pocket (Color)         | mednafen_ngp       |
/// | vb          | Virtual Boy                    | mednafen_vb        |
class LocalGame {
  const LocalGame({
    required this.id,
    required this.path,
    required this.title,
    required this.fileName,
    required this.system,
    required this.sizeBytes,
    required this.modified,
    this.biosPaths = const [],
    this.imagePath,
    this.description,
  });

  /// Stable id: 'local:' followed by the sha1 of the absolute [path].
  final String id;

  /// Absolute path of the game file, or of its .cue / .m3u for games made of
  /// several files.
  final String path;

  /// Readable name taken from the file name.
  final String title;

  /// Raw file name of [path].
  final String fileName;

  /// System key shared with the server and the cores (see the table above).
  final String system;

  /// Size on disk, including the tracks and discs a .cue / .m3u points to.
  final int sizeBytes;

  final DateTime modified;

  /// Non-ROM files at the root of the console folder (BIOS, firmware).
  final List<String> biosPaths;

  /// Local picture named by a `gamelist.xml` (ES-DE / EmulationStation),
  /// kept only when the file exists.
  final String? imagePath;

  /// Description from a `gamelist.xml`.
  final String? description;

  /// The id a device game gets for [absolutePath].
  static String idFor(String absolutePath) =>
      'local:${sha1.convert(utf8.encode(absolutePath))}';

  Map<String, Object?> toJson() => {
    'id': id,
    'path': path,
    'title': title,
    'fileName': fileName,
    'system': system,
    'sizeBytes': sizeBytes,
    'modified': modified.microsecondsSinceEpoch,
    'biosPaths': biosPaths,
    if (imagePath != null) 'imagePath': imagePath,
    if (description != null) 'description': description,
  };

  factory LocalGame.fromJson(Map<String, Object?> json) {
    final path = json['path'] as String? ?? '';
    final rawBios = json['biosPaths'];
    final rawModified = json['modified'];
    final rawSize = json['sizeBytes'];
    return LocalGame(
      id: json['id'] as String? ?? LocalGame.idFor(path),
      path: path,
      title: json['title'] as String? ?? '',
      fileName: json['fileName'] as String? ?? p.basename(path),
      system: json['system'] as String? ?? '',
      sizeBytes: rawSize is num ? rawSize.toInt() : 0,
      modified: DateTime.fromMicrosecondsSinceEpoch(
        rawModified is num ? rawModified.toInt() : 0,
      ),
      biosPaths: rawBios is List
          ? rawBios.whereType<String>().toList(growable: false)
          : const [],
      imagePath: json['imagePath'] as String?,
      description: json['description'] as String?,
    );
  }

  LocalGame _copyWith({
    String? title,
    List<String>? biosPaths,
    String? imagePath,
    String? description,
  }) => LocalGame(
    id: id,
    path: path,
    title: title ?? this.title,
    fileName: fileName,
    system: system,
    sizeBytes: sizeBytes,
    modified: modified,
    biosPaths: biosPaths ?? this.biosPaths,
    imagePath: imagePath ?? this.imagePath,
    description: description ?? this.description,
  );

  @override
  String toString() => 'LocalGame($system, $title, $path)';
}

/// Result of [scanLocalGames].
class LocalGamesScan {
  const LocalGamesScan({
    required this.games,
    required this.skipped,
    this.unsupported = 0,
    this.archives = 0,
  });

  /// Games found, sorted by system then title.
  final List<LocalGame> games;

  /// Visible files that are neither a game, a BIOS, nor a track or disc
  /// already covered by a .cue / .m3u (unknown formats, notes, images...).
  final int skipped;

  /// The ones among [skipped] that look like games in a format VJOD can't
  /// read, and how many of those are .7z / .rar archives.
  final int unsupported;
  final int archives;
}

// ---------------------------------------------------------------------------
// System detection
// ---------------------------------------------------------------------------

/// Folder names (lower case, letters and digits only) for each system.
const Map<String, List<String>> _folderAliases = {
  'nes': [
    'nes', 'famicom', 'fc', 'nintendoentertainmentsystem', 'nintendones',
    'fds', 'famicomdisksystem',
  ],
  'snes': [
    'snes', 'supernintendo', 'superfamicom', 'sfc', 'supernes',
    'supernintendoentertainmentsystem', 'nintendosnes',
  ],
  'gb': [
    'gb', 'gameboy', 'gbc', 'gameboycolor', 'gameboycolour',
    'nintendogameboy', 'nintendogameboycolor',
  ],
  'gba': ['gba', 'gameboyadvance', 'nintendogameboyadvance'],
  'segaMD': [
    'segamd', 'md', 'megadrive', 'segamegadrive', 'genesis', 'segagenesis',
    'megadrivegenesis', 'genesismegadrive', 'smd',
  ],
  'segaMS': ['segams', 'sms', 'mastersystem', 'segamastersystem', 'markiii'],
  'segaGG': ['segagg', 'gg', 'gamegear', 'segagamegear'],
  'psx': [
    'psx', 'ps1', 'psone', 'playstation', 'playstation1',
    'sonyplaystation', 'sonyplaystation1',
  ],
  'arcade': [
    'arcade', 'mame', 'fbneo', 'fba', 'finalburnneo', 'finalburnalpha',
    'fbalpha', 'neogeo',
  ],
  'n64': ['n64', 'nintendo64'],
  'psp': ['psp', 'playstationportable', 'sonypsp', 'sonyplaystationportable'],
  'nds': ['nds', 'ds', 'nintendods'],
  'pce': [
    'pce', 'pcengine', 'turbografx', 'turbografx16', 'tg16', 'necpcengine',
    'supergrafx',
  ],
  'atari2600': ['atari2600', '2600', 'a26', 'vcs', 'atarivcs'],
  'atari7800': ['atari7800', '7800', 'a78'],
  'lynx': ['lynx', 'atarilynx'],
  'ws': [
    'ws', 'wsc', 'wonderswan', 'wonderswancolor', 'bandaiwonderswan',
    'bandaiwonderswancolor',
  ],
  'ngp': [
    'ngp', 'ngpc', 'neogeopocket', 'neogeopocketcolor', 'snkneogeopocket',
    'snkneogeopocketcolor',
  ],
  'vb': ['vb', 'virtualboy', 'nintendovirtualboy'],
  'dc': ['dc', 'dreamcast', 'segadreamcast'],
  'gamecube': ['gamecube', 'ngc', 'gc', 'gcn', 'nintendogamecube'],
};

final Map<String, String> _systemByFolder = {
  for (final entry in _folderAliases.entries)
    for (final alias in entry.value) alias: entry.key,
};

/// Extensions a file may have inside a folder of each system. A folder makes
/// the ambiguous ones (.bin, .iso, .zip...) safe to accept.
const Map<String, Set<String>> _folderExtensions = {
  'nes': {'nes', 'fds', 'unf', 'unif', 'zip'},
  'snes': {'sfc', 'smc', 'fig', 'swc', 'bs', 'zip'},
  'gb': {'gb', 'gbc', 'sgb', 'zip'},
  'gba': {'gba', 'zip'},
  'segaMD': {'md', 'gen', 'smd', 'bin', '68k', 'zip'},
  'segaMS': {'sms', 'bin', 'zip'},
  'segaGG': {'gg', 'bin', 'zip'},
  'psx': {'cue', 'chd', 'pbp', 'm3u', 'bin', 'img', 'iso'},
  'arcade': {'zip'},
  'n64': {'z64', 'n64', 'v64', 'zip'},
  'psp': {'iso', 'cso', 'pbp'},
  'nds': {'nds', 'zip'},
  'pce': {'pce', 'sgx', 'zip'},
  'atari2600': {'a26', 'bin', 'zip'},
  'atari7800': {'a78', 'bin', 'zip'},
  'lynx': {'lnx', 'zip'},
  'ws': {'ws', 'wsc', 'zip'},
  'ngp': {'ngp', 'ngc', 'zip'},
  'vb': {'vb', 'vboy', 'zip'},
  'dc': {'chd', 'gdi', 'cdi', 'cue', 'm3u'},
  'gamecube': {'iso', 'gcm', 'rvz', 'gcz', 'ciso', 'm3u'},
};

/// Extensions that name a single system on their own. Ambiguous ones are
/// missing on purpose: .bin (Mega Drive, PS1, Atari...), .img, .zip (any
/// cartridge system or arcade) and .iso (PS1 or PSP: booting a PS1 image in
/// PPSSPP fails, so a lone .iso is only taken from a PSP or PS1 folder).
const Map<String, String> _systemByExtension = {
  'nes': 'nes', 'fds': 'nes', 'unf': 'nes', 'unif': 'nes',
  'sfc': 'snes', 'smc': 'snes', 'fig': 'snes', 'swc': 'snes',
  'gb': 'gb', 'gbc': 'gb',
  'gba': 'gba',
  'md': 'segaMD', 'gen': 'segaMD', 'smd': 'segaMD',
  'sms': 'segaMS',
  'gg': 'segaGG',
  'z64': 'n64', 'n64': 'n64', 'v64': 'n64',
  'nds': 'nds',
  'cso': 'psp',
  'cue': 'psx', 'chd': 'psx', 'pbp': 'psx', 'm3u': 'psx',
  'pce': 'pce', 'sgx': 'pce',
  'a26': 'atari2600',
  'a78': 'atari7800',
  'lnx': 'lynx',
  'ws': 'ws', 'wsc': 'ws',
  'ngp': 'ngp', 'ngc': 'ngp',
  'vb': 'vb', 'vboy': 'vb',
  'gdi': 'dc', 'cdi': 'dc',
  'gcm': 'gamecube', 'rvz': 'gamecube', 'gcz': 'gamecube',
};

/// BIOS and firmware files that keep a ROM-like name.
const Set<String> _knownBiosNames = {
  'firmware.bin',
  'lynxboot.img',
  'neogeo.zip',
  'syscard1.pce',
  'syscard2.pce',
  'syscard3.pce',
  'gexpress.pce',
  'ps1_rom.bin',
  'psxonpsp660.bin',
};

/// Extensions that are never a BIOS: notes, pictures, saves, playlists...
const Set<String> _notBiosExtensions = {
  'txt', 'md', 'nfo', 'pdf', 'htm', 'html', 'url', 'xml', 'json', 'ini',
  'cfg', 'db', 'log', 'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'mp4',
  'mkv', 'mp3', 'srm', 'sav', 'state', 'st0', 'mcr', 'cht', 'ips', 'bps',
  'ups', 'cue', 'm3u', 'sub', 'ccd', 'exe', 'lnk',
  // Games in a format this console's folder does not take.
  '7z', 'rar', 'chd', 'iso', 'cso', 'rvz', 'wbfs', 'gdi', 'raw',
};

/// Archives VJOD does not open, wherever they are.
const Set<String> _unreadArchives = {'7z', 'rar'};

/// Disc images only some consoles take: unsupported in a console folder that
/// does not list them. Outside of one the folder is what's missing.
const Set<String> _gameImages = {
  'chd', 'iso', 'cso', 'rvz', 'wbfs', 'gdi', 'cdi', 'gcz', 'ciso',
};

/// No BIOS is bigger. Each game copies the BIOS files next to it into the
/// app's own storage: a disc image among them would fill a small box.
const int _maxBiosBytes = 32 * 1024 * 1024;

String _normalizeFolder(String name) =>
    name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

final RegExp _parenthesized = RegExp(r'[\(\[]([^\)\]]*)[\)\]]');

/// The system key a folder name stands for, or null. Case, spaces, dashes
/// and other punctuation are ignored; "Super Nintendo (SNES)" also matches
/// through its parenthesized part.
String? localGameSystemForFolder(String folderName) {
  final direct = _systemByFolder[_normalizeFolder(folderName)];
  if (direct != null) return direct;
  final outside = _systemByFolder[
      _normalizeFolder(folderName.replaceAll(_parenthesized, ''))];
  if (outside != null) return outside;
  for (final match in _parenthesized.allMatches(folderName)) {
    final inside = _systemByFolder[_normalizeFolder(match.group(1) ?? '')];
    if (inside != null) return inside;
  }
  // RetroArch playlist style: "Sega - Mega Drive - Genesis",
  // "FBNeo - Arcade Games". The most specific part comes last.
  final parts = folderName.split(' - ');
  if (parts.length > 1) {
    for (final part in parts.reversed) {
      final found = _systemByFolder[_normalizeFolder(part)];
      if (found != null) return found;
    }
  }
  return null;
}

String _extensionOf(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0 || dot == fileName.length - 1) return '';
  return fileName.substring(dot + 1).toLowerCase();
}

/// Whether [fileName] is a BIOS / firmware file rather than a game.
bool isLocalBiosFileName(String fileName) {
  final lower = fileName.toLowerCase();
  return lower.contains('bios') ||
      lower.startsWith('scph') ||
      _knownBiosNames.contains(lower);
}

List<String> _segments(String relativePath) => relativePath
    .replaceAll('\\', '/')
    .split('/')
    .where((s) => s.isNotEmpty && s != '.')
    .toList();

/// Index of the first folder of [dirs] that names a system, or -1.
int _consoleFolderIndex(List<String> dirs) {
  for (var i = 0; i < dirs.length; i++) {
    if (localGameSystemForFolder(dirs[i]) != null) return i;
  }
  return -1;
}

/// Detects the system of a game from its path relative to the scanned root.
///
/// The folders come first, from the top: the first one whose name is a known
/// console ("Super Nintendo", "SNES", "Super Famicom"...) decides, and the
/// file must then have an extension that system can load (a .txt in "SNES"
/// is not a game). Without such a folder, only extensions that name a single
/// system are used, so .bin, .img, .iso and .zip return null. Hidden files
/// and BIOS files return null too.
String? localGameSystemFor(String relativePath) {
  final segments = _segments(relativePath);
  if (segments.isEmpty) return null;
  final fileName = segments.last;
  if (fileName.startsWith('.')) return null;
  if (isLocalBiosFileName(fileName)) return null;
  final ext = _extensionOf(fileName);
  if (ext.isEmpty) return null;
  final dirs = segments.sublist(0, segments.length - 1);
  final index = _consoleFolderIndex(dirs);
  if (index >= 0) {
    final system = localGameSystemForFolder(dirs[index])!;
    return _folderExtensions[system]!.contains(ext) ? system : null;
  }
  return _systemByExtension[ext];
}

/// A readable title from a file name: no extension, no trailing (...) or
/// [...] tags, underscores turned into spaces.
String localGameTitleFor(String fileName) {
  var name = fileName;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  final base = name.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  var title = base;
  final trailingTag = RegExp(r'\s*[\(\[][^\(\)\[\]]*[\)\]]\s*$');
  while (true) {
    final stripped = title.replaceFirst(trailingTag, '').trim();
    if (stripped == title || stripped.isEmpty) break;
    title = stripped;
  }
  return title.isEmpty ? (base.isEmpty ? fileName : base) : title;
}

// ---------------------------------------------------------------------------
// Scan
// ---------------------------------------------------------------------------

const int _maxDepth = 8;
const int _maxSheetBytes = 512 * 1024;
const int _maxGamelistBytes = 16 * 1024 * 1024;
const String _gamelistName = 'gamelist.xml';

/// Walks [root] for games. The listing runs on a background isolate so the
/// UI keeps moving on small TV boxes.
///
/// Hidden files and folders are ignored, links are not followed, and the
/// walk stops [_maxDepth] folders down. Tracks and discs a .cue or .m3u
/// points to are folded into that sheet, so a PS1 game shows once and a
/// multi-disc game with a .m3u shows once.
Future<LocalGamesScan> scanLocalGames(Directory root) async {
  final rootPath = p.normalize(root.absolute.path);
  try {
    return await Isolate.run(() => _scanSync(rootPath));
  } on UnsupportedError {
    return _scanSync(rootPath);
  }
}

class _Entry {
  _Entry(this.file, this.relative, this.size, this.modified);
  final String file;
  final String relative;
  final int size;
  final DateTime modified;
}

String _key(String path) => p.normalize(path).toLowerCase();

LocalGamesScan _scanSync(String rootPath) {
  final rootDir = Directory(rootPath);
  if (!rootDir.existsSync()) {
    return const LocalGamesScan(games: [], skipped: 0);
  }

  final entries = <_Entry>[];
  void walk(Directory dir, int depth) {
    List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final child in children) {
      final name = p.basename(child.path);
      if (name.startsWith('.')) continue;
      if (child is Directory) {
        if (depth < _maxDepth) walk(child, depth + 1);
      } else if (child is File) {
        try {
          final stat = child.statSync();
          entries.add(_Entry(
            p.normalize(child.path),
            p.relative(child.path, from: rootPath),
            stat.size,
            stat.modified,
          ));
        } on FileSystemException {
          // Unreadable file: leave it out.
        }
      }
    }
  }

  walk(rootDir, 0);

  final byKey = {for (final e in entries) _key(e.file): e};

  // Files each sheet (.cue / .m3u) points to.
  final references = <String, List<String>>{};
  for (final e in entries) {
    final ext = _extensionOf(p.basename(e.file));
    if (ext != 'cue' && ext != 'm3u') continue;
    if (e.size > _maxSheetBytes) continue;
    String text;
    try {
      text = utf8.decode(File(e.file).readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      continue;
    }
    final dir = p.dirname(e.file);
    references[_key(e.file)] = [
      for (final ref in ext == 'cue' ? _cueFiles(text) : _m3uFiles(text))
        _key(p.join(dir, ref.replaceAll('\\', '/'))),
    ];
  }
  final covered = <String>{
    for (final refs in references.values) ...refs,
  };

  int sizeOf(String key, Set<String> seen) {
    if (!seen.add(key)) return 0;
    final entry = byKey[key];
    var total = entry?.size ?? 0;
    for (final ref in references[key] ?? const <String>[]) {
      total += sizeOf(ref, seen);
    }
    return total;
  }

  final games = <LocalGame>[];
  final biosByConsoleDir = <String, List<String>>{};
  final consoleDirOfGame = <int, String>{};
  var skipped = 0;
  var unsupported = 0;
  var archives = 0;

  for (final e in entries) {
    final key = _key(e.file);
    final segments = _segments(e.relative);
    final fileName = segments.last;
    final dirs = segments.sublist(0, segments.length - 1);
    final consoleIndex = _consoleFolderIndex(dirs);
    final consoleDir = consoleIndex >= 0
        ? _key(p.joinAll([rootPath, ...dirs.sublist(0, consoleIndex + 1)]))
        : null;

    if (covered.contains(key)) continue;
    if (fileName.toLowerCase() == _gamelistName) continue;

    final system = localGameSystemFor(e.relative);
    if (system != null) {
      if (consoleDir != null) consoleDirOfGame[games.length] = consoleDir;
      games.add(LocalGame(
        id: LocalGame.idFor(e.file),
        path: e.file,
        title: localGameTitleFor(fileName),
        fileName: fileName,
        system: system,
        sizeBytes: sizeOf(key, <String>{}),
        modified: e.modified,
      ));
      continue;
    }

    // At the root of a console folder, what is not a game is a BIOS, unless
    // it is plainly a note, a picture or a save.
    final atConsoleRoot =
        consoleIndex >= 0 && consoleIndex == dirs.length - 1;
    final ext = _extensionOf(fileName);
    if (atConsoleRoot &&
        e.size <= _maxBiosBytes &&
        (isLocalBiosFileName(fileName) || !_notBiosExtensions.contains(ext))) {
      biosByConsoleDir.putIfAbsent(consoleDir!, () => []).add(e.file);
      continue;
    }
    skipped++;
    if (_unreadArchives.contains(ext)) {
      archives++;
      unsupported++;
    } else if (consoleIndex >= 0 && _gameImages.contains(ext)) {
      unsupported++;
    }
  }

  // Titles, pictures and descriptions from gamelist.xml files.
  final listed = <String, _GamelistEntry>{};
  for (final e in entries) {
    if (p.basename(e.file).toLowerCase() != _gamelistName) continue;
    if (e.size > _maxGamelistBytes) continue;
    String text;
    try {
      text = utf8.decode(File(e.file).readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      continue;
    }
    final dir = p.dirname(e.file);
    for (final entry in parseLocalGamelist(text)) {
      final key = _key(p.join(dir, entry.path.replaceAll('\\', '/')));
      String? image;
      final rawImage = entry.image;
      if (rawImage != null && !rawImage.startsWith('~')) {
        final candidate =
            p.normalize(p.join(dir, rawImage.replaceAll('\\', '/')));
        if (File(candidate).existsSync()) image = candidate;
      }
      listed.putIfAbsent(
        key,
        () => _GamelistEntry(
          path: entry.path,
          name: entry.name,
          image: image,
          description: entry.description,
        ),
      );
    }
  }
  for (var i = 0; i < games.length; i++) {
    final info = listed[_key(games[i].path)];
    if (info == null) continue;
    final name = info.name;
    games[i] = games[i]._copyWith(
      title: name != null && name.isNotEmpty ? name : null,
      imagePath: info.image,
      description: info.description,
    );
  }

  final withBios = <LocalGame>[];
  for (var i = 0; i < games.length; i++) {
    final game = games[i];
    final consoleDir = consoleDirOfGame[i];
    final bios = consoleDir == null ? null : biosByConsoleDir[consoleDir];
    if (bios == null || bios.isEmpty) {
      withBios.add(game);
      continue;
    }
    withBios.add(
      game._copyWith(biosPaths: List.unmodifiable([...bios]..sort())),
    );
  }
  withBios.sort((a, b) {
    final bySystem = a.system.compareTo(b.system);
    if (bySystem != 0) return bySystem;
    final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return byTitle != 0 ? byTitle : a.path.compareTo(b.path);
  });
  return LocalGamesScan(
    games: withBios,
    skipped: skipped,
    unsupported: unsupported,
    archives: archives,
  );
}

final RegExp _cueFileLine =
    RegExp(r'^\s*FILE\s+(?:"([^"]+)"|(\S+))', caseSensitive: false);

List<String> _cueFiles(String text) => [
  for (final line in const LineSplitter().convert(text))
    if (_cueFileLine.firstMatch(line) case final match?)
      (match.group(1) ?? match.group(2) ?? '').trim(),
].where((name) => name.isNotEmpty).toList();

List<String> _m3uFiles(String text) => [
  for (final line in const LineSplitter().convert(text))
    if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.trim(),
];

/// One `<game>` of a `gamelist.xml`, as written (paths not resolved).
class _GamelistEntry {
  const _GamelistEntry({
    required this.path,
    this.name,
    this.image,
    this.description,
  });
  final String path;
  final String? name;
  final String? image;
  final String? description;
}

final RegExp _gameBlock = RegExp(
  r'<game(?:\s[^>]*)?>(.*?)</game>',
  dotAll: true,
  caseSensitive: false,
);

String? _xmlField(String block, String tag) {
  final match = RegExp(
    '<$tag(?:\\s[^>]*)?>(.*?)</$tag>',
    dotAll: true,
    caseSensitive: false,
  ).firstMatch(block);
  if (match == null) return null;
  var value = match.group(1)!.trim();
  final cdata = RegExp(r'^<!\[CDATA\[(.*)\]\]>$', dotAll: true)
      .firstMatch(value);
  value = cdata != null ? cdata.group(1)!.trim() : _xmlUnescape(value);
  return value.isEmpty ? null : value;
}

String _xmlUnescape(String s) => s.replaceAllMapped(
  RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);'),
  (m) {
    final code = m.group(1)!;
    switch (code) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
    }
    final value = code.startsWith('#x')
        ? int.tryParse(code.substring(2), radix: 16)
        : int.tryParse(code.substring(1));
    return value == null ? m.group(0)! : String.fromCharCode(value);
  },
);

/// Reads the `<game>` entries of an ES-DE / EmulationStation `gamelist.xml`:
/// `path`, `name`, `image` and `desc`, paths left as written (usually
/// relative to the file, like `./Game.sfc`). Entries without a path are
/// dropped.
@visibleForTesting
List<({String path, String? name, String? image, String? description})>
parseLocalGamelist(String xml) => [
  for (final match in _gameBlock.allMatches(xml))
    if (_xmlField(match.group(1)!, 'path') case final path?)
      (
        path: path,
        name: _xmlField(match.group(1)!, 'name'),
        image: _xmlField(match.group(1)!, 'image'),
        description: _xmlField(match.group(1)!, 'desc'),
      ),
];

// ---------------------------------------------------------------------------
// Store
// ---------------------------------------------------------------------------

/// The chosen folder and the last list of device games, kept as JSON in the
/// app's support storage (`games/local_games.json`).
class LocalGamesStore extends ChangeNotifier {
  LocalGamesStore({Future<Directory> Function()? storageDirectory})
    : _storageDirectory = storageDirectory ?? _defaultStorageDirectory;

  static LocalGamesStore? _instance;

  /// Shared store, created on first use.
  static LocalGamesStore get instance => _instance ??= LocalGamesStore();

  @visibleForTesting
  static set instance(LocalGamesStore value) => _instance = value;

  static const String _fileName = 'local_games.json';
  static const int _format = 1;

  static Future<Directory> _defaultStorageDirectory() async {
    // tvOS refuses Application Support, as in GameStorage.
    final base = PlatformDetection.isAppleTV
        ? await getApplicationCacheDirectory()
        : await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'games'));
  }

  final Future<Directory> Function() _storageDirectory;

  String? _rootPath;
  List<LocalGame> _games = const [];
  Map<String, LocalGame> _byId = const {};
  DateTime? _lastScan;
  bool _scanning = false;
  Future<void>? _loading;
  Future<LocalGamesScan?>? _rescanning;

  String? get rootPath => _rootPath;
  List<LocalGame> get games => _games;
  DateTime? get lastScan => _lastScan;

  /// Files the last scan left out because VJOD can't read their format (see
  /// [LocalGamesScan.unsupported] and [LocalGamesScan.archives]).
  int get unsupportedFiles => _unsupported;
  int get unsupportedArchives => _archives;
  int _unsupported = 0;
  int _archives = 0;
  bool get scanning => _scanning;

  LocalGame? byId(String id) => _byId[id];

  /// Reads the JSON file. Later calls wait for the first one.
  Future<void> load() =>
      _loading ??= _load().whenComplete(() => _loaded = true);

  /// Whether [load] has finished: [games] is then the saved list. Screens
  /// that also show the server's games don't wait for it (a slow storage
  /// read must not hold the server's list back); they take [games] as it is.
  bool get loaded => _loaded;
  bool _loaded = false;

  Future<void> _load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, Object?>) return;
      if (decoded['format'] != _format) return;
      final root = decoded['root'];
      _rootPath = root is String && root.isNotEmpty ? root : null;
      final last = decoded['lastScan'];
      _lastScan = last is num
          ? DateTime.fromMillisecondsSinceEpoch(last.toInt())
          : null;
      final unsupported = decoded['unsupported'];
      final archives = decoded['archives'];
      _unsupported = unsupported is num ? unsupported.toInt() : 0;
      _archives = archives is num ? archives.toInt() : 0;
      final rawGames = decoded['games'];
      if (rawGames is List) {
        _setGames([
          for (final raw in rawGames)
            if (raw is Map<String, Object?>) LocalGame.fromJson(raw),
        ]);
      }
      notifyListeners();
    } catch (_) {
      // Corrupt or unreadable: start empty, the next scan rewrites it.
    }
  }

  /// Saves [path] as the folder to scan (null forgets it and empties the
  /// list), then scans it.
  Future<void> setRoot(String? path) async {
    await load();
    final normalized =
        path == null || path.trim().isEmpty ? null : p.normalize(path);
    _rootPath = normalized;
    if (normalized == null) {
      _setGames(const []);
      _lastScan = null;
      _unsupported = _archives = 0;
      await _save();
      notifyListeners();
      return;
    }
    await _save();
    notifyListeners();
    await rescan();
  }

  /// Scans [rootPath] if it exists, saves and notifies. Returns null when
  /// there is no folder or it is missing (an SD card that is out), in which
  /// case the last list is kept.
  Future<LocalGamesScan?> rescan() {
    final running = _rescanning;
    if (running != null) return running;
    final future = _rescan();
    _rescanning = future;
    return future.whenComplete(() => _rescanning = null);
  }

  /// How old the last scan may be before [rescanIfStale] scans again.
  static const Duration staleAfter = Duration(minutes: 10);

  /// Whether a folder is set and its last scan is missing or older than
  /// [maxAge] at [now].
  bool scanIsStale({DateTime? now, Duration maxAge = staleAfter}) {
    if (_rootPath == null) return false;
    final last = _lastScan;
    if (last == null) return true;
    return (now ?? DateTime.now()).difference(last) > maxAge;
  }

  /// Loads the store, then scans again when [scanIsStale]. Called when the
  /// games library opens, so new games show without a trip to Settings.
  /// Returns null when no scan was needed.
  Future<LocalGamesScan?> rescanIfStale({DateTime? now}) async {
    await load();
    if (!scanIsStale(now: now)) return null;
    return rescan();
  }

  Future<LocalGamesScan?> _rescan() async {
    await load();
    final root = _rootPath;
    if (root == null) return null;
    final dir = Directory(root);
    if (!await dir.exists()) return null;
    _scanning = true;
    notifyListeners();
    try {
      final scan = await scanLocalGames(dir);
      // The folder may have changed while scanning.
      if (_rootPath != root) return scan;
      _setGames(scan.games);
      _unsupported = scan.unsupported;
      _archives = scan.archives;
      _lastScan = DateTime.now();
      await _save();
      return scan;
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  void _setGames(List<LocalGame> games) {
    _games = List.unmodifiable(games);
    _byId = {for (final g in games) g.id: g};
  }

  Future<File> _file() async {
    final dir = await _storageDirectory();
    return File(p.join(dir.path, _fileName));
  }

  Future<void> _save() async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode({
        'format': _format,
        'root': _rootPath,
        'lastScan': _lastScan?.millisecondsSinceEpoch,
        'unsupported': _unsupported,
        'archives': _archives,
        'games': [for (final g in _games) g.toJson()],
      }));
      await tmp.rename(file.path);
    } catch (_) {
      // Best effort: the list is rebuilt by the next scan.
    }
  }
}
