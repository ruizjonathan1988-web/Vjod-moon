import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/playback/iptv_exo_policy.dart';
import 'package:moonfin/playback/shared_player_owner.dart';
import 'package:moonfin/util/provider_resume.dart';

void main() {
  final now = DateTime(2026, 12, 24, 20);
  IptvProgress remote(int minutes, DateTime at, {bool done = false}) => IptvProgress(
    kind: 'movie', id: '1', name: '', tmdb: '', poster: '',
    position: Duration(minutes: minutes), duration: const Duration(hours: 2), done: done, at: at,
  );
  KeptPlace here(int minutes, {bool finished = false, bool sure = true, bool seeded = false}) =>
      KeptPlace(Duration(minutes: minutes), now, finished: finished, sure: sure, seeded: seeded);
  final later = now.add(const Duration(minutes: 5));
  final before = now.subtract(const Duration(hours: 1));

  group('bestResume', () {
    test('la plus récente des deux places', () {
      expect(bestResume(local: here(20), remote: remote(70, later)), const Duration(minutes: 70));
      expect(bestResume(local: here(20), remote: remote(70, before)), const Duration(minutes: 20));
      expect(bestResume(remote: remote(70, before)), const Duration(minutes: 70));
      expect(bestResume(local: here(20)), const Duration(minutes: 20));
      expect(bestResume(), isNull);
    });
    test('fini, ici ou ailleurs : depuis le début', () {
      expect(bestResume(local: here(118, finished: true)), isNull);
      expect(bestResume(local: here(20), remote: remote(118, later, done: true)), isNull);
    });
    test('une place d\'ici posée sans réponse de Ma TV ne passe pas devant une avance', () {
      expect(bestResume(local: here(3, sure: false), remote: remote(70, before)), const Duration(minutes: 70));
      expect(bestResume(local: here(80, sure: false), remote: remote(70, before)), const Duration(minutes: 80));
    });
    test('la place demandée exprès passe avant tout', () {
      expect(bestResume(local: here(30, seeded: true), remote: remote(70, later)), const Duration(minutes: 30));
    });
  });

  test('regardé jusqu\'au bout, comme Ma TV le compte', () {
    const film = Duration(hours: 2), episode = Duration(minutes: 40);
    expect(watchedToTheEnd('movie', const Duration(minutes: 107), film), isFalse);
    expect(watchedToTheEnd('movie', const Duration(minutes: 112), film), isTrue);
    expect(watchedToTheEnd('series', const Duration(minutes: 33), episode), isFalse);
    expect(watchedToTheEnd('series', const Duration(minutes: 34), episode), isTrue);
    expect(watchedToTheEnd(null, const Duration(minutes: 115), film), isFalse);
    expect(watchedToTheEnd(null, const Duration(minutes: 119), film), isTrue);
    expect(watchedToTheEnd('movie', const Duration(minutes: 5), Duration.zero), isFalse);
  });

  test('replay : toujours du bon côté, à une minute ronde', () {
    const total = Duration(minutes: 90);
    Duration? go(Duration from, int seconds) => replayMinute(from, from + Duration(seconds: seconds), total);
    expect(go(const Duration(minutes: 12, seconds: 10), 30), const Duration(minutes: 13));
    expect(go(const Duration(minutes: 12), 10), const Duration(minutes: 13));
    expect(go(const Duration(minutes: 13, seconds: 5), -10), const Duration(minutes: 12));
    expect(go(const Duration(seconds: 5), -10), Duration.zero);
    expect(go(const Duration(minutes: 89, seconds: 30), 30), isNull);
  });

  test('coupure : trois fois, puis le message ; ExoPlayer en cause passe sur mpv', () {
    IptvStep cut(ExoTrouble t, int n, {bool exo = true}) => IptvExoPolicy.onCut(t, onExo: exo, cuts: n);
    expect(cut(ExoTrouble.source, 0), IptvStep.retryExo);
    expect(cut(ExoTrouble.source, 2), IptvStep.retryExo);
    expect(cut(ExoTrouble.source, 3), IptvStep.giveUp);
    expect(cut(ExoTrouble.exo, 0), IptvStep.retryExo);
    expect(cut(ExoTrouble.exo, 1), IptvStep.toMpv);
    expect(cut(ExoTrouble.exo, 1, exo: false), IptvStep.retryExo);
  });

  test('le lecteur partagé n\'est arrêté que par le dernier écran qui l\'a pris', () {
    final owner = SharedPlayerOwner();
    final a = Object(), b = Object();
    owner.claim(a);
    owner.claim(b);
    expect(owner.release(a), isFalse);
    expect(owner.isOwner(b), isTrue);
    expect(owner.release(b), isTrue);
    expect(owner.release(b), isFalse);
  });
}
