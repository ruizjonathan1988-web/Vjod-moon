import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'phone_pad_hub.dart';
import 'phone_pad_page.dart';

/// Port d'écoute préféré de la box (à côté de celui du jeu à deux, 55436).
const int phonePadDefaultPort = 55437;

/// « Tout le monde joue » : la box sert la page manette sur le Wi-Fi de la
/// maison et reçoit les téléphones par WebSocket. Rien ne passe par le
/// serveur : quelques millisecondes de trajet, et ça marche sans Internet.
class PhonePadServer {
  PhonePadServer({
    required this.busyPorts,
    required this.onState,
    required this.onMenu,
    this.onSeatsChanged,
    String? key,
  }) : key = key ?? newPhonePadKey();

  /// Places déjà tenues sur la box, relues à chaque arrivée.
  final Set<int> Function() busyPorts;

  /// Nouvel état de la manette de la place [port].
  final void Function(int port, PhonePadState state) onState;

  /// Bouton pause d'un téléphone.
  final void Function(int port) onMenu;

  /// Un téléphone arrive ou part : places tenues par les téléphones.
  final void Function(List<int> ports)? onSeatsChanged;

  /// Code secret du QR code.
  final String key;

  final PhonePadSeats _seats = PhonePadSeats();
  final Map<int, WebSocket> _sockets = {};
  final Map<int, void Function(String)> _senders = {};
  HttpServer? _http;
  int _nextClient = 1;

  bool get running => _http != null;

  /// Port réellement ouvert (0 si arrêté).
  int get port => _http?.port ?? 0;

  List<int> get ports => _seats.ports;

  /// Ouvre le serveur sur toutes les interfaces. Si [port] est pris, en prend
  /// un autre. Renvoie faux si rien n'a pu être ouvert.
  Future<bool> start({
    int port = phonePadDefaultPort,
    InternetAddress? address,
  }) async {
    if (_http != null) return true;
    final bind = address ?? InternetAddress.anyIPv4;
    HttpServer? http;
    for (final p in [port, 0]) {
      try {
        http = await HttpServer.bind(bind, p);
        break;
      } catch (_) {}
    }
    if (http == null) return false;
    _http = http;
    http.listen(_handle, onError: (_) {});
    return true;
  }

  /// Le lien à mettre dans le QR code, pour l'adresse [host] de la box.
  Uri link(String host) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: '/',
    queryParameters: {'k': key},
  );

  /// Adresse de la box sur le réseau de la maison, ou null.
  static Future<String?> lanAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      return pickPhonePadAddress([
        for (final i in interfaces)
          for (final a in i.addresses) (name: i.name, address: a.address),
      ]);
    } catch (_) {
      return null;
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      final keyOk = request.uri.queryParameters['k'] == key;
      if (path == '/ws') {
        if (!keyOk || !WebSocketTransformer.isUpgradeRequest(request)) {
          response.statusCode = HttpStatus.forbidden;
          await response.close();
          return;
        }
        final socket = await WebSocketTransformer.upgrade(request);
        _welcome(socket);
        return;
      }
      if (path == '/' && keyOk) {
        response.headers
          ..contentType = ContentType.html
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write(phonePadPageHtml);
        await response.close();
        return;
      }
      response.statusCode = path == '/'
          ? HttpStatus.forbidden
          : HttpStatus.notFound;
      if (path == '/') {
        response.headers.contentType = ContentType.html;
        response.write(
          '<!DOCTYPE html><meta charset="utf-8"><body style="font-family:'
          'sans-serif;padding:2em">Scanne le QR code affiché sur l\'écran '
          'du jeu.</body>',
        );
      }
      await response.close();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  void _welcome(WebSocket socket) {
    final client = joinClient((text) {
      try {
        socket.add(text);
      } catch (_) {}
    });
    if (client == null) {
      unawaited(socket.close());
      return;
    }
    _sockets[client] = socket;
    socket.listen(
      (data) {
        if (data is String) messageFrom(client, data);
      },
      onDone: () => leaveClient(client),
      onError: (_) => leaveClient(client),
      cancelOnError: true,
    );
  }

  /// Un téléphone arrive, d'ici (WebSocket) ou de loin (par Ma TV) : il
  /// reçoit sa place par [send]. Renvoie son identifiant, ou null si la
  /// partie est complète (il a alors reçu « complet »).
  int? joinClient(void Function(String text) send) {
    final client = _nextClient++;
    final seat = _seats.join(client, busyPorts());
    send(encodePhonePadWelcome(seat));
    if (seat == null) return null;
    _senders[client] = send;
    onSeatsChanged?.call(ports);
    return client;
  }

  /// Ce que la page manette du téléphone [client] envoie.
  void messageFrom(int client, String data) {
    final message = decodePhonePadMessage(data);
    final port = _seats.portOf(client);
    if (message == null || port == null) return;
    switch (message) {
      case final PhonePadState state:
        onState(port, state);
      case PhonePadMenu():
        onMenu(port);
    }
  }

  /// Le téléphone [client] s'en va : ses boutons sont relâchés.
  void leaveClient(int client) {
    _sockets.remove(client);
    _senders.remove(client);
    final port = _seats.leave(client);
    if (port == null) return;
    onState(port, const PhonePadState(0));
    onSeatsChanged?.call(ports);
  }

  /// Ferme tout : les téléphones reçoivent « partie terminée ».
  Future<void> stop() async {
    final http = _http;
    _http = null;
    final sockets = Map.of(_sockets);
    _sockets.clear();
    final senders = Map.of(_senders);
    _senders.clear();
    final released = _seats.ports;
    _seats.clear();
    for (final send in senders.values) {
      try {
        send(jsonEncode({'bye': 1}));
      } catch (_) {}
    }
    for (final socket in sockets.values) {
      try {
        await socket.close();
      } catch (_) {}
    }
    for (final port in released) {
      onState(port, const PhonePadState(0));
    }
    if (released.isNotEmpty) onSeatsChanged?.call(const []);
    await http?.close(force: true);
  }
}
