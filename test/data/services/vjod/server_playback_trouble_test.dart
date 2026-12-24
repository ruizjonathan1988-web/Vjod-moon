// VJOD 5.91 : les films du serveur signalent aussi leurs soucis.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/data/services/vjod/playback_trouble.dart';
import 'package:moonfin/data/services/vjod/server_playback_trouble.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le lecteur rouvre de lui-même, à cause d'une panne.
class _FaultyManager extends PlaybackManager {
  @override
  bool get reopenedAfterFault => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AggregatedItem item(String type, String name) =>
      AggregatedItem(id: 'id-$name', serverId: 's', rawData: {'Id': 'id-$name', 'Type': type, 'Name': name});

  test('le mot du lecteur devient une phrase, un arrêt voulu ne dit rien', () {
    expect(ServerPlaybackTrouble.failureText('startupRecoveryAborted'), isNull);
    expect(ServerPlaybackTrouble.failureText(streamStarvedError), 'Le flux s’est arrêté en cours de lecture');
    expect(ServerPlaybackTrouble.failureText('mediaNotReady'), 'L’image n’est jamais arrivée');
    expect(ServerPlaybackTrouble.failureText('TimeoutException'), 'Lecture impossible : TimeoutException');
    expect(ServerPlaybackTrouble.failureText(null), 'Lecture impossible');
  });

  test('démarrage lent d’un film signalé, échec aussi, musique jamais', () async {
    SharedPreferences.setMockInitialValues({});
    MaTvReports.instance.serverOf = () => null;
    final manager = PlaybackManager();
    var now = DateTime(2026, 12, 22, 20);
    final sent = <MaTvReport>[];
    final server = ServerPlaybackTrouble(
      manager,
      trouble: PlaybackTrouble(
        where: 'serveur',
        now: () => (player: 'Media3', position: Duration.zero),
        send: (r, _) => sent.add(r),
        clock: () => now,
        inForeground: () => true,
      ),
    );
    void phase(PlaybackBringupPhase p, {String? error}) =>
        server.onBringup(PlaybackBringupState(phase: p, error: error, playMethod: 'directPlay'));

    manager.queueService.setQueue([item('Audio', 'Chanson')]);
    phase(PlaybackBringupPhase.resolving);
    now = now.add(const Duration(seconds: 30));
    phase(PlaybackBringupPhase.ready);
    expect(sent, isEmpty);

    manager.queueService.setQueue([item('Movie', 'Dune')]);
    phase(PlaybackBringupPhase.resolving);
    now = now.add(const Duration(seconds: 30));
    phase(PlaybackBringupPhase.ready);
    server.onPosition(const Duration(milliseconds: 500));
    expect(sent.single.title, 'Dune');
    expect(sent.single.kind, 'slow');

    phase(PlaybackBringupPhase.failed, error: 'mediaNotReady');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final kept = (await MaTvReports.instance.pending()).single;
    expect(kept.kind, 'play');
    expect(kept.title, 'Dune');
    expect(kept.source, 'serveur · directPlay');
    server.dispose();
  });

  group('prêt ne veut pas dire image', () {
    late PlaybackManager manager;
    late ServerPlaybackTrouble server;
    late DateTime now;
    late List<MaTvReport> sent;

    setUp(() {
      manager = PlaybackManager();
      now = DateTime(2026, 12, 23, 20);
      sent = [];
      server = ServerPlaybackTrouble(
        manager,
        trouble: PlaybackTrouble(
          where: 'serveur',
          now: () => (player: 'Media3', position: Duration.zero),
          send: (r, _) => sent.add(r),
          clock: () => now,
          inForeground: () => true,
        ),
      );
      manager.queueService.setQueue([item('Movie', 'Dune')]);
      server
        ..onBringup(const PlaybackBringupState(phase: PlaybackBringupPhase.resolving))
        ..onBringup(const PlaybackBringupState(phase: PlaybackBringupPhase.ready));
    });

    tearDown(() => server.dispose());

    test('prêt tout de suite, image au bout de 40 s : signalé', () {
      server.onPosition(const Duration(minutes: 50));
      now = now.add(const Duration(seconds: 40));
      server
        ..onPosition(const Duration(minutes: 50))
        ..onPosition(const Duration(minutes: 50, milliseconds: 500));
      expect(sent.single.message, contains('40 s'));
    });

    test('fermé avant l’image : signalé', () {
      server.onPosition(Duration.zero);
      now = now.add(const Duration(seconds: 30));
      server.dispose();
      expect(sent.single.message, startsWith('Fermé avant l’image'));
    });

    test('le saut vers la reprise n’est pas l’image', () {
      server.onPosition(Duration.zero);
      now = now.add(const Duration(seconds: 25));
      server.onPosition(const Duration(minutes: 50));
      expect(sent, isEmpty);
      server.onPosition(const Duration(minutes: 50, milliseconds: 500));
      expect(sent, hasLength(1));
    });

    testWidgets('mis en pause avant l’image, puis repris : rien à signaler', (tester) async {
      // La veille tourne sur l'horloge du test : même film, prêt de nouveau.
      server.onBringup(const PlaybackBringupState(phase: PlaybackBringupPhase.ready));
      manager.state.setPlayWhenReady(false);
      await tester.pump(const Duration(seconds: 3));
      now = now.add(const Duration(seconds: 90));
      manager.state.setPlayWhenReady(true);
      server.onPosition(const Duration(milliseconds: 500));
      server.dispose();
      expect(sent, isEmpty);
    });

    test('image rapide : rien à signaler', () {
      server.onPosition(Duration.zero);
      now = now.add(const Duration(seconds: 3));
      server.onPosition(const Duration(milliseconds: 500));
      server.dispose();
      expect(sent, isEmpty);
    });
  });

  group('le film déjà en lecture se rouvre', () {
    late PlaybackManager manager;
    late ServerPlaybackTrouble server;
    late DateTime now;
    late List<MaTvReport> sent;

    void phase(PlaybackBringupPhase p) => server.onBringup(PlaybackBringupState(phase: p));

    Future<void> wait(WidgetTester tester, int seconds) async {
      now = now.add(Duration(seconds: seconds));
      await tester.pump(Duration(seconds: seconds));
    }

    void start([PlaybackManager? using]) {
      manager = using ?? PlaybackManager();
      now = DateTime(2026, 12, 24, 20);
      sent = [];
      server = ServerPlaybackTrouble(
        manager,
        trouble: PlaybackTrouble(
          where: 'serveur',
          now: () => (player: 'Media3', position: Duration.zero),
          send: (r, _) => sent.add(r),
          clock: () => now,
          inForeground: () => true,
        ),
      );
      manager.queueService.setQueue([item('Movie', 'Dune')]);
      phase(PlaybackBringupPhase.resolving);
      phase(PlaybackBringupPhase.ready);
      server.onPosition(const Duration(milliseconds: 500));
    }

    testWidgets('changer de langue n’est pas une coupure', (tester) async {
      start();
      for (var i = 0; i < 3; i++) {
        manager.state.setBuffering(true);
        await tester.pump();
        phase(PlaybackBringupPhase.resolving);
        await wait(tester, 9);
        manager.state.setBuffering(false);
        phase(PlaybackBringupPhase.ready);
        server.onPosition(Duration(seconds: i, milliseconds: 600));
        server.onPosition(Duration(seconds: i, milliseconds: 900));
        await tester.pump();
      }
      final messages = sent.map((r) => r.message).toList();
      server.dispose();

      expect(messages, isEmpty);
    });

    testWidgets('une réouverture qui n’en finit pas est signalée', (tester) async {
      start();
      phase(PlaybackBringupPhase.resolving);
      await wait(tester, 30);
      phase(PlaybackBringupPhase.ready);
      server.onPosition(const Duration(milliseconds: 900));
      final kinds = sent.map((r) => r.kind).toList();
      server.dispose();

      expect(kinds, ['slow']);
    });

    testWidgets('changer de langue pendant une pause ne signale rien', (tester) async {
      start();
      manager.state.setPlayWhenReady(false);
      phase(PlaybackBringupPhase.resolving);
      await wait(tester, 12);
      phase(PlaybackBringupPhase.opening);
      phase(PlaybackBringupPhase.ready);
      await wait(tester, 60);
      manager.state.setPlayWhenReady(true);
      server.onPosition(const Duration(milliseconds: 600));
      server.onPosition(const Duration(milliseconds: 900));
      final messages = sent.map((r) => r.message).toList();
      server.dispose();

      expect(messages, isEmpty);
    });

    testWidgets('rouvert en pause puis repris, image jamais arrivée : signalé', (tester) async {
      for (final readyFirst in [false, true]) {
        start();
        manager.state.setPlayWhenReady(false);
        phase(PlaybackBringupPhase.resolving);
        await wait(tester, 5);
        if (readyFirst) phase(PlaybackBringupPhase.ready);
        manager.state.setPlayWhenReady(true);
        await wait(tester, 3);
        if (!readyFirst) phase(PlaybackBringupPhase.ready);
        await wait(tester, 40);
        server.dispose();

        expect(sent.map((r) => r.message).single, startsWith('Fermé avant l’image'));
      }
    });

    testWidgets('réouverture ratée en pause : l’épisode suivant reste surveillé', (tester) async {
      start();
      manager.state.setPlayWhenReady(false);
      phase(PlaybackBringupPhase.resolving);
      phase(PlaybackBringupPhase.failed);
      manager.state.setPlayWhenReady(true);
      sent.clear();
      manager.queueService.setQueue([item('Movie', 'Dune 2')]);
      phase(PlaybackBringupPhase.resolving);
      phase(PlaybackBringupPhase.ready);
      await wait(tester, 40);
      server.dispose();

      expect(sent.map((r) => r.title), ['Dune 2']);
    });

    testWidgets('direct rouvert en pause : les coupures se signalent encore', (tester) async {
      start();
      manager.queueService.setQueue([item('TvChannel', 'Une')]);
      phase(PlaybackBringupPhase.resolving);
      phase(PlaybackBringupPhase.ready);
      manager.state.setPlayWhenReady(false);
      phase(PlaybackBringupPhase.resolving);
      phase(PlaybackBringupPhase.ready);
      manager.state.setPlayWhenReady(true);
      manager.state.setBuffering(true);
      await tester.pump();
      await wait(tester, 40);
      final kinds = sent.map((r) => r.kind).toList();
      server.dispose();

      expect(kinds, ['cut']);
    });

    testWidgets('un flux qui lâche et se rouvre sans cesse est signalé', (tester) async {
      start(_FaultyManager());
      for (var i = 0; i < 3; i++) {
        manager.state.setBuffering(false);
        await tester.pump();
        phase(PlaybackBringupPhase.resolving);
        await wait(tester, 5);
        phase(PlaybackBringupPhase.ready);
        manager.state.setBuffering(false);
        await tester.pump();
        server.onPosition(Duration(seconds: i, milliseconds: 600));
        server.onPosition(Duration(seconds: i, milliseconds: 900));
      }
      final messages = sent.map((r) => r.message).toList();
      server.dispose();

      expect(messages.single, startsWith('Coupures répétées'));
    });

    testWidgets('image bloquée, le moteur s’arrête puis rouvre : reste une coupure', (tester) async {
      start();
      manager.state.setBuffering(true);
      await tester.pump();
      await wait(tester, 5);
      // L'arrêt du moteur, juste avant la réouverture.
      manager.state.setBuffering(false);
      await tester.pump();
      phase(PlaybackBringupPhase.resolving);
      await wait(tester, 9);
      final kinds = sent.map((r) => r.kind).toList();
      server.dispose();

      expect(kinds, ['cut']);
    });

    testWidgets('rouvrir parce que l’image est bloquée reste une coupure', (tester) async {
      start();
      manager.state.setBuffering(true);
      await tester.pump();
      await wait(tester, 5);
      phase(PlaybackBringupPhase.resolving);
      await wait(tester, 5);
      final kinds = sent.map((r) => r.kind).toList();
      server.dispose();

      expect(kinds, ['cut']);
    });
  });
}
