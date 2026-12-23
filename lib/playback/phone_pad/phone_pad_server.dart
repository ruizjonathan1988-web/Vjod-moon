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
    this.onVisit,
    this.silence = const Duration(seconds: 3),
    this.gone = const Duration(seconds: 20),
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

  /// Un téléphone a reçu la page (pour dire « c'est arrivé jusqu'ici » si
  /// la manette ne se branche pas ensuite).
  final void Function()? onVisit;

  /// Un Wi-Fi qui coupe ne ferme pas la liaison : la box n'en sait rien. La
  /// page envoie son état chaque seconde ; après [silence] sans nouvelles, on
  /// relâche ses boutons, après [gone] on rend sa place.
  final Duration silence;
  final Duration gone;

  /// Code secret du QR code.
  final String key;

  final PhonePadSeats _seats = PhonePadSeats();
  final Map<int, _Phone> _phones = {};
  // Le numéro déjà donné à chaque téléphone : il revient à la même place.
  final Map<String, int> _clientOf = {};
  HttpServer? _http;
  Timer? _watch;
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
        final id = request.uri.queryParameters['id'] ?? '';
        final socket = await WebSocketTransformer.upgrade(request);
        _welcome(socket, id.length > 64 ? '' : id);
        return;
      }
      if (path == '/' && keyOk) {
        response.headers
          ..contentType = ContentType.html
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write(phonePadPageHtml);
        await response.close();
        onVisit?.call();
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

  void _welcome(WebSocket socket, String id) {
    final client = _clientOf[id] ?? _nextClient++;
    final seat = _seats.join(client, busyPorts());
    socket.add(encodePhonePadWelcome(seat));
    if (seat == null) {
      unawaited(socket.close());
      return;
    }
    if (id.isNotEmpty) _clientOf[id] = client;
    final phone = _Phone(client, socket);
    final before = _phones[client];
    _phones[client] = phone;
    if (before == null) {
      onSeatsChanged?.call(ports);
    } else {
      // Il revient par une autre liaison avant que l'ancienne soit tombée.
      onState(seat, const PhonePadState(0));
      try {
        before.socket.add(jsonEncode({'twice': 1}));
        unawaited(before.socket.close());
      } catch (_) {}
    }
    socket.listen(
      (data) {
        if (data is! String || !identical(_phones[client], phone)) return;
        phone.heard();
        final message = decodePhonePadMessage(data);
        final port = _seats.portOf(client);
        if (message == null || port == null) return;
        switch (message) {
          case final PhonePadState state:
            onState(port, state);
          case PhonePadMenu():
            onMenu(port);
        }
      },
      onDone: () => _leave(phone),
      onError: (_) => _leave(phone),
      cancelOnError: true,
    );
    _watch ??= Timer.periodic(silence ~/ 3, (_) => _checkSilence());
  }

  /// Une vraie manette a pris la place d'un téléphone (le joueur lui a réservé
  /// ce numéro) : le téléphone passe à la première place libre.
  void giveWay() {
    final busy = busyPorts();
    var moved = false;
    for (final phone in List.of(_phones.values)) {
      final from = _seats.portOf(phone.client);
      if (from == null || !busy.contains(from)) continue;
      moved = true;
      onState(from, const PhonePadState(0));
      _seats.leave(phone.client);
      final to = _seats.join(phone.client, busy);
      try {
        phone.socket.add(encodePhonePadWelcome(to));
      } catch (_) {}
      if (to == null) {
        _phones.remove(phone.client);
        unawaited(phone.socket.close());
      }
    }
    if (moved) onSeatsChanged?.call(ports);
  }

  void _checkSilence() {
    for (final phone in List.of(_phones.values)) {
      final quiet = phone.quiet.elapsed;
      if (quiet >= gone) {
        _leave(phone);
        unawaited(phone.socket.close());
      } else if (quiet >= silence && !phone.released) {
        phone.released = true;
        final port = _seats.portOf(phone.client);
        if (port != null) onState(port, const PhonePadState(0));
      }
    }
  }

  void _leave(_Phone phone) {
    // Une liaison déjà remplacée n'emporte pas la place de la nouvelle.
    if (!identical(_phones[phone.client], phone)) return;
    _phones.remove(phone.client);
    if (_phones.isEmpty) {
      _watch?.cancel();
      _watch = null;
    }
    final port = _seats.leave(phone.client);
    if (port == null) return;
    // Le téléphone est parti : on relâche tout ce qu'il tenait.
    onState(port, const PhonePadState(0));
    onSeatsChanged?.call(ports);
  }

  /// Ferme tout : les téléphones reçoivent « partie terminée ».
  Future<void> stop() async {
    final http = _http;
    _http = null;
    _watch?.cancel();
    _watch = null;
    final phones = List.of(_phones.values);
    _phones.clear();
    _clientOf.clear();
    final released = _seats.ports;
    _seats.clear();
    for (final phone in phones) {
      try {
        phone.socket.add(jsonEncode({'bye': 1}));
        await phone.socket.close();
      } catch (_) {}
    }
    for (final port in released) {
      onState(port, const PhonePadState(0));
    }
    await http?.close(force: true);
  }
}

/// Un téléphone branché.
class _Phone {
  _Phone(this.client, this.socket);

  final int client;
  final WebSocket socket;

  /// Le temps depuis son dernier message.
  final Stopwatch quiet = Stopwatch()..start();

  /// Ses boutons ont été relâchés faute de nouvelles.
  bool released = false;

  void heard() {
    quiet.reset();
    released = false;
  }
}
