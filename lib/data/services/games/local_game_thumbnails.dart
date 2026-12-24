import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Box art for games stored on the device itself, fetched straight from
/// libretro's thumbnail server.
///
/// Server games get their art through the Moonbase plugin ([gameThumbUrl] in
/// `lib/util/game_library.dart`) because libretro sends no CORS headers and a
/// browser refuses the images. Local games only exist on native platforms,
/// where CORS does not apply, so the client asks libretro directly and keeps
/// what it finds in a small disk cache.

/// Host serving the libretro-thumbnails collection over HTTPS.
const String libretroThumbnailHost = 'thumbnails.libretro.com';

/// A system as libretro-thumbnails files it.
class LibretroThumbnailSystem {
  const LibretroThumbnailSystem({required this.folders, required this.label});

  /// Folder names on [libretroThumbnailHost], most likely first. Some systems
  /// the client treats as one (Game Boy and Game Boy Color, WonderSwan and
  /// WonderSwan Color, ...) are split in two by libretro, so both are tried.
  final List<String> folders;

  /// Short system name for the placeholder cover.
  final String label;
}

/// System key to libretro-thumbnails folder(s).
///
/// The keys are the system/core names the Moonbase server and the client
/// already use (see `emulatorJsSystemCores` in `lib/util/game_cores.dart`):
/// `nes`, `snes`, `gb`, `gba`, `segaMD`, `segaMS`, `segaGG`, `psx`, `arcade`,
/// `n64`, `psp`, `nds`, `pce`, `atari2600`, `atari7800`, `lynx`, `ws`, `ngp`,
/// `vb`, plus `mame` (the EmulatorJS-only arcade core) and the colour
/// variants `gbc`, `wsc` and `ngpc` a local scan may report on its own.
/// Lookups ignore case.
const Map<String, LibretroThumbnailSystem> libretroThumbnailSystems = {
  'nes': LibretroThumbnailSystem(
    folders: ['Nintendo - Nintendo Entertainment System'],
    label: 'NES',
  ),
  'snes': LibretroThumbnailSystem(
    folders: ['Nintendo - Super Nintendo Entertainment System'],
    label: 'Super Nintendo',
  ),
  'gb': LibretroThumbnailSystem(
    folders: ['Nintendo - Game Boy', 'Nintendo - Game Boy Color'],
    label: 'Game Boy',
  ),
  'gbc': LibretroThumbnailSystem(
    folders: ['Nintendo - Game Boy Color', 'Nintendo - Game Boy'],
    label: 'Game Boy Color',
  ),
  'gba': LibretroThumbnailSystem(
    folders: ['Nintendo - Game Boy Advance'],
    label: 'Game Boy Advance',
  ),
  'segamd': LibretroThumbnailSystem(
    folders: ['Sega - Mega Drive - Genesis'],
    label: 'Mega Drive',
  ),
  'segams': LibretroThumbnailSystem(
    folders: ['Sega - Master System - Mark III'],
    label: 'Master System',
  ),
  'segagg': LibretroThumbnailSystem(
    folders: ['Sega - Game Gear'],
    label: 'Game Gear',
  ),
  'psx': LibretroThumbnailSystem(
    folders: ['Sony - PlayStation'],
    label: 'PlayStation',
  ),
  'psp': LibretroThumbnailSystem(
    folders: ['Sony - PlayStation Portable'],
    label: 'PSP',
  ),
  'n64': LibretroThumbnailSystem(
    folders: ['Nintendo - Nintendo 64'],
    label: 'Nintendo 64',
  ),
  'nds': LibretroThumbnailSystem(
    folders: ['Nintendo - Nintendo DS'],
    label: 'Nintendo DS',
  ),
  'pce': LibretroThumbnailSystem(
    folders: ['NEC - PC Engine - TurboGrafx 16'],
    label: 'PC Engine',
  ),
  'atari2600': LibretroThumbnailSystem(
    folders: ['Atari - 2600'],
    label: 'Atari 2600',
  ),
  'atari7800': LibretroThumbnailSystem(
    folders: ['Atari - 7800'],
    label: 'Atari 7800',
  ),
  'lynx': LibretroThumbnailSystem(
    folders: ['Atari - Lynx'],
    label: 'Atari Lynx',
  ),
  'ws': LibretroThumbnailSystem(
    folders: ['Bandai - WonderSwan', 'Bandai - WonderSwan Color'],
    label: 'WonderSwan',
  ),
  'wsc': LibretroThumbnailSystem(
    folders: ['Bandai - WonderSwan Color', 'Bandai - WonderSwan'],
    label: 'WonderSwan Color',
  ),
  'ngp': LibretroThumbnailSystem(
    folders: ['SNK - Neo Geo Pocket', 'SNK - Neo Geo Pocket Color'],
    label: 'Neo Geo Pocket',
  ),
  'ngpc': LibretroThumbnailSystem(
    folders: ['SNK - Neo Geo Pocket Color', 'SNK - Neo Geo Pocket'],
    label: 'Neo Geo Pocket Color',
  ),
  'vb': LibretroThumbnailSystem(
    folders: ['Nintendo - Virtual Boy'],
    label: 'Virtual Boy',
  ),
  'dc': LibretroThumbnailSystem(
    folders: ['Sega - Dreamcast'],
    label: 'Dreamcast',
  ),
  'gamecube': LibretroThumbnailSystem(
    folders: ['Nintendo - GameCube'],
    label: 'GameCube',
  ),
  'arcade': LibretroThumbnailSystem(
    folders: ['FBNeo - Arcade Games', 'MAME'],
    label: 'Arcade',
  ),
  'mame': LibretroThumbnailSystem(
    folders: ['MAME', 'FBNeo - Arcade Games'],
    label: 'Arcade',
  ),
};

/// The libretro-thumbnails entry for [system], or null for an unknown one.
LibretroThumbnailSystem? libretroThumbnailSystem(String system) =>
    libretroThumbnailSystems[system.trim().toLowerCase()];

/// Folders to search for [system], most likely first. Empty when unknown.
List<String> libretroThumbnailFolders(String system) =>
    libretroThumbnailSystem(system)?.folders ?? const <String>[];

/// Label shown on the placeholder cover: the known system name, or the raw
/// key upper-cased.
String localGameSystemLabel(String system) =>
    libretroThumbnailSystem(system)?.label ?? system.trim().toUpperCase();

final RegExp _libretroForbiddenChars = RegExp(r'[&*/:`<>?\\|"]');

/// [name] with the characters libretro-thumbnails cannot store in a file
/// name (`&*/:`<>?\|"`) replaced by `_`, as RetroArch does.
String libretroSafeName(String name) =>
    name.replaceAll(_libretroForbiddenChars, '_');

/// URL of [name]'s thumbnail in [folder]. [kind] is `Named_Boxarts`,
/// `Named_Snaps` or `Named_Titles`.
Uri libretroThumbnailUrlInFolder(
  String folder,
  String name, {
  String kind = 'Named_Boxarts',
}) => Uri(
  scheme: 'https',
  host: libretroThumbnailHost,
  pathSegments: [folder, kind, '${libretroSafeName(name)}.png'],
);

/// URL of [title]'s thumbnail in the first libretro folder for [system], or
/// null when [system] is unknown or [title] is blank.
Uri? libretroThumbnailUrl(
  String system,
  String title, {
  String kind = 'Named_Boxarts',
}) {
  final folders = libretroThumbnailFolders(system);
  final name = title.trim();
  if (folders.isEmpty || name.isEmpty) return null;
  return libretroThumbnailUrlInFolder(folders.first, name, kind: kind);
}

final RegExp _romExtension = RegExp(r'\.[A-Za-z0-9]{1,4}$');
final RegExp _bracketTags = RegExp(r'\s*(\([^)]*\)|\[[^\]]*\])');
final RegExp _spaces = RegExp(r'\s+');

/// Region tags appended, in this order, to a name stripped of its tags.
const List<String> libretroRegionSuffixes = [
  '(USA)',
  '(Europe)',
  '(World)',
  '(France)',
  '(Japan)',
];

/// [fileName] without a short trailing extension (`.nes`, `.zip`, `.7z`...).
/// A dot followed by a space ("Dr. Mario") is kept.
String stripRomExtension(String fileName) {
  final name = fileName.trim();
  final match = _romExtension.firstMatch(name);
  if (match == null || match.start == 0) return name;
  return name.substring(0, match.start).trim();
}

/// Names to try on libretro for one ROM, in order: [canonicalName] when
/// given (the exact No-Intro/Redump name, e.g. from a CRC match, which is
/// what libretro files its art under), the name as given, the name without
/// its `(...)` and `[...]` tags, then that bare name with each of
/// [libretroRegionSuffixes]. Duplicates and blanks are dropped.
List<String> libretroNameCandidates(
  String fileNameWithoutExt, {
  String? canonicalName,
}) {
  final canonical = (canonicalName ?? '').trim().replaceAll(_spaces, ' ');
  final original = fileNameWithoutExt.trim().replaceAll(_spaces, ' ');
  final bare = original.replaceAll(_bracketTags, '').replaceAll(_spaces, ' ').trim();
  final ordered = <String>[
    canonical,
    original,
    bare,
    if (bare.isNotEmpty)
      for (final suffix in libretroRegionSuffixes) '$bare $suffix',
  ];
  final seen = <String>{};
  return [
    for (final name in ordered)
      if (name.isNotEmpty && seen.add(name)) name,
  ];
}

/// Downloads [url]. Returns the body on success, null when the server says
/// the file does not exist (4xx), and throws on anything transient (network
/// down, 5xx), which is then not remembered as a miss.
typedef LocalThumbnailFetcher = Future<Uint8List?> Function(Uri url);

/// Finds and caches libretro box art for games stored on the device.
class LocalGameThumbnails {
  LocalGameThumbnails({
    LocalThumbnailFetcher? fetch,
    Future<Directory> Function()? cacheRoot,
    DateTime Function()? now,
    this.maxConcurrentRequests = 2,
    this.missRetryAfter = const Duration(days: 7),
  }) : _fetch = fetch ?? _dioFetcher(),
       _cacheRoot = cacheRoot ?? getApplicationCacheDirectory,
       _now = now ?? DateTime.now;

  /// The instance the widgets share, so the in-flight and concurrency limits
  /// hold app-wide.
  static final LocalGameThumbnails instance = LocalGameThumbnails();

  final LocalThumbnailFetcher _fetch;
  final Future<Directory> Function() _cacheRoot;
  final DateTime Function() _now;

  /// Requests to libretro allowed at once.
  final int maxConcurrentRequests;

  /// How long a remembered miss holds before libretro is asked again.
  final Duration missRetryAfter;

  final Map<String, Future<File?>> _inFlight = <String, Future<File?>>{};
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _activeRequests = 0;
  Future<Directory>? _directory;

  /// The cached box art for [fileNameOrTitle] on [system], downloading it
  /// from libretro the first time. [canonicalName], the exact No-Intro or
  /// Redump name when known, is tried before the names derived from
  /// [fileNameOrTitle]. Null on the web, for an unknown system, when libretro
  /// has nothing (remembered for [missRetryAfter]) or when the network fails
  /// (not remembered).
  Future<File?> thumbnailFor(
    String system,
    String fileNameOrTitle, {
    String? canonicalName,
  }) {
    if (kIsWeb) return Future<File?>.value(null);
    final folders = libretroThumbnailFolders(system);
    final name = stripRomExtension(fileNameOrTitle);
    final canonical = canonicalName?.trim() ?? '';
    if (folders.isEmpty || (name.isEmpty && canonical.isEmpty)) {
      return Future<File?>.value(null);
    }
    // The canonical name is part of the key: once a CRC match supplies one,
    // an earlier miss recorded under the bare file name does not block it.
    final key = localThumbnailCacheKey(
      system,
      canonical.isEmpty ? name : '$name|$canonical',
    );
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final future = _resolve(
      key,
      folders,
      libretroNameCandidates(name, canonicalName: canonical),
    );
    _inFlight[key] = future;
    future.whenComplete(() => _inFlight.remove(key)).ignore();
    return future;
  }

  Future<File?> _resolve(
    String key,
    List<String> folders,
    List<String> candidates,
  ) async {
    try {
      final dir = await (_directory ??= _openDirectory());
      final png = File(p.join(dir.path, '$key.png'));
      if (await png.exists() && await png.length() > 0) return png;

      final miss = File(p.join(dir.path, '$key.none'));
      if (await miss.exists() && !await _missExpired(miss)) return null;

      for (final candidate in candidates) {
        for (final folder in folders) {
          final url = libretroThumbnailUrlInFolder(folder, candidate);
          final Uint8List? bytes;
          try {
            bytes = await _limited(() => _fetch(url));
          } catch (_) {
            // Offline or libretro unwell: give up for now without
            // remembering a miss, so the next display tries again.
            return null;
          }
          if (bytes != null && isPngBytes(bytes)) {
            final tmp = File('${png.path}.part');
            await tmp.writeAsBytes(bytes, flush: true);
            await tmp.rename(png.path);
            if (await miss.exists()) await miss.delete();
            return png;
          }
        }
      }

      await miss.writeAsString(_now().toUtc().toIso8601String(), flush: true);
      return null;
    } catch (e) {
      debugPrint('[LocalGameThumbnails] ${candidates.first}: $e');
      return null;
    }
  }

  Future<Directory> _openDirectory() async {
    final root = await _cacheRoot();
    final dir = Directory(p.join(root.path, 'games', 'thumbs'));
    await dir.create(recursive: true);
    return dir;
  }

  Future<bool> _missExpired(File miss) async {
    DateTime? when;
    try {
      when = DateTime.tryParse((await miss.readAsString()).trim());
    } catch (_) {
      when = null;
    }
    when ??= await miss.lastModified();
    return _now().difference(when) >= missRetryAfter;
  }

  Future<T> _limited<T>(Future<T> Function() task) async {
    if (_activeRequests < maxConcurrentRequests) {
      _activeRequests++;
    } else {
      final turn = Completer<void>();
      _waiters.add(turn);
      // The releasing request hands its slot over, so the count stays.
      await turn.future;
    }
    try {
      return await task();
    } finally {
      if (_waiters.isNotEmpty) {
        // The last one asked is the card on screen: after a long scroll, it
        // must not wait for hundreds of cards already gone.
        _waiters.removeLast().complete();
      } else {
        _activeRequests--;
      }
    }
  }
}

/// Cache file stem for [name] on [system]: a SHA-1 of both, case-folded.
String localThumbnailCacheKey(String system, String name) => sha1
    .convert(utf8.encode('${system.trim().toLowerCase()}|${name.trim().toLowerCase()}'))
    .toString();

/// Whether [bytes] start with the PNG signature.
bool isPngBytes(Uint8List bytes) =>
    bytes.length > 8 &&
    bytes[0] == 0x89 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x4E &&
    bytes[3] == 0x47;

LocalThumbnailFetcher _dioFetcher() {
  Dio? dio;
  return (Uri url) async {
    dio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    final response = await dio!.getUri<List<int>>(
      url,
      options: Options(
        responseType: ResponseType.bytes,
        validateStatus: (_) => true,
      ),
    );
    final status = response.statusCode ?? 0;
    final data = response.data;
    if (status == 200 && data != null) return Uint8List.fromList(data);
    if (status >= 400 && status < 500) return null;
    throw HttpException('HTTP $status', uri: url);
  };
}
