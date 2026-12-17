import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_watch_here.dart';

void main() {
  test('VJOD 5.54 : Regarder ici trouve ce que le compte regarde sur la TV', () {
    final sessions = [
      {'Id': 's0', 'UserId': 'u', 'DeviceId': 'phone', 'NowPlayingItem': {'Id': 'x', 'Type': 'Movie', 'Name': 'Ici'}},
      {'Id': 's1', 'UserId': 'autre', 'DeviceId': 'tv2', 'NowPlayingItem': {'Id': 'y', 'Type': 'Movie', 'Name': 'Pas à moi'}},
      {'Id': 's2', 'UserId': 'u', 'DeviceId': 'tv', 'DeviceName': 'TV du salon', 'NowPlayingItem': {
        'Id': 'e5', 'Type': 'Episode', 'Name': 'Le retour', 'SeriesName': 'Lupin', 'ParentIndexNumber': 2, 'IndexNumber': 5}},
    ];
    final w = watchElsewhere(sessions, userId: 'u', selfDeviceId: 'phone');
    expect(w?.deviceName, 'TV du salon');
    expect(w?.itemId, 'e5');
    expect(w?.title, 'Lupin · S02E05 Le retour');
    expect(watchElsewhere(sessions.take(2), userId: 'u', selfDeviceId: 'phone'), isNull);
  });
}
