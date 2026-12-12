/// Hors d'Android, iOS et ordinateur (navigateur), VJOD ne peut pas joindre
/// Sunshine (certificat auto-signé) : tout répond « rien ».
Future<String?> gamePcGetText(Uri uri, {String? auth}) async => null;

Future<List<int>?> gamePcGetBytes(Uri uri, {String? auth}) async => null;

Future<String?> gamePcSendJson(
  String method,
  Uri uri, {
  Map<String, String> headers = const {},
  Object? body,
}) async =>
    null;
