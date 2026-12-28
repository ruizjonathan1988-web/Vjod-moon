// Tous les films, ou toutes les séries, qui sont sur le serveur : ce que
// montre « Sur le serveur » dans Films et Séries, page après page.
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../models/aggregated_item.dart';
import '../library_scope_service.dart';

enum ServerLibrarySort {
  recent('DateCreated,SortName', 'Descending'),
  name('SortName', 'Ascending'),
  rating('CommunityRating,SortName', 'Descending'),
  year('ProductionYear,SortName', 'Descending');

  const ServerLibrarySort(this.by, this.order);
  final String by;
  final String order;

  /// Le même ordre que le serveur, pour réunir plusieurs bibliothèques.
  int compare(AggregatedItem a, AggregatedItem b) {
    String title(AggregatedItem i) => (i.sortName ?? i.name).toLowerCase();
    String added(AggregatedItem i) => i.rawData['DateCreated']?.toString() ?? '';
    final first = switch (this) {
      recent => added(b).compareTo(added(a)),
      name => 0,
      rating => (b.communityRating ?? 0).compareTo(a.communityRating ?? 0),
      year => (b.productionYear ?? 0).compareTo(a.productionYear ?? 0),
    };
    return first != 0 ? first : title(a).compareTo(title(b));
  }
}

/// Une page de la bibliothèque. [next] : où commence la suite, null à la fin.
typedef ServerLibraryPage = ({List<AggregatedItem> items, int total, int? next});

class ServerLibrary {
  final MediaServerClient client;

  /// Les bibliothèques cachées par le profil restent cachées.
  final LibraryScopeService? scope;

  const ServerLibrary(this.client, {this.scope});

  factory ServerLibrary.current() {
    final getIt = GetIt.instance;
    return ServerLibrary(
      getIt<MediaServerClient>(),
      scope: getIt.isRegistered<LibraryScopeService>() ? getIt<LibraryScopeService>() : null,
    );
  }

  static const pageSize = 60;

  Future<ServerLibraryPage> page({
    required bool series,
    required ServerLibrarySort sort,
    int start = 0,
  }) async {
    final types = [series ? 'Series' : 'Movie'];
    final visible = await scope?.visibleLibraryIds(types);
    if (visible != null && visible.length > 1) {
      // Quelques bibliothèques en vue, d'autres cachées : le serveur ne sait
      // pas les trier ensemble, on les lit entières et on les réunit.
      final all = await Future.wait([
        for (final id in visible) _read(types, sort, parentId: id),
      ]);
      final seen = <String>{};
      final items = [
        for (final part in all)
          for (final item in part.items)
            if (seen.add(item.id)) item,
      ]..sort(sort.compare);
      return (items: items, total: items.length, next: null);
    }
    final part = await _read(types, sort, parentId: visible?.single, start: start, limit: pageSize);
    final reached = start + part.raw;
    return (
      items: part.items,
      total: part.total,
      next: part.raw == 0 || reached >= part.total ? null : reached,
    );
  }

  Future<({List<AggregatedItem> items, int raw, int total})> _read(
    List<String> types,
    ServerLibrarySort sort, {
    String? parentId,
    int? start,
    int? limit,
  }) async {
    final res = await client.itemsApi.getItems(
      parentId: parentId,
      includeItemTypes: types,
      recursive: true,
      collapseBoxSetItems: false,
      sortBy: sort.by,
      sortOrder: sort.order,
      startIndex: start,
      limit: limit,
      fields: 'DateCreated,SortName',
      enableImageTypes: 'Primary',
      imageTypeLimit: 1,
      enableTotalRecordCount: true,
    );
    final list = res['Items'];
    // Une réponse sans liste est une panne, pas une bibliothèque vide.
    if (list is! List) throw const FormatException('Items manquant');
    final items = [
      for (final raw in list.whereType<Map>())
        if (raw['Id'] case final id?)
          AggregatedItem(id: '$id', serverId: '${raw['ServerId'] ?? ''}', rawData: raw.cast<String, dynamic>()),
    ];
    final total = res['TotalRecordCount'];
    return (items: items, raw: list.length, total: total is num ? total.toInt() : list.length);
  }
}
