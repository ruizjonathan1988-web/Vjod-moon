import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/seerr_notification_service.dart';
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
import 'package:moonfin/data/services/vjod/vjod_alerts.dart';

MaTvRecording _rec(String id, String status) =>
    MaTvRecording.fromJson({'id': id, 'chan': 'tf1', 'title': id, 'start': 1800000000, 'end': 1800003600, 'status': status, 'size': 1})!;

void main() {
  test('VJOD 5.38 : seul ce qui vient d’être fini s’annonce, une fois', () {
    final items = [_rec('a', 'done'), _rec('b', 'recording'), _rec('c', 'partial'), _rec('d', 'scheduled')];
    expect(newlyReadyRecordings(items, {}).map((r) => r.id), ['a', 'c']);
    expect(newlyReadyRecordings(items, {'a'}).map((r) => r.id), ['c']);
    expect(newlyReadyRecordings(items, {'a', 'c'}), isEmpty);
  });

  test('plusieurs enregistrements prêts : une seule alerte qui les nomme', () {
    expect(readyRecordingsText(const []), isNull);
    expect(readyRecordingsText([_rec('PSG – OM', 'done')]), (title: 'Enregistrement prêt', body: 'PSG – OM'));
    expect(
      readyRecordingsText([for (final t in ['a', 'b', 'c', 'd', 'e']) _rec(t, 'done')]),
      (title: '5 enregistrements prêts', body: 'a, b, c et 2 autres'),
    );
  });

  test('deux alertes vers le même écran gardent chacune leur place', () {
    expect(notificationId('/guide', key: 'matv:1'), isNot(notificationId('/guide', key: 'matv:2')));
    expect(notificationId('/guide', key: 'matv:1'), notificationId('/guide', key: 'matv:1'));
    expect(notificationId('/guide'), '/guide'.hashCode);
  });

  test('les bandeaux passent l’un après l’autre', () {
    final now = DateTime(2026, 12, 23, 21);
    expect(bannerDelay(null, now), Duration.zero);
    expect(bannerDelay(now.subtract(const Duration(seconds: 1)), now), Duration.zero);
    expect(bannerDelay(now.add(const Duration(seconds: 7)), now), const Duration(seconds: 7));
  });
}
