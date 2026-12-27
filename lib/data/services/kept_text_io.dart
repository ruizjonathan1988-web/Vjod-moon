import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../util/platform_detection.dart';

Future<File> _file(String name) async {
  final dir = PlatformDetection.isAppleTV
      ? await getApplicationCacheDirectory()
      : await getApplicationSupportDirectory();
  return File('${dir.path}/$name');
}

Future<String?> readKeptText(String name) async {
  final file = await _file(name);
  return file.existsSync() ? file.readAsString() : null;
}

Future<void> writeKeptText(String name, String text) async {
  await (await _file(name)).writeAsString(text, flush: true);
}

Future<void> deleteKeptText(String name) async {
  final file = await _file(name);
  if (file.existsSync()) await file.delete();
}

Future<void> clearKeptTextInBrowser() async {}
