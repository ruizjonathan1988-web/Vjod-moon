import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/arena/arena_broadcast.dart';

void main() {
  final jpeg = Uint8List.fromList([1, 2, 3]);

  test('personne ne regarde : presque rien ; quelqu’un arrive : ça suit', () {
    fakeAsync((async) {
      var sent = 0;
      var watchers = 0;
      final b = ArenaBroadcast(
        capture: () async => jpeg,
        send: (_) async {
          sent++;
          return (watchers: watchers, stop: false);
        },
        active: () => true,
      )..start();
      async.elapse(const Duration(seconds: 20));
      expect(sent, inInclusiveRange(5, 6));
      watchers = 1;
      async.elapse(const Duration(seconds: 4));
      sent = 0;
      async.elapse(const Duration(seconds: 10));
      expect(sent, greaterThan(40));
      b.stop();
      sent = 0;
      async.elapse(const Duration(seconds: 10));
      expect(sent, 0);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('jeu en pause : aucune image', () {
    fakeAsync((async) {
      var captures = 0;
      final b = ArenaBroadcast(
        capture: () async {
          captures++;
          return jpeg;
        },
        send: (_) async => (watchers: 0, stop: false),
        active: () => false,
      )..start();
      async.elapse(const Duration(seconds: 30));
      expect(captures, 0);
      b.stop();
    });
  });

  test('Ma TV redémarre pendant le match : les images reprennent', () {
    fakeAsync((async) {
      var up = false;
      var tries = 0;
      var sent = 0;
      final b = ArenaBroadcast(
        capture: () async => jpeg,
        send: (_) async {
          tries++;
          if (!up) return (watchers: null, stop: false);
          sent++;
          return (watchers: 0, stop: false);
        },
        active: () => true,
      )..start();
      async.elapse(const Duration(minutes: 3));
      expect(b.running, isTrue);
      expect(tries, lessThan(15), reason: 'sans s’acharner');
      up = true;
      async.elapse(const Duration(seconds: 30));
      expect(sent, greaterThan(0));
      b.stop();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('match fini, ou appareil qui ne sait pas : tout s’arrête', () {
    fakeAsync((async) {
      final done = ArenaBroadcast(
        capture: () async => jpeg,
        send: (_) async => (watchers: null, stop: true),
        active: () => true,
      )..start();
      var tries = 0;
      final unable = ArenaBroadcast(
        capture: () async {
          tries++;
          return null;
        },
        send: (_) async => (watchers: 0, stop: false),
        active: () => true,
      )..start();
      async.elapse(const Duration(minutes: 5));
      expect(done.running, isFalse);
      expect(unable.running, isFalse);
      expect(tries, 5);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
