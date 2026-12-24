import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/remote_queue.dart';

void main() {
  test('tout est chargé : rien ne bouge', () {
    final q = alignLoadedQueue(['e1', 'e2', 'e3'], 1)!;
    expect(q.items, ['e1', 'e2', 'e3']);
    expect(q.startIndex, 1);
  });

  test('un titre manque avant celui demandé : c’est bien lui qui part', () {
    final q = alignLoadedQueue(['e1', null, 'e3', 'e4'], 2)!;
    expect(q.items[q.startIndex], 'e3');
  });

  test('un titre manque après : la place ne change pas', () {
    final q = alignLoadedQueue(['e1', 'e2', null], 1)!;
    expect(q.items[q.startIndex], 'e2');
  });

  test('le titre demandé manque : aucun autre ne part à sa place', () {
    expect(alignLoadedQueue(['e1', null, 'e3'], 1), isNull);
    expect(alignLoadedQueue(<String?>[null], 0), isNull);
    expect(alignLoadedQueue(<String?>[], 0), isNull);
  });

  test('une place hors de la liste reste dedans', () {
    expect(alignLoadedQueue(['e1', 'e2'], 9)!.startIndex, 1);
    expect(alignLoadedQueue(['e1', 'e2'], -1)!.startIndex, 0);
  });
}
