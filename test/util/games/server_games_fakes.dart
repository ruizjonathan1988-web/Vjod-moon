// Faux serveur pour les tests des jeux du serveur.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/server_games_setup.dart';
import 'package:server_core/server_core.dart';

VirtualFolderInfo fakeFolder(String name, String id, List<String> paths) =>
    VirtualFolderInfo(name: name, itemId: id, locations: paths);

class FakeLibraries implements AdminLibraryApi {
  FakeLibraries(this.folders);
  List<VirtualFolderInfo> folders;
  final added = <String>[];
  final addedPaths = <String>[];
  String? addedType = 'non appelé';

  @override
  Future<List<VirtualFolderInfo>> getVirtualFolders() async => folders;

  @override
  Future<void> addVirtualFolder({
    required String name,
    String? collectionType,
    List<String>? paths,
    Map<String, dynamic>? libraryOptions,
    bool refreshLibrary = false,
  }) async {
    added.add(name);
    addedType = collectionType;
    folders = [...folders, fakeFolder(name, 'nouvel-id', paths ?? const [])];
  }

  @override
  Future<Map<String, dynamic>> getAvailableLibraryOptions(
    String? contentType,
  ) async => {};

  @override
  Future<void> addMediaPath(
    String libraryName,
    String path, {
    bool refreshLibrary = false,
    String? libraryId,
  }) async {
    addedPaths.add('$libraryName:$path');
    folders = [
      for (final f in folders)
        f.name == libraryName
            ? fakeFolder(f.name, f.itemId, [...f.locations, path])
            : f,
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePlugins implements AdminPluginsApi {
  FakePlugins(this.config, {this.installed = true});
  Map<String, dynamic> config;
  final bool installed;
  final saved = <Map<String, dynamic>>[];

  @override
  Future<List<PluginInfo>> getInstalledPlugins() async => [
    if (installed) const PluginInfo(name: 'Moonbase', id: moonbasePluginId),
  ];

  @override
  Future<Map<String, dynamic>> getPluginConfiguration(String pluginId) async {
    expect(pluginId, moonbasePluginId);
    return config;
  }

  @override
  Future<void> updatePluginConfiguration(
    String pluginId,
    Map<String, dynamic> config,
  ) async {
    expect(pluginId, moonbasePluginId);
    saved.add(config);
    this.config = config;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeEnvironment implements AdminEnvironmentApi {
  FakeEnvironment(this.existing, {this.contents = const []});
  final Set<String> existing;
  final List<Map<String, dynamic>> contents;

  @override
  Future<List<Map<String, dynamic>>> getDirectoryContents(
    String path, {
    bool? includeFiles,
    bool? includeDirectories,
  }) async => contents;

  @override
  Future<void> validatePath(
    String path, {
    bool writable = false,
    bool? isFile,
  }) async {
    if (!existing.any((e) => samePath(e, path))) throw Exception('404');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeItems implements AdminItemsApi {
  final refreshed = <String>[];

  @override
  Future<void> refreshItem(
    String itemId, {
    bool? recursive,
    bool? replaceAllMetadata,
    bool? replaceAllImages,
    bool? regenerateTrickplay,
    MetadataRefreshMode metadataRefreshMode =
        MetadataRefreshMode.defaultRefresh,
    MetadataRefreshMode imageRefreshMode = MetadataRefreshMode.defaultRefresh,
  }) async {
    expect(recursive, isTrue);
    refreshed.add(itemId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

