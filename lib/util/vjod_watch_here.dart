/// VJOD 5.54 : « Regarder ici » : ce que le même compte regarde sur un autre
/// appareil (la TV du salon), pour le reprendre sur le téléphone.
library;

class WatchElsewhere {
  const WatchElsewhere({
    required this.sessionId,
    required this.deviceName,
    required this.itemId,
    required this.title,
  });

  final String sessionId;
  final String deviceName;
  final String itemId;

  /// « Série · S01E02 Titre » ou le titre du film.
  final String title;

  String get key => '$sessionId:$itemId';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// La lecture en cours du compte [userId] sur un autre appareil que
/// [selfDeviceId], la plus récente d'abord ; les directs IPTV et la musique
/// n'en font pas partie.
WatchElsewhere? watchElsewhere(Iterable<dynamic> sessions, {required String userId, required String selfDeviceId}) {
  for (final s in sessions) {
    if (s is! Map) continue;
    if (s['UserId']?.toString() != userId) continue;
    if ((s['DeviceId']?.toString() ?? '') == selfDeviceId) continue;
    final item = s['NowPlayingItem'];
    if (item is! Map) continue;
    final type = item['Type']?.toString();
    if (type != 'Movie' && type != 'Episode') continue;
    final id = item['Id']?.toString() ?? '';
    if (id.isEmpty) continue;
    final name = item['Name']?.toString() ?? '';
    String title = name;
    if (type == 'Episode') {
      final se = item['ParentIndexNumber'], ep = item['IndexNumber'];
      final code = se is num && ep is num ? 'S${_two(se.toInt())}E${_two(ep.toInt())} ' : '';
      final series = item['SeriesName']?.toString() ?? '';
      title = series.isEmpty ? '$code$name' : '$series · $code$name';
    }
    return WatchElsewhere(
      sessionId: s['Id']?.toString() ?? '',
      deviceName: (s['DeviceName']?.toString() ?? '').trim().isEmpty ? 'un autre appareil' : s['DeviceName'].toString(),
      itemId: id,
      title: title.trim(),
    );
  }
  return null;
}
