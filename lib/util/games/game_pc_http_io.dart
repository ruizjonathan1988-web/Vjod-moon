import 'dart:convert';
import 'dart:io';

/// Lit une adresse de Sunshine. Sunshine signe sa page d'administration
/// lui-même : le certificat n'est accepté que pour l'hôte et le port
/// demandés, jamais pour le reste de l'appli.
Future<List<int>?> gamePcGetBytes(Uri uri, {String? auth}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..badCertificateCallback =
        (cert, host, port) => host == uri.host && port == uri.port;
  try {
    final request = await client.getUrl(uri).timeout(const Duration(seconds: 5));
    if (auth != null) request.headers.set(HttpHeaders.authorizationHeader, auth);
    final response =
        await request.close().timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) {
      await response.drain<void>();
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      bytes.addAll(chunk);
      if (bytes.length > 8 * 1024 * 1024) return null;
    }
    return bytes;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<String?> gamePcGetText(Uri uri, {String? auth}) async {
  final bytes = await gamePcGetBytes(uri, auth: auth);
  if (bytes == null) return null;
  try {
    return utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return null;
  }
}

/// Envoie une requête JSON (Freebox) et rend le texte de la réponse, même
/// en cas d'erreur HTTP : la Freebox y met son code d'erreur. Null si rien
/// n'a répondu. Même règle de certificat que [gamePcGetBytes].
Future<String?> gamePcSendJson(
  String method,
  Uri uri, {
  Map<String, String> headers = const {},
  Object? body,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..badCertificateCallback =
        (cert, host, port) => host == uri.host && port == uri.port;
  try {
    final request =
        await client.openUrl(method, uri).timeout(const Duration(seconds: 6));
    headers.forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response =
        await request.close().timeout(const Duration(seconds: 8));
    return await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 8));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
