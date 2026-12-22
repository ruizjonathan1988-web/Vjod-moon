import 'dart:async';
import 'dart:io';

import '../phone_pad/phone_pad_hub.dart' show newPhonePadKey;
import 'second_screen_page.dart';

/// Port préféré (à côté de celui des téléphones-manettes, 55437).
const int secondScreenDefaultPort = 55438;

/// Téléphones au plus en même temps.
const int secondScreenMaxPhones = 12;

/// La télé sert la page du 2e écran sur le Wi-Fi de la maison et y pousse ce
/// qui joue. Le téléphone ne fait que regarder : rien de ce qu'il envoie
/// n'est lu.
class SecondScreenServer {
  SecondScreenServer({required this.onPhones, String? key}) : key = key ?? newPhonePadKey();

  /// Un téléphone arrive ou part : combien sont là.
  final void Function(int count) onPhones;

  /// Code secret du QR code : sans lui, rien ne sort.
  final String key;

  final Set<WebSocket> _phones = {};
  HttpServer? _http;

  int get port => _http?.port ?? 0;
  int get phones => _phones.length;

  Future<bool> start({int port = secondScreenDefaultPort, InternetAddress? address}) async {
    if (_http != null) return true;
    HttpServer? http;
    for (final p in [port, 0]) {
      try {
        http = await HttpServer.bind(address ?? InternetAddress.anyIPv4, p);
        break;
      } catch (_) {}
    }
    if (http == null) return false;
    _http = http;
    http.listen(_handle, onError: (_) {});
    return true;
  }

  Uri link(String host) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: '/',
    queryParameters: {'k': key},
  );

  void send(String message) {
    for (final phone in _phones.toList()) {
      try {
        phone.add(message);
      } catch (_) {}
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      final keyOk = request.uri.queryParameters['k'] == key;
      if (path == '/ws') {
        if (!keyOk || _phones.length >= secondScreenMaxPhones || !WebSocketTransformer.isUpgradeRequest(request)) {
          response.statusCode = HttpStatus.forbidden;
          await response.close();
          return;
        }
        _welcome(await WebSocketTransformer.upgrade(request));
        return;
      }
      response.headers
        ..contentType = ContentType.html
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('Referrer-Policy', 'no-referrer');
      if (path == '/' && keyOk) {
        response.write(secondScreenPageHtml);
      } else {
        response.statusCode = path == '/' ? HttpStatus.forbidden : HttpStatus.notFound;
        response.write(
          '<!DOCTYPE html><meta charset="utf-8"><body style="font-family:sans-serif;padding:2em">'
          'Scanne le QR code affiché à la télé.</body>',
        );
      }
      await response.close();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  void _welcome(WebSocket phone) {
    phone.pingInterval = const Duration(seconds: 20);
    _phones.add(phone);
    phone.listen(
      (_) {},
      onDone: () => _leave(phone),
      onError: (_) => _leave(phone),
      cancelOnError: true,
    );
    onPhones(_phones.length);
  }

  void _leave(WebSocket phone) {
    if (_phones.remove(phone)) onPhones(_phones.length);
  }

  Future<void> stop() async {
    final http = _http;
    _http = null;
    final phones = _phones.toList();
    _phones.clear();
    for (final phone in phones) {
      try {
        await phone.close();
      } catch (_) {}
    }
    await http?.close(force: true);
  }
}
