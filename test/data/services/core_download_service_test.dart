import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/core_download_service.dart';
import 'package:moonfin/util/game_cores.dart';
// Transitive via path_provider; not worth promoting to a direct pubspec.yaml
// dependency just for this test-only fake.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';

  @override
  Future<String?> getApplicationCachePath() async => '$root/cache';
}

/// Le serveur des émulateurs : une archive avec [core] dedans.
class _Buildbot implements HttpClientAdapter {
  List<int> core = const [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final archive = Archive()
      ..add(ArchiveFile.bytes('snes9x_libretro.so', core));
    return ResponseBody.fromBytes(ZipEncoder().encode(archive), 200);
  }

  @override
  void close({bool force = false}) {}
}

/// L'installation d'un émulateur : entière, ou rien.
void main() {
  late Directory root;
  late _Buildbot buildbot;
  late CoreDownloadService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('core_download_test');
    PathProviderPlatform.instance = _FakePathProvider(root.path);
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    buildbot = _Buildbot();
    service = CoreDownloadService(
      store,
      dio: Dio()..httpClientAdapter = buildbot,
    );
  });

  tearDown(() => root.delete(recursive: true));

  test('un émulateur installé est entier, sans reste à côté', () async {
    buildbot.core = [1, 2, 3, 4];
    expect(await installedCorePath('snes9x'), isNull);

    await service.download('snes9x');

    final path = (await installedCorePath('snes9x'))!;
    expect(await File(path).readAsBytes(), [1, 2, 3, 4]);
    expect(service.isInstalled('snes9x'), isTrue);
    expect(await File(path).parent.list().length, 1);
  });

  test('une écriture qui échoue laisse l\'ancien émulateur entier', () async {
    buildbot.core = [1, 2, 3, 4];
    await service.download('snes9x');
    final path = (await installedCorePath('snes9x'))!;

    // Un dossier à la place du fichier provisoire : l'écriture échoue.
    await Directory('$path.part').create();
    buildbot.core = [9, 9, 9, 9];
    await expectLater(
      service.download('snes9x'),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(path).readAsBytes(), [1, 2, 3, 4]);
  });
}
