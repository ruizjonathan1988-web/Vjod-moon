// VJOD 5.91 : ce qui mérite d'être signalé pendant une lecture, et ce qui
// n'en est pas (un saut, une pause, un zapping, une petite attente).
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/data/services/vjod/playback_trouble.dart';

void main() {
  late List<MaTvReport> sent;
  late List<String> keys;
  var visible = true;

  void run(void Function(FakeAsync async, PlaybackTrouble t) body) {
    fakeAsync((async) {
      sent = [];
      keys = [];
      visible = true;
      final start = DateTime(2026, 12, 22, 20);
      final t = PlaybackTrouble(
        where: 'iptv',
        now: () => (player: 'Exo', position: const Duration(minutes: 42)),
        send: (r, key) {
          sent.add(r);
          keys.add(key);
        },
        clock: () => start.add(async.elapsed),
        inForeground: () => visible,
      );
      body(async, t);
      t.close();
      expect(async.pendingTimers, isEmpty);
    });
  }

  void playing(PlaybackTrouble t) {
    t.open('dune', title: 'Dune');
    t.picture();
  }

  test('image bloquée : le titre, la minute et le lecteur partent, une fois', () => run((async, t) {
    playing(t);
    t.buffering(true);
    async.elapse(const Duration(seconds: 7));
    expect(sent, isEmpty);
    async.elapse(const Duration(minutes: 1));
    expect(sent, hasLength(1));
    expect(sent.single.kind, 'cut');
    expect(sent.single.message, 'Image bloquée plus de 8 s');
    expect(sent.single.title, 'Dune');
    expect(sent.single.player, 'Exo');
    expect(sent.single.toJson()['pos'], 42 * 60);
  }));

  test('une petite attente ne dit rien, trois en dix minutes oui', () => run((async, t) {
    playing(t);
    for (var i = 0; i < 3; i++) {
      expect(sent, isEmpty);
      t.buffering(true);
      async.elapse(const Duration(seconds: 3));
      t.buffering(false);
      async.elapse(const Duration(minutes: 1));
    }
    expect(sent.single.message, startsWith('Coupures répétées'));
  }));

  test('trois petites attentes réparties sur la soirée : rien', () => run((async, t) {
    playing(t);
    for (var i = 0; i < 6; i++) {
      t.buffering(true);
      async.elapse(const Duration(seconds: 3));
      t.buffering(false);
      async.elapse(const Duration(minutes: 9));
    }
    expect(sent, isEmpty);
  }));

  test('un saut dans le film a droit à plus de temps et ne compte pas', () => run((async, t) {
    playing(t);
    t.position(const Duration(seconds: 1));
    for (var i = 1; i <= 5; i++) {
      t.position(Duration(minutes: 10 * i));
      t.buffering(true);
      async.elapse(const Duration(seconds: 12));
      t.buffering(false);
    }
    expect(sent, isEmpty);
    // le saut annoncé après le début de l'attente compte aussi
    async.elapse(const Duration(seconds: 30));
    t.buffering(true);
    async.elapse(const Duration(seconds: 1));
    t.seeked();
    async.elapse(const Duration(seconds: 15));
    expect(sent, isEmpty);
    async.elapse(const Duration(seconds: 6));
    expect(sent.single.message, 'Image bloquée plus de 20 s après un saut');
  }));

  test('le flux lâche : signalé, sauf si l’image revient vite', () => run((async, t) {
    playing(t);
    t.interrupted();
    // le lecteur en erreur cesse de remplir sa réserve : toujours coupé
    t.buffering(false);
    async.elapse(const Duration(seconds: 9));
    expect(sent.single.message, 'Lecture interrompue');
    t.picture();
    t.interrupted();
    async.elapse(const Duration(seconds: 2));
    t.picture();
    async.elapse(const Duration(minutes: 1));
    expect(sent, hasLength(1));
    // une plainte sans suite : le film avance quand même
    t.position(const Duration(seconds: 100));
    t.interrupted();
    t.position(const Duration(seconds: 101));
    async.elapse(const Duration(minutes: 1));
    expect(sent, hasLength(1));
  }));

  test('démarrage trop long, même après plusieurs essais', () => run((async, t) {
    t.open('dune', title: 'Dune');
    async.elapse(const Duration(seconds: 15));
    t.open('dune', title: 'Dune');
    async.elapse(const Duration(seconds: 10));
    t.picture();
    expect(sent.single.kind, 'slow');
    expect(sent.single.message, 'Démarrage trop long : image après 25 s');
  }));

  test('fermé avant l’image ; un zapping rapide ne dit rien', () => run((async, t) {
    for (final ch in ['1 TF1', '2 France 2', '3 France 3']) {
      t.open(ch, channel: ch);
      async.elapse(const Duration(seconds: 3));
    }
    expect(sent, isEmpty);
    async.elapse(const Duration(seconds: 10));
    t.open('4', channel: '4 Canal+');
    expect(sent.single.message, 'Fermé avant l’image, après 13 s d’attente');
    expect(sent.single.channel, '3 France 3');
  }));

  test('échec déjà signalé, pause, appli cachée : rien de plus', () => run((async, t) {
    t.open('dune');
    async.elapse(const Duration(seconds: 40));
    t.failed();
    t.close();
    playing(t);
    t.buffering(true);
    t.pause();
    async.elapse(const Duration(minutes: 1));
    visible = false;
    t.buffering(true);
    async.elapse(const Duration(minutes: 1));
    expect(sent, isEmpty);
  }));

  test('le même souci garde la même clé, puis une autre six heures après', () => run((async, t) {
    for (var i = 0; i < 2; i++) {
      t.open('dune');
      async.elapse(Duration(seconds: 25 + i));
      t.picture();
      t.close();
    }
    expect(keys.toSet(), hasLength(1));
    async.elapse(const Duration(hours: 6));
    t.open('dune');
    async.elapse(const Duration(seconds: 25));
    t.picture();
    expect(keys.toSet(), hasLength(2));
  }));
}
