/// VJOD 5.87 : « Continuer sur la télé », l'inverse de « Regarder ici »
/// (vjod_watch_here.dart) : le film ou l'épisode du téléphone reprend sur la
/// télé, à la même seconde. Ici, ce qui se calcule sans écran, pour les tests.
library;

class TvSession {
  const TvSession({required this.sessionId, required this.deviceName});

  final String sessionId;
  final String deviceName;
}

/// Les télés où le compte [userId] a une appli ouverte et prête à recevoir un
/// film, la plus récemment utilisée d'abord.
List<TvSession> tvSessions(Iterable<dynamic> sessions, {required String userId, required String selfDeviceId}) {
  final found = <(String, TvSession)>[];
  for (final s in sessions) {
    if (s is! Map) continue;
    if (s['UserId']?.toString() != userId) continue;
    if ((s['DeviceId']?.toString() ?? '') == selfDeviceId) continue;
    if (s['SupportsMediaControl'] == false || s['IsActive'] == false) continue;
    // « Moonfin for Android TV » et « Moonfin for tvOS » : VJOD sur une télé.
    final client = (s['Client']?.toString() ?? '').toLowerCase();
    if (!client.contains('android tv') && !client.contains('tvos')) continue;
    final id = s['Id']?.toString() ?? '';
    if (id.isEmpty) continue;
    final name = (s['DeviceName']?.toString() ?? '').trim();
    found.add((
      s['LastActivityDate']?.toString() ?? '',
      TvSession(sessionId: id, deviceName: name.isEmpty ? 'la télé' : name),
    ));
  }
  found.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final f in found) f.$2];
}

String _plain(String id) => id.replaceAll('-', '').toLowerCase();

/// La télé [sessionId] a-t-elle bien commencé [itemId] ?
bool tvIsPlaying(Iterable<dynamic> sessions, {required String sessionId, required String itemId}) {
  for (final s in sessions) {
    if (s is! Map || s['Id']?.toString() != sessionId) continue;
    final now = s['NowPlayingItem'];
    return now is Map && _plain(now['Id']?.toString() ?? '') == _plain(itemId);
  }
  return false;
}
