import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/cast/cast_provider.dart';
import 'package:moonfin/data/services/cast/cast_service.dart';
import 'package:moonfin/data/services/cast/cast_target.dart';
import 'package:moonfin/data/services/cast/cast_transport_controls.dart';

/// A television reached through the server, which has to be asked where it is.
class _Television extends Fake
    implements CastProvider, CastTransportControls, PollableRemoteState {
  RemotePlaybackSnapshot? snapshot = const RemotePlaybackSnapshot(
    state: 'playing',
  );

  @override
  Set<CastTargetKind> get supportedKinds => {CastTargetKind.jellyfinSession};

  @override
  Set<CastTargetKind> get controllableKinds => supportedKinds;

  @override
  Future<void> playToTarget(
    CastTarget target, {
    required AggregatedItem item,
    List<AggregatedItem>? queueItems,
    int? startPositionTicks,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}

  @override
  Future<RemotePlaybackSnapshot?> fetchRemoteSnapshot(
    CastTargetKind kind,
  ) async => snapshot;
}

void main() {
  late _Television tv;
  late CastService cast;

  Future<void> send(WidgetTester tester) async {
    tv = _Television();
    cast = CastService([tv]);
    await cast.playToTarget(
      const CastTarget(
        id: 'tv',
        kind: CastTargetKind.jellyfinSession,
        title: 'Salon',
      ),
      item: const AggregatedItem(id: 'film', serverId: 's', rawData: {}),
    );
    await tester.pump();
    expect(cast.remoteStateNotifier.value, 'playing');
  }

  testWidgets('une télé éteinte ne reste pas « en lecture »', (tester) async {
    await send(tester);
    tv.snapshot = null;
    await tester.pump(const Duration(seconds: 20));

    expect(cast.remoteStateNotifier.value, isNull);
    expect(cast.remoteErrorNotifier.value, contains('plus de nouvelles'));
    await cast.dispose();
  });

  testWidgets('une réponse manquée ne change rien', (tester) async {
    await send(tester);
    tv.snapshot = null;
    await tester.pump(const Duration(seconds: 6));

    expect(cast.remoteStateNotifier.value, 'playing');
    expect(cast.remoteErrorNotifier.value, isNull);
    await cast.dispose();
  });

  testWidgets('la télé rallumée revient toute seule', (tester) async {
    await send(tester);
    tv.snapshot = null;
    await tester.pump(const Duration(seconds: 20));
    tv.snapshot = const RemotePlaybackSnapshot(state: 'paused');
    await tester.pump(const Duration(seconds: 6));

    expect(cast.remoteStateNotifier.value, 'paused');
    await cast.dispose();
  });
}
