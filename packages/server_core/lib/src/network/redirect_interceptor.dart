import 'package:dio/dio.dart';

/// Interceptor that follows HTTP redirects (301, 302, 307, 308) for all
/// request methods including POST/PUT, which Dart's HttpClient does not
/// follow automatically.
Interceptor redirectInterceptor(Dio dio) {
  return InterceptorsWrapper(
    onError: (error, handler) async {
      final statusCode = error.response?.statusCode;
      if (statusCode != null &&
          (statusCode == 301 ||
              statusCode == 302 ||
              statusCode == 307 ||
              statusCode == 308)) {
        final depth =
            (error.requestOptions.extra['_redirectDepth'] as int?) ?? 0;
        if (depth >= 5) return handler.next(error);
        final location = error.response?.headers.value('location');
        if (location != null && location.isNotEmpty) {
          final original = error.requestOptions;
          final redirectUri = original.uri.resolve(location);
          try {
            // Cancelled, watched and timed as the caller asked: a save followed
            // here otherwise passed for one that had stopped moving.
            final response = await dio.request(
              redirectUri.toString(),
              data: original.data,
              queryParameters: original.queryParameters,
              cancelToken: original.cancelToken,
              onSendProgress: original.onSendProgress,
              onReceiveProgress: original.onReceiveProgress,
              options: Options(
                method: original.method,
                headers: original.headers,
                responseType: original.responseType,
                sendTimeout: original.sendTimeout,
                receiveTimeout: original.receiveTimeout,
                extra: {
                  ...original.extra,
                  '_redirectDepth': depth + 1,
                },
              ),
            );
            return handler.resolve(response);
          } on DioException catch (e) {
            return handler.next(e);
          }
        }
      }
      handler.next(error);
    },
  );
}
