import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../data/services/vjod/tv_sources.dart';
import 'phone_pad_server.dart';

/// « Tout le monde joue » à distance : un ami joue depuis le navigateur de
/// son téléphone, par Ma TV (iptvchk/jouer.py dans checker).
///
/// VJOD ouvre un salon, s'y branche en WebSocket, puis :
/// - envoie l'image du jeu (JPEG) et le son (« A », fréquence, mono 16 bits),
///   en messages binaires, tant qu'un ami est là ;
/// - reçoit {"in": id}, {"from": id, "d": "…"}, {"out": id} et les passe au
///   serveur des manettes comme n'importe quel téléphone de la maison ;
/// - répond à un ami par {"to": id, "d": "…"}.

/// Un salon ouvert sur Ma TV.
class PhonePadRemoteRoom {
  const PhonePadRemoteRoom({
    required this.code,
    required this.friendKey,
    required this.boxKey,
    required this.link,
  });

  final String code;
  final String friendKey;
  final String boxKey;

  /// Le lien complet à envoyer à l'ami.
  final Uri link;

  /// Lit la réponse de Ma TV ; [server] donne l'adresse publique.
  static PhonePadRemoteRoom? fromJson(Object? json, TvSourcesServer server) {
    if (json is! Map) return null;
    final code = json['code']?.toString() ?? '';
    final cle = json['cle']?.toString() ?? '';
    final cleBox = json['cle_box']?.toString() ?? '';
    if (code.isEmpty || cle.isEmpty || cleBox.isEmpty) return null;
    return PhonePadRemoteRoom(
      code: code,
      friendKey: cle,
      boxKey: cleBox,
      link: phonePadRemoteLink(server, code, cle),
    );
  }
}

/// Le lien de l'ami : à la racine du site (adresse /jouer/ de nginx), pas
/// sous le dossier de Ma TV, pour une adresse courte et neutre.
Uri phonePadRemoteLink(TvSourcesServer server, String code, String key) {
  final base = Uri.parse(server.url);
  return Uri(
    scheme: base.scheme,
    host: base.host,
    port: base.hasPort ? base.port : null,
    path: '/jouer/',
    queryParameters: {'c': code, 'k': key},
  );
}

/// L'adresse de la WebSocket de VJOD pour [room].
Uri phonePadRemoteSocketUri(TvSourcesServer server, PhonePadRemoteRoom room) {
  final http = server.endpoint('/tv/api/jouer/ws', {
    'code': room.code,
    'b': room.boxKey,
  });
  return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws');
}

/// Ce que Ma TV dit à VJOD.
sealed class PhonePadRelayEvent {
  const PhonePadRelayEvent(this.friend);
  final int friend;
}

class PhonePadFriendIn extends PhonePadRelayEvent {
  const PhonePadFriendIn(super.friend);
}

class PhonePadFriendOut extends PhonePadRelayEvent {
  const PhonePadFriendOut(super.friend);
}

class PhonePadFriendSays extends PhonePadRelayEvent {
  const PhonePadFriendSays(super.friend, this.data);
  final String data;
}

PhonePadRelayEvent? decodePhonePadRelay(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (json is! Map) return null;
  final into = json['in'], out = json['out'], from = json['from'];
  if (into is int) return PhonePadFriendIn(into);
  if (out is int) return PhonePadFriendOut(out);
  if (from is int && json['d'] is String) {
    return PhonePadFriendSays(from, json['d'] as String);
  }
  return null;
}

String encodePhonePadRelayTo(int friend, String data) =>
    jsonEncode({'to': friend, 'd': data});

/// Cadence qui s'adapte : si l'appareil a mis [costMs] à préparer une image,
/// combien de tours (de 40 ms) sauter avant la suivante, pour ne jamais
/// ralentir le jeu. 0 tant que ça va vite ; au plus 4 (5 images/s).
int phonePadRemoteSkip(int costMs) {
  if (costMs <= 30) return 0;
  return (costMs ~/ 30).clamp(1, 4);
}

/// Le lien vivant avec Ma TV pour une partie à distance.
class PhonePadRemote {
  PhonePadRemote._(
    this.room,
    this._ws,
    this._pads,
    this._grab,
    this._grabAudio,
    this.onClosed,
  ) {
    _ws.listen(
      (message) {
        if (message is String) _onText(message);
      },
      onDone: _closed,
      onError: (_) => _closed(),
      cancelOnError: true,
    );
  }

  final PhonePadRemoteRoom room;
  final WebSocket _ws;
  final PhonePadServer _pads;
  final Future<Uint8List?> Function() _grab;
  final Future<Uint8List?> Function()? _grabAudio;
  final void Function()? onClosed;

  /// Ami de Ma TV → téléphone pour le serveur des manettes.
  final Map<int, int> _clients = {};
  Timer? _frames;
  bool _sending = false;
  int _skip = 0;
  bool _done = false;

  /// Nombre d'amis branchés.
  int get friends => _clients.length;

  /// Images par seconde envoyées aux amis.
  static const fps = 25;

  /// Ouvre un salon sur [server] et s'y branche ; null si Ma TV ne répond
  /// pas (trop ancienne, ou adresse /jouer/ absente).
  static Future<PhonePadRemote?> open({
    required TvSourcesServer server,
    required PhonePadServer pads,
    required Future<Uint8List?> Function() grabFrame,
    Future<Uint8List?> Function()? grabAudio,
    String title = '',
    void Function()? onClosed,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    PhonePadRemoteRoom? room;
    try {
      final req = await client.postUrl(server.endpoint('/tv/api/jouer/salons'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({'titre': title})));
      final res = await req.close().timeout(const Duration(seconds: 12));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        room = PhonePadRemoteRoom.fromJson(jsonDecode(text), server);
      }
    } catch (_) {
      room = null;
    } finally {
      client.close(force: true);
    }
    if (room == null) return null;
    try {
      final ws = await WebSocket.connect(
        phonePadRemoteSocketUri(server, room).toString(),
      ).timeout(const Duration(seconds: 10));
      ws.pingInterval = const Duration(seconds: 20);
      return PhonePadRemote._(room, ws, pads, grabFrame, grabAudio, onClosed);
    } catch (_) {
      return null;
    }
  }

  void _onText(String raw) {
    final event = decodePhonePadRelay(raw);
    switch (event) {
      case PhonePadFriendIn(:final friend):
        if (_clients.containsKey(friend)) return;
        final client = _pads.joinClient((text) {
          if (_ws.readyState == WebSocket.open) {
            _ws.add(encodePhonePadRelayTo(friend, text));
          }
        });
        if (client != null) _clients[friend] = client;
        _updateFrames();
      case PhonePadFriendOut(:final friend):
        final client = _clients.remove(friend);
        if (client != null) _pads.leaveClient(client);
        _updateFrames();
      case PhonePadFriendSays(:final friend, :final data):
        final client = _clients[friend];
        if (client != null) _pads.messageFrom(client, data);
      case null:
        return;
    }
  }

  // L'image ne part que si un ami regarde.
  void _updateFrames() {
    if (_clients.isEmpty) {
      _frames?.cancel();
      _frames = null;
    } else {
      _frames ??= Timer.periodic(
        const Duration(milliseconds: 1000 ~/ fps),
        (_) => unawaited(_sendFrame()),
      );
    }
  }

  Future<void> _sendFrame() async {
    if (_sending || _done) return;
    if (_skip > 0) {
      _skip--;
      return;
    }
    _sending = true;
    final watch = Stopwatch()..start();
    try {
      // Le son d'abord (il commence par 'A'), puis l'image (JPEG).
      final audio = await _grabAudio?.call();
      if (audio != null && !_done && _ws.readyState == WebSocket.open) {
        _ws.add(audio);
      }
      final jpeg = await _grab();
      if (jpeg != null && !_done && _ws.readyState == WebSocket.open) {
        _ws.add(jpeg);
      }
    } catch (_) {
    } finally {
      _sending = false;
      _skip = phonePadRemoteSkip(watch.elapsedMilliseconds);
    }
  }

  void _closed() {
    if (_done) return;
    _done = true;
    _frames?.cancel();
    for (final client in _clients.values) {
      _pads.leaveClient(client);
    }
    _clients.clear();
    onClosed?.call();
  }

  /// Ferme la partie à distance : les amis reçoivent « terminé ».
  Future<void> close() async {
    _closed();
    try {
      await _ws.close(1000);
    } catch (_) {}
  }
}
