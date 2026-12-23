// VJOD 5.91 : les films du serveur signalent aussi leurs soucis.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/data/services/vjod/playback_trouble.dart';
import 'package:moonfin/data/services/vjod/server_playback_trouble.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
}
