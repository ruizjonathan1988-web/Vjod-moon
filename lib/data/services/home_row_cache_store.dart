import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

import '../../util/platform_detection.dart';
import '../models/aggregated_item.dart';
import '../models/home_row.dart';

/// Persists the home rows to a single JSON file so a cold start can paint
/// cached content immediately, then revalidate in the background.
///
/// Single-slot: only the last-written (server + section config) signature is
/// kept, so switching servers or changing the home layout invalidates it on the
/// next read. All operations are best-effort and never throw to the caller.
class HomeRowCacheStore {
  static const _fileName = 'home_rows_cache.json';

  static const _maxAge = Duration(days: 3);

  /// What the saved rows are shaped like. Raised whenever the rows change
  /// what they carry, so rows an older build saved are never painted.
  static const _format = 2;

  /// Rows whose items are only true for the minutes they describe. Replaying
  /// them from disk paints programs that already ended.
  static bool isTimeBound(HomeRowType rowType) =>
      rowType == HomeRowType.liveTvOnNow;

  /// VJOD's own live rows, which share their type with rows that keep. A match
  /// is over by the next launch; what is on television changes, but the row is
  /// there at every one, so its place is kept without its programmes and
  /// nothing slides when they arrive.
  static const _sportLiveRowId = 'vjod_sport_live';
  static const _tvNowRowId = 'vjod_tv_now';

  static bool _keeps(HomeRow row) =>
      !isTimeBound(row.rowType) && row.id != _sportLiveRowId;

  Future<File> _file() async {
    final dir = PlatformDetection.isAppleTV
        ? await getApplicationCacheDirectory()
        : await getApplicationSupportDirectory();
    return File('${dir.path}/$_fileName');
  }

  /// Returns the cached rows for [cacheKey], or null on any miss (no file,
  /// signature mismatch, another format, too old, corrupt, or empty).
  Future<List<HomeRow>?> read(String cacheKey) async {
    try {
      final file = await _file();
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      // The cache file can be hundreds of KB; keep JSON off the UI isolate.
      final decoded = await Isolate.run(() => jsonDecode(raw));
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['key'] != cacheKey || decoded['format'] != _format) {
        return null;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      bool tooOld(int at) => at > now || now - at > _maxAge.inMilliseconds;
      final savedAt = decoded['savedAt'];
      if (savedAt is int && tooOld(savedAt)) return null;
      final rawRows = decoded['rows'];
      if (rawRows is! List) return null;
      final rows = <HomeRow>[];
      for (final raw in rawRows) {
        if (raw is! Map) continue;
        final row = _rowFromJson(raw.cast<String, dynamic>());
        // Drop time-bound rows a build before this one may have written.
        if (row == null || !_keeps(row)) continue;
        // Home is saved again at each launch: a row whose source stays silent
        // ages by its own date.
        final at = row.fetchedAt;
        if (at != null && tooOld(at.millisecondsSinceEpoch)) continue;
        rows.add(
          row.id == _tvNowRowId
              ? row.copyWith(items: const [], isLoading: true, totalCount: 0)
              : row,
        );
      }
      return rows.isEmpty ? null : rows;
    } catch (_) {
      return null;
    }
  }

  Future<void> _lastWrite = Future.value();

  /// Persists the populated, non-placeholder rows under [cacheKey]. With none
  /// to save, the rows already saved for that key are dropped, or every cold
  /// start would paint them again until they aged out.
  ///
  /// Writes land in the order they were asked for, so an older set of rows
  /// that took longer to encode never lands on top of a newer one.
  Future<void> write(String cacheKey, List<HomeRow> rows) {
    final serializable = rows
        .where(
          (r) =>
              r.id == _tvNowRowId ||
              (!r.isLoading && r.items.isNotEmpty && _keeps(r)),
        )
        .map(_rowToJson)
        .toList(growable: false);
    if (serializable.isEmpty) {
      return _lastWrite = _lastWrite.then((_) => _clear(cacheKey));
    }
    final envelope = {
      'key': cacheKey,
      'format': _format,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
      'rows': serializable,
    };
    return _lastWrite = _lastWrite.then((_) => _writeEnvelope(envelope));
  }

  /// Rows saved under another key, such as the online home while offline,
  /// stay put.
  Future<void> _clear(String cacheKey) async {
    try {
      if (await read(cacheKey) == null) return;
      await (await _file()).delete();
    } catch (_) {}
  }

  Future<void> _writeEnvelope(Map<String, Object> envelope) async {
    try {
      final payload = await Isolate.run(() => jsonEncode(envelope));
      final file = await _file();
      await file.writeAsString(payload, flush: true);
    } catch (_) {}
  }

  Map<String, dynamic> _rowToJson(HomeRow row) => {
    'id': row.id,
    'title': row.title,
    'rowType': row.rowType.name,
    'totalCount': row.totalCount,
    'at': (row.fetchedAt ?? DateTime.now()).millisecondsSinceEpoch,
    'items': [
      if (row.id != _tvNowRowId)
        for (final i in row.items)
          {'id': i.id, 'serverId': i.serverId, 'rawData': i.rawData},
    ],
  };

  HomeRow? _rowFromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString();
    final title = json['title'] as String?;
    final rowTypeName = json['rowType'] as String?;
    if (id == null || title == null || rowTypeName == null) return null;

    HomeRowType? rowType;
    for (final t in HomeRowType.values) {
      if (t.name == rowTypeName) {
        rowType = t;
        break;
      }
    }
    if (rowType == null) return null;

    final items = <AggregatedItem>[];
    final rawItems = json['items'];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final m = raw.cast<String, dynamic>();
        final itemId = m['id']?.toString();
        final serverId = m['serverId']?.toString();
        final rawData = m['rawData'];
        if (itemId == null || serverId == null || rawData is! Map) continue;
        items.add(
          AggregatedItem(
            id: itemId,
            serverId: serverId,
            rawData: rawData.cast<String, dynamic>(),
          ),
        );
      }
    }

    final at = json['at'];
    return HomeRow(
      id: id,
      title: title,
      items: items,
      rowType: rowType,
      totalCount: (json['totalCount'] as num?)?.toInt() ?? items.length,
      isLoading: false,
      fetchedAt: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
    );
  }
}
