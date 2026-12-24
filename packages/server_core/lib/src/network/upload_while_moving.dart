import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// What the request of an [uploadWhileMoving] has to carry.
typedef MovingUpload = ({
  Stream<Uint8List> body,
  CancelToken cancelToken,
  ProgressCallback onSendProgress,
  Duration sendTimeout,
});

const _pieceSize = 64 * 1024;

/// Bytes per second. Slower than any line still worth waiting for.
const _slowestLine = 8000;

/// Sends [bytes] with [send], and gives up once nothing has moved for
/// [patience].
///
/// Dio puts no limit on writing a body unless told to, so a line that died half
/// way held the request for a quarter of an hour, and every save made since
/// waited behind it. A plain limit has to fit the slowest line, which is several
/// minutes for a big save. This one only asks for the body to keep going out.
Future<T> uploadWhileMoving<T>(
  List<int> bytes,
  Future<T> Function(MovingUpload upload) send, {
  Duration patience = const Duration(minutes: 1),
}) async {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final cancelToken = CancelToken();
  Timer? idle;
  var stuck = false;
  var over = false;
  try {
    return await send((
      // In pieces, each counted as it leaves. A single block counts as gone
      // from the start.
      body: Stream.fromIterable([
        for (var start = 0; start < data.length; start += _pieceSize)
          Uint8List.sublistView(
            data,
            start,
            math.min(start + _pieceSize, data.length),
          ),
      ]),
      cancelToken: cancelToken,
      // Not timed before the first piece: until then the request may only be
      // queueing for a connection.
      onSendProgress: (_, _) {
        idle?.cancel();
        if (over) return;
        idle = Timer(patience, () {
          stuck = true;
          cancelToken.cancel();
        });
      },
      // For whatever a cancelled request leaves behind: it would keep its place
      // in the queue.
      sendTimeout: patience + Duration(seconds: data.length ~/ _slowestLine),
    ));
  } on DioException catch (e) {
    if (!stuck) rethrow;
    throw DioException.sendTimeout(
      timeout: patience,
      requestOptions: e.requestOptions,
    );
  } finally {
    over = true;
    idle?.cancel();
  }
}
