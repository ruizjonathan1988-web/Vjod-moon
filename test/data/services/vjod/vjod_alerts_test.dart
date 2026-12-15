import 'package:flutter_test/flutter_test.dart';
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
}
