import 'package:dio/dio.dart';

const _notAvailableOffline = 'Not available offline';

/// Whether [error] comes from the downloads catalog standing in for a server
/// that can't be reached, rather than from the server itself.
bool isOfflineError(DioException error) =>
    error.message == _notAvailableOffline;

/// Instant failures in the same DioException shapes callers already handle
/// for network loss, minus the connect-timeout stall.
DioException offlineNotFound(String path) => DioException(
  requestOptions: RequestOptions(path: path),
  response: Response(
    requestOptions: RequestOptions(path: path),
    statusCode: 404,
  ),
  type: DioExceptionType.badResponse,
  message: _notAvailableOffline,
);

DioException offlineUnavailable(String path) => DioException(
  requestOptions: RequestOptions(path: path),
  type: DioExceptionType.connectionError,
  message: _notAvailableOffline,
);
