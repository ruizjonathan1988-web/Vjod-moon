// VJOD 5.50 : VJOD installe lui-même l'émulateur utile, depuis son site
// officiel, avec la permission qu'il a déjà pour ses propres mises à jour.
// La personne n'appuie qu'une fois sur « Installer » (Android l'exige pour
// une nouvelle appli). Si quoi que ce soit échoue, le Play Store prend le
// relais.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'external_emulators.dart';

/// Où trouver l'APK officiel d'un émulateur.
class EmulatorApkSource {
  const EmulatorApkSource.github(this.repo, {this.preferAsset}) : page = null, pattern = null;
  const EmulatorApkSource.page(this.page, this.pattern) : repo = null, preferAsset = null;

  /// Dépôt GitHub `owner/nom` : l'APK de la dernière version publiée.
  final String? repo;

  /// Un morceau du nom de fichier à préférer quand il y a plusieurs APK.
  final String? preferAsset;

  /// Page de téléchargement officielle et le lien d'APK à y chercher.
  final String? page;
  final String? pattern;
}

/// Les sources officielles, par émulateur.
const Map<String, EmulatorApkSource> emulatorApkSources = {
  'melonds': EmulatorApkSource.github('rafaelvcaetano/melonDS-android', preferAsset: 'gitHub'),
  'flycast': EmulatorApkSource.github('flyinghead/flycast'),
  'ppsspp': EmulatorApkSource.page('https://www.ppsspp.org/download', r'(?:https://www\.ppsspp\.org)?/files/[0-9_]+/ppsspp\.apk'),
  'dolphin': EmulatorApkSource.page('https://dolphin-emu.org/download/', r'https://dl\.dolphin-emu\.org/releases/[A-Za-z0-9._-]+/dolphin-[A-Za-z0-9._-]+\.apk'),
};

/// L'APK à prendre parmi les fichiers d'une version GitHub. Pur, testé.
String? pickGithubApk(List<String> names, {String? prefer}) {
  final apks = [for (final n in names) if (n.toLowerCase().endsWith('.apk')) n];
  if (apks.isEmpty) return null;
  if (prefer != null) {
    for (final n in apks) {
      if (n.toLowerCase().contains(prefer.toLowerCase())) return n;
    }
  }
  // Ni x86 ni version de débogage si on a le choix.
  for (final n in apks) {
    final l = n.toLowerCase();
    if (!l.contains('x86') && !l.contains('debug')) return n;
  }
  return apks.first;
}

/// Le premier lien d'APK de [html] (le plus récent est en haut). Pur, testé.
Uri? findApkLink(String html, String pattern, Uri page) {
  final m = RegExp(pattern).firstMatch(html);
  if (m == null) return null;
  return page.resolve(m.group(0)!);
}

const _apkChannel = MethodChannel('org.moonfin.androidtv/perso_update');

abstract final class EmulatorInstaller {
  /// Sans réponse pendant ce temps, on n'attend plus : Play Store.
  static const _silence = Duration(seconds: 30);

  static Future<bool> _canInstall() async =>
      await _apkChannel.invokeMethod<bool>('canInstall') ?? true;

  /// Ouvre l'autorisation d'installer et attend le retour dans VJOD. Faux si
  /// cet appareil n'a pas cet écran.
  static Future<bool> _askPermission() async {
    final back = Completer<void>();
    final listener = AppLifecycleListener(
      onResume: () {
        if (!back.isCompleted) back.complete();
      },
    );
    try {
      if (await _apkChannel.invokeMethod<bool>('openInstallSettings') != true) return false;
      await back.future.timeout(const Duration(minutes: 10), onTimeout: () {});
      return true;
    } finally {
      listener.dispose();
    }
  }

  static Future<Uri?> _apkUrl(EmulatorApkSource source, HttpClient client) async {
    if (source.repo != null) {
      final req = await client.getUrl(Uri.parse('https://api.github.com/repos/${source.repo}/releases/latest'));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close();
      if (res.statusCode != 200) return null;
      final json = jsonDecode(await res.transform(utf8.decoder).join());
      if (json is! Map) return null;
      final assets = [for (final a in (json['assets'] as List? ?? const [])) if (a is Map) a];
      final name = pickGithubApk([for (final a in assets) '${a['name']}'], prefer: source.preferAsset);
      if (name == null) return null;
      final asset = assets.firstWhere((a) => a['name'] == name);
      return Uri.tryParse('${asset['browser_download_url']}');
    }
    final page = Uri.parse(source.page!);
    final res = await (await client.getUrl(page)).close();
    if (res.statusCode != 200) return null;
    return findApkLink(await res.transform(utf8.decoder).join(), source.pattern!, page);
  }

  /// Télécharge et lance l'installation. Faux : passer par le Play Store.
  /// [wanted] devient faux quand la fenêtre est fermée : tout s'arrête.
  static Future<bool> install(
    ExternalEmulator emulator,
    ValueNotifier<double?> progress, {
    required bool Function() wanted,
  }) async {
    final source = emulatorApkSources[emulator.id];
    if (source == null || !ExternalEmulators.supported) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      if (!await _canInstall()) {
        // L'autorisation donnée, la suite se fait toute seule : VJOD ne
        // propose l'émulateur qu'une fois.
        if (!await _askPermission()) return false;
        if (!wanted() || !await _canInstall()) return true;
      }
      final url = await _apkUrl(source, client).timeout(_silence);
      if (!wanted()) return true;
      if (url == null || url.scheme != 'https') return false;
      final dir = Directory('${(await getApplicationCacheDirectory()).path}/emulateurs');
      await dir.create(recursive: true);
      final file = File('${dir.path}/${emulator.id}.apk');
      final res = await (await client.getUrl(url)).close().timeout(_silence);
      if (res.statusCode != 200) return false;
      final total = res.contentLength;
      var received = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in res.timeout(_silence)) {
          if (!wanted()) return true;
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) progress.value = received / total;
        }
      } finally {
        await sink.close();
      }
      progress.value = null;
      await _apkChannel.invokeMethod<bool>('installApk', {'path': file.path});
      return true;
    } catch (e) {
      debugPrint('[Émulateurs] installation : $e');
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

/// Installe [emulator] en montrant l'avancement ; Play Store si ça échoue.
Future<void> installEmulatorWithProgress(BuildContext context, ExternalEmulator emulator) async {
  final progress = ValueNotifier<double?>(null);
  // Celui de showDialog : le panneau des réglages a le sien, et c'est sa page
  // qui se fermait à la place de la fenêtre.
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text('Installation de ${emulator.name}'),
      content: ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (_, v, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Téléchargement depuis le site officiel…'),
            const SizedBox(height: 16),
            LinearProgressIndicator(value: v),
          ],
        ),
      ),
      actions: [
        // Sans focus d'office : OK tenu un peu longtemps sur « Installer »
        // annulerait aussitôt.
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Annuler'),
        ),
      ],
    ),
  ).whenComplete(() => open = false);
  final ok = await EmulatorInstaller.install(emulator, progress, wanted: () => open);
  if (!open) return; // Fermée par la personne : on n'ouvre plus rien.
  navigator.pop();
  if (!ok) await ExternalEmulators.openStore(emulator.storePackage);
}
