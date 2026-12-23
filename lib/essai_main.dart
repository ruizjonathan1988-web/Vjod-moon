// Essai sur émulateur (branche d'essai seulement, jamais fusionnée) : le vrai
// lecteur de livres et de BD et la vraie installation d'une mise à jour, sans
// serveur. Un faux Jellyfin minuscule tourne dans l'appli.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rar/rar.dart';
import 'package:server_core/server_core.dart';

import 'data/database/database_connection.dart';
import 'data/database/offline_database.dart';
import 'data/repositories/offline_repository.dart';
import 'data/services/media_server_client_factory.dart';
import 'l10n/app_localizations.dart';
import 'ui/screens/playback/book_reader_screen.dart';
import 'util/http_overrides_io.dart';

const _dir = '/data/local/tmp/essai';

void note(String s) {
  // ignore: avoid_print
  print('ESSAI $s');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  configureHttpOverrides();
  final command = File('$_dir/commande').readAsStringSync().trim();
  note('commande $command');
  final parts = command.split(' ');
  try {
    switch (parts.first) {
      case 'lire':
        await _read(parts[1]);
      case 'archives':
        runApp(const _Message('archives'));
        await _archives();
      case 'maj':
        runApp(_Message('maj ${parts[1]}'));
        await _update(parts[1]);
      case 'reseau':
        runApp(const _Message('reseau'));
        await _network();
      default:
        runApp(const _Message('rien'));
    }
  } catch (e, s) {
    note('ERREUR $e\n$s');
  }
  note('fini $command');
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      MaterialApp(home: Scaffold(body: Center(child: Text('Essai $text'))));
}

Future<void> _read(String file) async {
  // Un identifiant par fichier : le lecteur retient la page de chacun.
  final id = 'livre-${file.replaceAll('.', '-')}';
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final response = request.response;
    final path = request.uri.path;
    if (path.endsWith('/Download')) {
      response.headers.contentType = ContentType.binary;
      await response.addStream(File('$_dir/$file').openRead());
    } else if (path.contains('/Items/livre')) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({
        'Id': id,
        'Name': 'Essai',
        'Type': 'Book',
        'Path': '/livres/$file',
        'UserData': <String, Object?>{},
      }));
    } else {
      response.statusCode = 404;
    }
    await response.close();
  });
  final factory = MediaServerClientFactory(
    deviceInfo: const DeviceInfo(
      id: 'essai',
      name: 'essai',
      appName: 'essai',
      appVersion: '1',
    ),
  );
  final client = factory.getClient(
    serverId: 's',
    serverType: ServerType.jellyfin,
    baseUrl: 'http://127.0.0.1:${server.port}',
  )
    ..userId = 'u'
    ..accessToken = 't';
  final getIt = GetIt.instance;
  getIt.registerSingleton<MediaServerClientFactory>(factory);
  getIt.registerSingleton<MediaServerClient>(client);
  getIt.registerSingleton<OfflineRepository>(
    OfflineRepository(OfflineDatabase(openConnection())),
  );
  runApp(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('fr'),
      home: BookReaderScreen(itemId: id, serverId: 's'),
    ),
  );
}

Future<void> _archives() async {
  final temp = await getTemporaryDirectory();
  final files = Directory(_dir).listSync().whereType<File>().where(
        (f) => f.path.endsWith('.cbr') || f.path.endsWith('.rar'),
      );
  for (final file in files.toList()..sort((a, b) => a.path.compareTo(b.path))) {
    final name = file.uri.pathSegments.last;
    final out = await Directory('${temp.path}/a').createTemp('x');
    final result = await Rar.extractRarFile(
      rarFilePath: file.path,
      destinationPath: out.path,
    );
    final entries = <String>[];
    for (final f in out.listSync(recursive: true, followLinks: false).whereType<File>()) {
      final hash = sha1.convert(f.readAsBytesSync()).toString().substring(0, 8);
      entries.add('${f.path.substring(out.path.length + 1)}=$hash');
    }
    entries.sort();
    note('archive $name ${result['success']} ${result['success'] == true ? '' : result['message']} | ${entries.join(' ; ')}');
  }
}

Future<void> _update(String apk) async {
  const channel = MethodChannel('org.moonfin.androidtv/perso_update');
  final temp = await getTemporaryDirectory();
  final file = await File('$_dir/$apk').copy('${temp.path}/vjod_update.apk');
  note('peut installer ${await channel.invokeMethod<bool>('canInstall')}');
  note('installApk ${await channel.invokeMethod<bool>('installApk', {'path': file.path})}');
}

Future<void> _network() async {
  for (final allowed in [false, true]) {
    gAllowSelfSignedCertificates = allowed;
    for (final url in [
      'https://api.github.com/repos/ruizjonathan1988-web/Vjod-moon/releases/tags/perso-latest',
      'https://github.com/',
      'https://buildbot.libretro.com/',
      'https://www.ppsspp.org/download',
      'https://dolphin-emu.org/download/',
      'https://self-signed.badssl.com/',
    ]) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      String out;
      try {
        final response = await (await client.getUrl(Uri.parse(url))).close();
        await response.drain<void>();
        out = 'code ${response.statusCode}';
      } catch (e) {
        out = e.runtimeType.toString();
      }
      client.close(force: true);
      note('reseau option=$allowed ${Uri.parse(url).host} : $out');
    }
  }
}
