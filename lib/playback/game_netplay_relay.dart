import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../data/services/vjod/tv_sources.dart';

/// VJOD 5.57 : le jeu à deux en ligne passe par Ma TV (3.127), sans Tailscale
/// ni port ouvert sur la box. Chacun se connecte à Ma TV, qui recopie les
/// octets de l'un vers l'autre.
///
/// Le moteur de jeu à deux (native/libretro_host/lh_netplay.c) ne change
/// pas : il parle toujours en TCP, mais à ce pont, sur l'appareil même
/// (127.0.0.1). Côté hôte, le pont se connecte au port du moteur dès que
/// l'ami arrive ; côté invité, le moteur se connecte au pont.
///
/// Le pont parle à Ma TV par une WebSocket ; si le serveur web ne la laisse
/// pas passer, par des requêtes ordinaires (envoi / attente d'une seconde).

/// Une partie qui attend un ami, telle que Ma TV la liste.
@immutable
class NetplayRoom {
  const NetplayRoom({
    required this.code,
    this.title = '',
    this.system = '',
    this.route = '',
    this.who = '',
    this.ageSeconds = 0,
  });

  final String code;
  final String title;
  final String system;

  /// L'écran de jeu à ouvrir pour la rejoindre ('' si le jeu est sur
  /// l'appareil de l'hôte seulement).
  final String route;
  final String who;
  final int ageSeconds;

  static NetplayRoom? fromJson(Object? json) {
    if (json is! Map) return null;
    final code = json['code']?.toString() ?? '';
    if (!isNetplayRoomCode(code)) return null;
    return NetplayRoom(
      code: code,
      title: json['titre']?.toString() ?? '',
      system: json['systeme']?.toString() ?? '',
      route: json['route']?.toString() ?? '',
      who: json['qui']?.toString() ?? '',
      ageSeconds: (json['depuis'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Un code de partie Ma TV : 4 chiffres.
bool isNetplayRoomCode(String text) => RegExp(r'^\d{4}$').hasMatch(text.trim());

/// L'écran de jeu à rejoindre : celui de l'hôte, sans ses réglages de partie
/// à deux ni « recommencer à zéro » (l'invité reçoit la partie de l'hôte).
String netplayJoinRoute(String hostRoute, String code) {
  final uri = Uri.tryParse(hostRoute);
  if (uri == null || !uri.path.startsWith('/game-player/')) return '';
  final query = Map<String, String>.of(uri.queryParameters)
    ..removeWhere((k, _) => k.startsWith('np') || k == 'fresh')
    ..['np'] = 'join'
    ..['npCode'] = code;
  return uri.replace(queryParameters: query).toString();
}

/// L'adresse de la WebSocket de Ma TV pour [code] et [role] (h ou i).
Uri netplayRelaySocketUri(TvSourcesServer server, String code, String role) {
  final http = server.endpoint('/tv/api/jeu2/ws', {'code': code, 'role': role});
  return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws');
}

/// Les appels à Ma TV pour les parties à deux.
class NetplayRelayApi {
  NetplayRelayApi({TvSourcesServer? server, HttpClient? client})
    : _server = server,
      _client = client;

  final TvSourcesServer? _server;
  final HttpClient? _client;

  TvSourcesServer? get server {
    if (_server != null) return _server;
    try {
      return TvSourcesClient().server;
    } catch (_) {
      return null;
    }
  }

  /// Ma TV est connue de cet appareil (sinon : seulement Tailscale).
  bool get available => !kIsWeb && server != null;

  Future<Object?> _call(String method, String path, [Object? body]) async {
    final s = server;
    if (s == null) return null;
    final client = _client ?? HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 8);
      final req = await client.openUrl(method, s.endpoint(path));
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) return null;
      return jsonDecode(text);
    } catch (_) {
      return null;
    } finally {
      if (_client == null) client.close(force: true);
    }
  }

  /// Ouvre une partie ; null si Ma TV ne répond pas (ou trop ancienne).
  Future<NetplayRoom?> create({
    required String title,
    required String system,
    required String route,
    required String who,
  }) async => NetplayRoom.fromJson(
    await _call('POST', '/tv/api/jeu2/salons', {
      'titre': title,
      'systeme': system,
      'route': route,
      'qui': who,
    }),
  );

  /// Les parties qui attendent un ami ; null si Ma TV ne répond pas.
  Future<List<NetplayRoom>?> list() async {
    final json = await _call('GET', '/tv/api/jeu2/salons');
    if (json is! Map || json['salons'] is! List) return null;
    return [
      for (final r in json['salons'] as List)
        ?NetplayRoom.fromJson(r),
    ];
  }
}

/// Le lien avec Ma TV pour une place (hôte ou invité) d'une partie.
abstract class _RelayLink {
  void Function(Uint8List data)? onData;
  void Function(String event)? onEvent;
  void Function()? onDone;

  void send(Uint8List data);
  Future<void> close();
}

class _SocketLink extends _RelayLink {
  _SocketLink(this._ws) {
    _ws.listen(
      (message) {
        if (message is String) {
          onEvent?.call(message.trim());
        } else if (message is List<int>) {
          onData?.call(message is Uint8List ? message : Uint8List.fromList(message));
        }
      },
      onDone: () => onDone?.call(),
      onError: (_) => onDone?.call(),
      cancelOnError: true,
    );
  }

  final WebSocket _ws;

  @override
  void send(Uint8List data) {
    if (_ws.readyState == WebSocket.open) _ws.add(data);
  }

  @override
  Future<void> close() async {
    try {
      await _ws.close(1000);
    } catch (_) {}
  }
}

/// Sans WebSocket : une requête d'envoi à la fois (les octets en attente
/// partent ensemble) et une attente d'au plus une seconde pour recevoir.
///
/// Une réponse peut se perdre en route. Les paquets sont donc numérotés
/// (« n ») : Ma TV rend de nouveau celui qu'on n'a pas dit avoir reçu, et ne
/// transmet pas deux fois celui qu'on renvoie. Un Ma TV plus ancien ignore le
/// numéro, et tout se passe comme avant.
class _HttpLink extends _RelayLink {
  _HttpLink(this._server, this._code, this._role) {
    _client.connectionTimeout = const Duration(seconds: 8);
    unawaited(_receiveLoop());
  }

  final TvSourcesServer _server;
  final String _code;
  final String _role;
  final HttpClient _client = HttpClient();
  final BytesBuilder _outgoing = BytesBuilder(copy: false);
  bool _sending = false;
  bool _closed = false;

  /// Ce Ma TV connaît les numéros : un envoi raté se refait sans risque.
  bool _numbered = false;

  /// Le numéro du dernier paquet envoyé, et du dernier bien reçu.
  int _sent = 0;
  int _received = 0;

  Uri _uri(String what, [int? n]) => _server.endpoint('/tv/api/jeu2/$what', {
    'code': _code,
    'role': _role,
    if (n != null) 'n': '$n',
  });

  Future<bool> hello() async => await _post('envoi', Uint8List(0), 0) == 200;

  /// Le code de la réponse, ou null si elle n'est pas arrivée.
  Future<int?> _post(String what, Uint8List body, [int? n]) async {
    try {
      final req = await _client.postUrl(_uri(what, n));
      req.headers.contentType = ContentType.binary;
      req.contentLength = body.length;
      req.add(body);
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      if (n == 0 && res.statusCode == 200) _numbered = text.contains('"n":');
      return res.statusCode;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _deliver(Uint8List chunk) async {
    final n = ++_sent;
    for (var failures = 0; !_closed; ) {
      final status = await _post('envoi', chunk, n);
      if (status == 200) return true;
      // La partie n'existe plus, ou la place est prise : inutile d'insister.
      final refused = status != null && status > 400 && status < 500;
      if (!_numbered || refused || ++failures >= 5) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  @override
  void send(Uint8List data) {
    if (_closed) return;
    _outgoing.add(data);
    if (!_sending) unawaited(_flush());
  }

  Future<void> _flush() async {
    _sending = true;
    while (!_closed && _outgoing.isNotEmpty) {
      final chunk = _outgoing.takeBytes();
      if (!await _deliver(chunk)) {
        _finish();
        break;
      }
    }
    _sending = false;
  }

  Future<void> _receiveLoop() async {
    var failures = 0;
    while (!_closed) {
      try {
        final req = await _client.getUrl(_uri('recoit', _received));
        final res = await req.close().timeout(const Duration(seconds: 20));
        final bytes = await res.fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (b, chunk) => b..add(chunk),
        );
        if (res.statusCode != 200) {
          _finish();
          return;
        }
        failures = 0;
        _received =
            int.tryParse(res.headers.value('X-Jeu2-N') ?? '') ?? _received;
        final events = (res.headers.value('X-Jeu2') ?? '')
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final data = bytes.takeBytes();
        // Les octets d'abord : ils sont arrivés avant le départ de l'autre.
        if (data.isNotEmpty) onData?.call(data);
        for (final e in events) {
          onEvent?.call(e);
        }
        if (events.contains('parti')) {
          _finish();
          return;
        }
      } catch (_) {
        if (++failures >= 5) {
          _finish();
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  void _finish() {
    if (_closed) return;
    _closed = true;
    onDone?.call();
    _client.close(force: true);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    await _post('quitter', Uint8List(0));
    _finish();
  }
}

Future<_RelayLink?> _openLink(
  TvSourcesServer server,
  String code,
  String role,
) async {
  try {
    final ws = await WebSocket.connect(
      netplayRelaySocketUri(server, code, role).toString(),
    ).timeout(const Duration(seconds: 10));
    // Une partie PlayStation envoie 4 Mo d'un coup : sur une connexion lente,
    // la réponse au ping attend derrière, sans que l'ami soit parti.
    ws.pingInterval = const Duration(seconds: 30);
    return _SocketLink(ws);
  } catch (_) {
    // Pas de WebSocket (serveur web pas encore réglé) : requêtes ordinaires.
  }
  final link = _HttpLink(server, code, role);
  if (await link.hello()) return link;
  await link.close();
  return null;
}

/// Ce qui se ferme (un pont, ou un faux pont dans les tests).
abstract interface class NetplayClosable {
  Future<void> close();
}

/// Le pont entre le moteur de jeu à deux (sur cet appareil) et Ma TV.
class NetplayRelayBridge implements NetplayClosable {
  NetplayRelayBridge._(this.code, this.isHost);

  final String code;
  final bool isHost;
  _RelayLink? _link;
  Socket? _local;
  ServerSocket? _listener;
  final List<Uint8List> _pending = [];
  bool _closed = false;
  void Function()? _onClosed;

  /// Ma TV ne laisse pas passer la WebSocket : requêtes ordinaires, bien
  /// plus lentes (le jeu en ligne rame). Il faut régler le serveur web
  /// (install-ultra.sh update).
  bool get slow => _link is _HttpLink;

  /// Invité : le port où le moteur doit se connecter (127.0.0.1).
  int get localPort => _listener?.port ?? 0;

  /// Hôte : branche la partie [code] ; le pont se connectera au moteur, sur
  /// [enginePort], dès que l'ami arrive. Null si Ma TV ne répond pas.
  ///
  /// [onFriend] : l'ami est arrivé. [onClosed] : le pont est fermé (l'ami est
  /// parti, ou Ma TV a coupé).
  static Future<NetplayRelayBridge?> host(
    TvSourcesServer server,
    String code, {
    required int enginePort,
    void Function()? onFriend,
    void Function()? onClosed,
  }) async {
    final bridge = NetplayRelayBridge._(code, true);
    bridge._onClosed = onClosed;
    final link = await _openLink(server, code, 'h');
    if (link == null) return null;
    bridge._attach(link);
    link.onEvent = (event) {
      if (event == 'ami' && bridge._local == null) {
        onFriend?.call();
        unawaited(bridge._connectEngine(enginePort));
      } else if (event == 'parti') {
        unawaited(bridge.close());
      }
    };
    return bridge;
  }

  /// Invité : rejoint la partie [code] ; le moteur se connecte ensuite à
  /// 127.0.0.1:[localPort]. Null si Ma TV ne répond pas ou si le code est
  /// faux.
  static Future<NetplayRelayBridge?> join(
    TvSourcesServer server,
    String code,
  ) async {
    final bridge = NetplayRelayBridge._(code, false);
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    bridge._listener = listener;
    final link = await _openLink(server, code, 'i');
    if (link == null) {
      await listener.close();
      return null;
    }
    bridge._attach(link);
    link.onEvent = (event) {
      if (event == 'parti') unawaited(bridge.close());
    };
    listener.listen((socket) {
      if (bridge._local != null || bridge._closed) {
        socket.destroy();
        return;
      }
      bridge._plug(socket);
    });
    return bridge;
  }

  void _attach(_RelayLink link) {
    _link = link;
    link.onData = (data) {
      final local = _local;
      if (local != null) {
        local.add(data);
      } else {
        _pending.add(data);
      }
    };
    link.onDone = () => unawaited(close());
  }

  Future<void> _connectEngine(int port) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 5),
      );
      _plug(socket);
    } catch (_) {
      await close();
    }
  }

  void _plug(Socket socket) {
    if (_closed) {
      socket.destroy();
      return;
    }
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _local = socket;
    for (final data in _pending) {
      socket.add(data);
    }
    _pending.clear();
    socket.listen(
      (data) => _link?.send(data),
      onDone: () => unawaited(close()),
      onError: (_) => unawaited(close()),
      cancelOnError: true,
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _local?.destroy();
    _local = null;
    await _listener?.close();
    _listener = null;
    await _link?.close();
    _link = null;
    _onClosed?.call();
  }
}

/// À plusieurs par Ma TV, sans rien changer au serveur : un salon Ma TV ne
/// relie que deux appareils, alors l'hôte en ouvre un par invité, l'un après
/// l'autre. Dès qu'un ami arrive, le salon suivant s'ouvre (il apparaît dans
/// Jeux › Jouer en ligne, avec un nouveau code), tant qu'il reste de la place.
/// Chaque pont se branche sur le même port du moteur, qui accepte jusqu'à
/// trois invités.
class NetplayRelayHost {
  NetplayRelayHost({
    required this.openRoom,
    required this.openBridge,
    this.maxGuests = 3,
    this.onCode,
    this.retryDelay = const Duration(seconds: 5),
  });

  /// Crée un salon chez Ma TV ; null si Ma TV ne répond pas.
  final Future<NetplayRoom?> Function() openRoom;

  /// Branche le pont du salon [code].
  final Future<NetplayClosable?> Function(
    String code, {
    required void Function() onFriend,
    required void Function() onClosed,
  })
  openBridge;

  final int maxGuests;
  final Duration retryDelay;

  /// Le code à donner change (null : plus de place, ou Ma TV muette).
  final void Function(String? code)? onCode;

  final List<NetplayClosable> _bridges = [];
  String? _openCode;
  bool _opening = false;
  bool _again = false;
  bool _closed = false;
  int _guests = 0;

  /// Le premier salon s'est ouvert : la partie est lancée.
  bool _started = false;
  Timer? _retry;

  /// Le code du salon qui attend un ami, s'il y en a un.
  String? get code => _openCode;

  /// Au moins un pont passe par des requêtes ordinaires (lentes).
  bool get slow => _bridges.any((b) => b is NetplayRelayBridge && b.slow);

  /// Les amis branchés en ce moment.
  int get guests => _guests;

  /// Ouvre le premier salon. Faux si Ma TV ne répond pas.
  Future<bool> start() => _openNext();

  Future<bool> _openNext() async {
    if (_opening) {
      // Un ami est arrivé pendant qu'on ouvrait : on recommence après.
      _again = true;
      return false;
    }
    if (_closed || _openCode != null || _guests >= maxGuests) {
      return _openCode != null;
    }
    _opening = true;
    var opened = false;
    try {
      final room = await openRoom();
      if (room == null) return false;
      // Fermé entre-temps : le pont s'ouvre quand même, pour rendre aussitôt
      // le salon à Ma TV, qui le proposerait sinon encore trois minutes.
      var arrived = false;
      NetplayClosable? bridge;
      bridge = await openBridge(
        room.code,
        onFriend: () {
          arrived = true;
          _guests++;
          if (_openCode == room.code) _setCode(null);
          unawaited(_openNext());
        },
        onClosed: () {
          _bridges.remove(bridge);
          if (arrived) {
            _guests--;
          } else if (_openCode == room.code) {
            _setCode(null);
          }
          // Une place s'est libérée, ou Ma TV a coupé le salon : un autre, mais
          // pas tout de suite. Si c'était le dernier ami, la partie est finie
          // et l'écran de jeu ferme tout ([close]) avant.
          unawaited(
            Future<void>.delayed(retryDelay, () => _openNext()),
          );
        },
      );
      if (bridge == null || _closed) {
        await bridge?.close();
        return false;
      }
      _bridges.add(bridge);
      if (!arrived) _setCode(room.code);
      _started = opened = true;
      return true;
    } finally {
      _opening = false;
      if (_again) {
        _again = false;
        unawaited(_openNext());
      } else if (!opened && _started && !_closed) {
        // Ma TV redémarre, ou le Wi-Fi a sauté : sans nouvel essai, plus
        // personne ne pourrait rejoindre cette partie.
        _retry ??= Timer(retryDelay, () {
          _retry = null;
          unawaited(_openNext());
        });
      }
    }
  }

  void _setCode(String? code) {
    if (_openCode == code) return;
    _openCode = code;
    onCode?.call(code);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _setCode(null);
    final bridges = List.of(_bridges);
    _bridges.clear();
    for (final b in bridges) {
      await b.close();
    }
  }
}
