import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv_health.dart';

void main() {
  test('VJOD 5.87 : une seule demande ratée ne met pas Ma TV en pause', () {
    fakeAsync((async) {
      final health = MaTvHealth();
      health.failed(() async => true);
      async.elapse(const Duration(minutes: 1));
      expect(health.down.value, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('en panne après deux vérifications, puis revenue toute seule', () {
    fakeAsync((async) {
      final health = MaTvHealth();
      var there = false;
      health.failed(() async => there ? true : throw Exception('coupée'));
      async.elapse(const Duration(seconds: 4));
      expect(health.down.value, isFalse);
      async.elapse(const Duration(seconds: 8));
      expect(health.down.value, isTrue);
      there = true;
      async.elapse(const Duration(seconds: 20));
      expect(health.down.value, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('une réponse entre-temps arrête les vérifications', () {
    fakeAsync((async) {
      final health = MaTvHealth();
      var asked = 0;
      health.failed(() async {
        asked++;
        return false;
      });
      async.elapse(const Duration(seconds: 1));
      health.answered();
      async.elapse(const Duration(minutes: 1));
      expect(asked, 0);
      expect(health.down.value, isFalse);
    });
  });

  test('nginx sans Ma TV derrière n’est pas une réponse, un refus en est une', () {
    expect([502, 503, 504].any(MaTvHealth.isAnswer), isFalse);
    expect([200, 403, 404, 500].every(MaTvHealth.isAnswer), isTrue);
  });
}
