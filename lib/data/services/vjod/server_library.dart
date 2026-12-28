// Tous les films, ou toutes les séries, qui sont sur le serveur : ce que
// montre « Sur le serveur » dans Films et Séries, page après page.
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../models/aggregated_item.dart';
import '../../utils/blocked_ratings.dart';
import '../library_scope_service.dart';

enum ServerLibrarySort {
  recent('DateCreated,SortName', 'Descending,Ascending'),
  name('SortName', 'Ascending'),
  rating('CommunityRating,SortName', 'Descending,Ascending'),
  year('ProductionYear,SortName', 'Descending,Ascending');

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

/// Une page de la bibliothèque. [hidden] : les titres que le contrôle parental
/// en a retirés ; [next] : où commence la suite, null à la fin.
typedef ServerLibraryPage = ({List<AggregatedItem> items, int total, int hidden, int? next});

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

  /// [count] titres à partir de [start]. Quand le contrôle parental retire une
  /// page entière, la suivante est lue : une page vide est toujours la fin.
  Future<ServerLibraryPage> page({
    required bool series,
    required ServerLibrarySort sort,
    int start = 0,
    int count = pageSize,
  }) async {
    final types = [series ? 'Series' : 'Movie'];
    final visible = await scope?.visibleLibraryIds(types);
    var from = start;
    var hidden = 0;
    while (true) {
      final part = await _slice(types, sort, visible, from, count);
      final items = withoutBlockedItems(part.items);
      hidden += part.items.length - items.length;
      from += part.raw;
      final next = part.raw == 0 || from >= part.total ? null : from;
      if (items.isNotEmpty || next == null) {
        return (items: items, total: part.total, hidden: hidden, next: next);
      }
    }
  }

  Future<({List<AggregatedItem> items, int raw, int total})> _slice(
    List<String> types,
    ServerLibrarySort sort,
    List<String>? visible,
    int start,
    int count,
  ) async {
    if (visible == null || visible.length < 2) {
      return _read(types, sort, parentId: visible?.firstOrNull, start: start, limit: count);
    }
    // Quelques bibliothèques en vue, d'autres cachées : le serveur ne sait pas
    // trier les premières ensemble. Les [start] + [count] premiers titres de
    // chacune suffisent pour connaître ceux de l'ensemble.
    final all = await Future.wait([
      for (final id in visible) _read(types, sort, parentId: id, start: 0, limit: start + count),
    ]);
    final merged = [for (final part in all) ...part.items]..sort(sort.compare);
    final items = merged.skip(start).take(count).toList();
    return (
      items: items,
      raw: items.length,
      total: all.fold(0, (sum, part) => sum + part.total),
    );
  }

  Future<({List<AggregatedItem> items, int raw, int total})> _read(
    List<String> types,
    ServerLibrarySort sort, {
    String? parentId,
    required int start,
    required int limit,
  }) async {
    final res = await client.itemsApi.getItems(
      parentId: parentId,
      includeItemTypes: types,
      recursive: true,
      collapseBoxSetItems: false,
      sortBy: sort.by,
      // Emby ne connaît qu'un seul ordre pour toute la demande.
      sortOrder: client.serverType == ServerType.jellyfin ? sort.order : sort.order.split(',').first,
      startIndex: start,
      limit: limit,
      fields: 'DateCreated,SortName,CommunityRating,ProductionYear,OfficialRating',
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
