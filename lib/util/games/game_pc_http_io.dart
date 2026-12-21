import 'dart:convert';
import 'dart:io';

/// Lit l'état de Sunshine (/serverinfo, en HTTP, sans mot de passe). Au
/// plus 64 Ko : la réponse fait quelques lignes.
Future<String?> gamePcGetText(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  try {
    final request = await client.getUrl(uri).timeout(const Duration(seconds: 5));
    final response = await request.close().timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) {
      await response.drain<void>();
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      bytes.addAll(chunk);
      if (bytes.length > 64 * 1024) return null;
    }
    return utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
