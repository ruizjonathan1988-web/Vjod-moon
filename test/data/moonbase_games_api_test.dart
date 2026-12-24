import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_core/server_core.dart';

void main() {
  MoonbaseGamesApi createApi() => MoonbaseGamesApi(
    Dio(),
    () => 'http://redstar.example:8101',
    () => 'test-token',
    ServerType.jellyfin,
  );

  for (final core in ['mame', 'arcade']) {
    test('$core player URL preserves the original encoded ZIP filename', () {
      final player = Uri.parse(
        createApi().playerUrl(
          libraryId: 'Retro Games',
          gameId: 'opaque-token',
          core: core,
          romFileName: 'Atari Tetris (set 1).zip',
        ),
      );

      final rom = Uri.parse(player.queryParameters['rom']!);
      expect(rom.pathSegments.last, 'Atari Tetris (set 1).zip');
      expect(
        Uri.decodeComponent(rom.path),
        endsWith('/opaque-token/Atari Tetris (set 1).zip'),
      );
      expect(rom.queryParameters['ApiKey'], 'test-token');
    });
  }

  test('non-arcade player URL retains the legacy token-only route', () {
    final player = Uri.parse(
      createApi().playerUrl(
        libraryId: 'Retro Games',
        gameId: 'opaque-token',
        core: 'snes',
        romFileName: 'Example Game.zip',
      ),
    );

    final rom = Uri.parse(player.queryParameters['rom']!);
    expect(rom.pathSegments.last, 'opaque-token');
    expect(rom.path, isNot(contains('Example Game.zip')));
  });

  test('player URL uses the supplied core-specific save namespace', () {
    final player = Uri.parse(
      createApi().playerUrl(
        libraryId: 'Retro Games',
        gameId: 'opaque-token',
        core: 'arcade',
        includeSaveUrl: true,
        saveId: 'ejs-arcade-opaque-token',
      ),
    );

    final save = Uri.parse(player.queryParameters['save']!);
    expect(save.path, endsWith('/Saves/ejs-arcade-opaque-token'));
    expect(save.queryParameters['kind'], 'state');
    expect(save.queryParameters['ApiKey'], 'test-token');
  });

  test(
    'artwork protocol models tolerate omitted and malformed optional fields',
    () {
      final system = GameSystem.fromJson({
        'id': 'nes',
        'gameCount': 'not-a-number',
        'previewArtwork': {
          'selectionGeneration': 'inventory-7',
          'panels': [
            {
              'gameId': 'zelda',
              'artwork': {
                'state': 'thumbnailReady',
                'url': 42,
                'revision': 'rev-1',
                'retryAfterSeconds': 'not-a-number',
                'refreshAfterSeconds': {},
              },
            },
            {'gameId': 'empty', 'artwork': 'not-an-object'},
          ],
        },
      });

      expect(system.previewArtwork?.selectionGeneration, 'inventory-7');
      expect(system.gameCount, 0);
      expect(system.previewArtwork?.panels, hasLength(2));
      expect(system.previewArtwork?.panels.first.artwork.isRenderable, isFalse);
      expect(
        system.previewArtwork?.panels.first.artwork.retryAfterSeconds,
        isNull,
      );
      expect(
        system.previewArtwork?.panels.first.artwork.refreshAfterSeconds,
        isNull,
      );
      expect(system.previewArtwork?.panels.last.artwork.state, isEmpty);

      final manifest = GameArtworkManifest.fromJson({
        'generation': 'artwork-7',
        'entries': [
          {
            'gameId': 'zelda',
            'artwork': {
              'boxart': {'state': 'thumbnailReady', 'url': '/art/box'},
              'snap': {'state': 'missing'},
              'title': 'malformed',
            },
          },
        ],
      });
      final capabilities = GameArtworkCapabilities.fromJson({
        'protocolVersion': 2,
        'manifest': true,
        'versionedAssets': true,
        'priorityHints': true,
        'systemPreviews': true,
      });
      final priority = GameArtworkPriorityRequest(
        systemId: 'nes',
        knownGeneration: 'artwork-7',
        items: const [
          GameArtworkPriorityItem(gameId: 'zelda', roles: ['boxart', 'snap']),
        ],
      );

      expect(manifest.entries.single.artwork.keys, ['boxart', 'snap']);
      expect(manifest.entries.single.artwork['boxart']?.isRenderable, isTrue);
      expect(capabilities.supportsManifest, isTrue);
      expect(capabilities.supportsVersionedAssets, isTrue);
      expect(capabilities.supportsPriorityHints, isTrue);
      expect(capabilities.supportsSystemPreviews, isTrue);
      expect(priority.toJson(), {
        'systemId': 'nes',
        'knownGeneration': 'artwork-7',
        'items': [
          {
            'gameId': 'zelda',
            'roles': ['boxart', 'snap'],
          },
        ],
      });
      expect(GameArtworkCapabilities.fromJson({}).supportsManifest, isFalse);
      expect(
        GameArtworkCapabilities.fromJson({
          'protocolVersion': 'two',
        }).supportsManifest,
        isFalse,
      );
    },
  );

  test('protocol 3 descriptors carry artwork dimensions', () {
    final descriptor = GameArtworkDescriptor.fromJson({
      'state': 'thumbnailReady',
      'url': '/art/box',
      'width': 512,
      'height': 374,
    });
    final protocol3 = GameArtworkCapabilities.fromJson({
      'protocolVersion': 3,
      'manifest': true,
      'dimensions': true,
    });

    expect(descriptor.aspectRatio, closeTo(1.369, 0.001));
    expect(
      GameArtworkDescriptor.fromJson({'state': 'pending'}).aspectRatio,
      isNull,
    );
    expect(
      GameArtworkDescriptor.fromJson({'state': 'x', 'width': 512, 'height': 0})
          .aspectRatio,
      isNull,
    );
    expect(protocol3.supportsDimensions, isTrue);
    expect(protocol3.supportsManifest, isTrue);
    expect(
      GameArtworkCapabilities.fromJson({
        'protocolVersion': 2,
        'dimensions': true,
      }).supportsDimensions,
      isFalse,
    );
  });

  test('versioned artwork URLs retain the authenticated server origin', () {
    final artwork = Uri.parse(
      createApi().artworkUrl('/Moonfin/Games/retro/Artwork/zelda/boxart/rev-1'),
    );

    expect(artwork.host, 'redstar.example');
    expect(artwork.path, '/Moonfin/Games/retro/Artwork/zelda/boxart/rev-1');
    expect(artwork.queryParameters['ApiKey'], 'test-token');
  });

  test(
    'cancelArtworkRequests cancels active manifest and priority calls',
    () async {
      final adapter = _BlockingArtworkAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final api = MoonbaseGamesApi(
        dio,
        () => 'http://redstar.example:8101',
        () => 'test-token',
        ServerType.jellyfin,
      );
      final manifest = api.getArtworkManifest('library', systemId: 'nes');
      final priority = api.submitArtworkPriority(
        'library',
        const GameArtworkPriorityRequest(
          systemId: 'nes',
          knownGeneration: 'generation-1',
          items: <GameArtworkPriorityItem>[],
        ),
      );
      final manifestExpectation = expectLater(
        manifest,
        throwsA(isA<DioException>()),
      );
      final priorityExpectation = expectLater(
        priority,
        throwsA(isA<DioException>()),
      );
      await adapter.bothStarted.future;

      api.cancelArtworkRequests();

      await manifestExpectation;
      await priorityExpectation;
      await adapter.allCancelled.future;
      expect(adapter.active, 0);
    },
  );

  test('artwork cancellation is isolated to its adapter owner', () async {
    final adapter = _BlockingArtworkAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final api = MoonbaseGamesApi(
      dio,
      () => 'http://redstar.example:8101',
      () => 'test-token',
      ServerType.jellyfin,
    );
    final manifestOwner = Object();
    final priorityOwner = Object();
    final manifest = api.getArtworkManifest(
      'library',
      systemId: 'nes',
      cancellationOwner: manifestOwner,
    );
    final priority = api.submitArtworkPriority(
      'library',
      const GameArtworkPriorityRequest(
        systemId: 'nes',
        knownGeneration: 'generation-1',
        items: <GameArtworkPriorityItem>[],
      ),
      cancellationOwner: priorityOwner,
    );
    final manifestExpectation = expectLater(
      manifest,
      throwsA(isA<DioException>()),
    );
    final priorityExpectation = expectLater(
      priority,
      throwsA(isA<DioException>()),
    );
    await adapter.bothStarted.future;

    api.cancelArtworkRequests(cancellationOwner: manifestOwner);
    await manifestExpectation;
    expect(adapter.active, 1);

    api.cancelArtworkRequests(cancellationOwner: priorityOwner);
    await priorityExpectation;
    await adapter.allCancelled.future;
    expect(adapter.active, 0);
  });

  group('sending a big save over a bad line', () {
    final save = Uint8List.fromList(
      List.generate(10 * _SlowLine.pieceSize, (i) => i % 251),
    );

    MoonbaseGamesApi over(_SlowLine line) {
      final dio = Dio()..httpClientAdapter = line;
      dio.interceptors.add(redirectInterceptor(dio));
      return MoonbaseGamesApi(
        dio,
        () => 'http://redstar.example:8101',
        () => 'test-token',
        ServerType.jellyfin,
      );
    }

    test('it dies half way: given up a minute later, not a quarter of an '
        'hour', () {
      fakeAsync((async) {
        final line = _SlowLine(diesAt: save.length ~/ 3);
        Object? error;
        unawaited(
          over(line).putSave('zelda', save).catchError((Object e) {
            error = e;
          }),
        );
        async.elapse(const Duration(minutes: 1));
        expect(error, isNull);
        expect(line.dropped, isFalse);
        async.elapse(const Duration(minutes: 1));
        expect(
          error,
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.sendTimeout,
          ),
        );
        expect(line.dropped, isTrue);
      });
    });

    test('it is slow but still moving: the save makes it', () {
      fakeAsync((async) {
        final line = _SlowLine();
        var saved = false;
        unawaited(
          over(line).putSave('zelda', save).then((_) => saved = true),
        );
        async.elapse(const Duration(minutes: 1));
        expect(saved, isFalse);
        async.elapse(const Duration(minutes: 1));
        expect(saved, isTrue);
        expect(line.received.toBytes(), save);
        expect(line.dropped, isFalse);
      });
    });

    test('the server has moved: the save sent on to its new address makes it '
        'too', () {
      fakeAsync((async) {
        final line = _SlowLine(movedTo: 'https://redstar.example/save');
        var saved = false;
        unawaited(
          over(line).putSave('zelda', save).then((_) => saved = true),
        );
        async.elapse(const Duration(minutes: 2));
        expect(saved, isTrue);
        expect(line.received.toBytes(), save);
        expect(line.dropped, isFalse);
      });
    });

    for (final (what, line, expected) in [
      ('that save is read, not the one before', _SlowLine(), save),
      (
        'it never does, and the one before is read',
        _SlowLine(diesAt: save.length ~/ 3),
        _SlowLine.before,
      ),
    ]) {
      test('the game is reopened before its save has landed: $what', () {
        fakeAsync((async) {
          final api = over(line);
          List<int>? read;
          unawaited(api.putSave('zelda', save).catchError((Object _) {}));
          async.elapse(const Duration(seconds: 10));
          unawaited(api.getSave('zelda').then((bytes) => read = bytes));
          async.elapse(const Duration(minutes: 2));
          expect(read, expected);
        });
      });
    }
  });
}

/// A line that carries 8 KB a second, until it dies for good.
class _SlowLine implements HttpClientAdapter {
  _SlowLine({this.diesAt, this.movedTo});

  static const pieceSize = 64 * 1024;

  /// The save the server gives until another has fully landed.
  static const before = [1, 2, 3];
  List<int> _stored = before;

  final int? diesAt;

  /// Where the first request is told to go instead.
  String? movedTo;
  final received = BytesBuilder();
  bool dropped = false;

  Future<void> _carry(Stream<Uint8List> body) async {
    await for (final piece in body) {
      received.add(piece);
      if (received.length >= (diesAt ?? double.infinity)) {
        await Completer<void>().future;
      }
      await Future<void>.delayed(Duration(seconds: piece.length ~/ 8192));
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    unawaited(cancelFuture?.then((_) => dropped = true));
    if (movedTo case final address?) {
      movedTo = null;
      await requestStream!.drain<void>();
      return ResponseBody.fromString(
        '',
        308,
        headers: {
          'location': [address],
        },
      );
    }
    if (options.method == 'GET') return ResponseBody.fromBytes(_stored, 200);
    // The only limit Dio's own adapter puts on this part.
    final limit = options.sendTimeout;
    final carried = _carry(requestStream!);
    await (limit == null ? carried : carried.timeout(limit));
    _stored = received.toBytes();
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

class _BlockingArtworkAdapter implements HttpClientAdapter {
  final Completer<void> bothStarted = Completer<void>();
  final Completer<void> allCancelled = Completer<void>();
  int active = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    active++;
    if (active == 2 && !bothStarted.isCompleted) bothStarted.complete();
    try {
      await cancelFuture;
    } finally {
      active--;
      if (active == 0 && !allCancelled.isCompleted) allCancelled.complete();
    }
    throw DioException(requestOptions: options, type: DioExceptionType.cancel);
  }

  @override
  void close({bool force = false}) {}
}
