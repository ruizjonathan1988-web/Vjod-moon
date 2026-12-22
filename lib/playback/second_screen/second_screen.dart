import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/services/sport/match_stats.dart';
import '../../data/services/vjod/soundtrack.dart';
import '../../util/platform_detection.dart';
import '../phone_pad/phone_pad_server.dart' show PhonePadServer;
import 'second_screen_server.dart';
import 'second_screen_state.dart';

/// Le 2e écran de la télé, un seul pour toute l'appli : une fois le QR code
/// scanné, le téléphone suit d'un film à l'autre et d'une chaîne à l'autre.
/// Rien ne tourne tant qu'aucun téléphone n'est là.
class SecondScreen extends ChangeNotifier {
  SecondScreen({Future<String?> Function()? address, DateTime Function()? clock})
    : _address = address ?? PhonePadServer.lanAddress,
      _clock = clock ?? DateTime.now;

  static final SecondScreen instance = SecondScreen();

  /// La télé, une box ou un ordinateur ; un téléphone n'a pas besoin d'un
  /// autre écran, et un navigateur ne peut pas servir de page.
  static bool get offered => !kIsWeb && (PlatformDetection.isTV || PlatformDetection.isDesktop);

  static const _tick = Duration(seconds: 2);
  static const _statsEvery = Duration(seconds: 20);
  static const _detailsRetry = Duration(seconds: 30);

  final Future<String?> Function() _address;
  final DateTime Function() _clock;

  SecondScreenServer? _server;
  Object? _owner;
  SecondScreenSource? _source;
  Timer? _timer;

  String? _link;
  String? _error;
  int _phones = 0;

  /// Le lien du QR code, null tant qu'il n'est pas prêt.
  String? get link => _link;
  String? get error => _error;
  int get phones => _phones;

  String? _key;
  SecondScreenDetails _details = const SecondScreenDetails();
  bool _detailsDone = false;
  DateTime? _detailsAt;

  Soundtrack? _music;
  bool _musicDone = false;
  DateTime? _musicAt;

  String? _matchId;
  MatchStats? _stats;
  DateTime? _statsAt;

  String? _sent;

  /// Ouvre la page (sans effet si elle l'est déjà).
  Future<void> open({int port = secondScreenDefaultPort}) async {
    var server = _server;
    if (server == null) {
      server = SecondScreenServer(onPhones: _onPhones);
      _server = server;
      _error = null;
      _link = null;
      notifyListeners();
      if (!await server.start(port: port)) {
        await _fail(server, 'Impossible d’ouvrir le 2e écran sur cet appareil.');
        return;
      }
    }
    // Relue à chaque ouverture : la box a pu changer de réseau.
    final host = await _address();
    if (_server != server) return;
    if (host == null) {
      await _fail(server, 'Branche cet appareil au Wi-Fi ou au câble de la maison, puis réessaie.');
      return;
    }
    _link = server.link(host).toString();
    notifyListeners();
  }

  Future<void> _fail(SecondScreenServer server, String message) async {
    await server.stop();
    if (_server != server) return;
    _server = null;
    _link = null;
    _error = message;
    _onPhones(0);
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    _link = null;
    await server?.stop();
    _onPhones(0);
  }

  /// Le lecteur [owner] a la parole.
  void attach(Object owner, SecondScreenSource source) {
    _owner = owner;
    _source = source;
    _forget();
    if (_phones > 0) push();
  }

  /// Le lecteur se ferme ; sans effet si un autre a pris la suite.
  void detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _source = null;
    _forget();
    if (_phones > 0) push();
  }

  void _forget() {
    _key = null;
    _details = const SecondScreenDetails();
    _detailsDone = false;
    _detailsAt = null;
    _music = null;
    _musicDone = false;
    _musicAt = null;
    _matchId = null;
    _stats = null;
    _statsAt = null;
  }

  void _onPhones(int count) {
    _phones = count;
    _timer?.cancel();
    _timer = null;
    // Celui qui arrive n'a encore rien reçu.
    _sent = null;
    if (count > 0) {
      _timer = Timer.periodic(_tick, (_) => push());
      push();
    }
    notifyListeners();
  }

  /// Envoie ce qui a changé, et où en est la lecture.
  @visibleForTesting
  void push() {
    final source = _source;
    final now = source?.read();
    final clock = _clock();
    if (now?.key != _key) {
      _forget();
      _key = now?.key;
    }
    if (now != null) {
      _loadDetails(source!, clock);
      _loadMusic(source, clock);
    }
    _loadStats(source, now, clock);
    final page = jsonEncode(secondScreenPage(now, details: _details, music: _music, stats: _stats));
    final time = jsonEncode(secondScreenTime(now, clock));
    if (page != _sent) {
      _sent = page;
      _server?.send('{"s":$page,"t":$time}');
    } else {
      _server?.send('{"t":$time}');
    }
  }

  void _loadDetails(SecondScreenSource source, DateTime clock) {
    final load = source.details;
    final last = _detailsAt;
    if (load == null || _detailsDone || (last != null && clock.difference(last) < _detailsRetry)) return;
    _detailsAt = clock;
    final key = _key;
    unawaited(() async {
      try {
        final got = await load();
        if (key != _key || !identical(source, _source)) return;
        _details = got;
        _detailsDone = true;
        if (_phones > 0) push();
      } catch (_) {
        // Réessayé dans une demi-minute.
      }
    }());
  }

  /// À part de la distribution : l'une n'attend pas l'autre.
  void _loadMusic(SecondScreenSource source, DateTime clock) {
    final load = source.music;
    final last = _musicAt;
    if (load == null || _musicDone || (last != null && clock.difference(last) < _detailsRetry)) return;
    _musicAt = clock;
    final key = _key;
    unawaited(() async {
      try {
        final got = await load();
        if (key != _key || !identical(source, _source)) return;
        _music = got;
        _musicDone = true;
        if (_phones > 0) push();
      } catch (_) {
        // Réessayé dans une demi-minute.
      }
    }());
  }

  void _loadStats(SecondScreenSource? source, SecondScreenNow? now, DateTime clock) {
    final match = now?.match;
    // Score caché : on ne demande rien, et ce qu'on savait s'oublie.
    final id = match == null || match.hidden || match.state == 'pre' ? null : match.id;
    if (id != _matchId) {
      _matchId = id;
      _stats = null;
      _statsAt = null;
    }
    final load = source?.stats;
    final last = _statsAt;
    if (id == null || load == null || (last != null && clock.difference(last) < _statsEvery)) return;
    _statsAt = clock;
    unawaited(() async {
      try {
        final got = await load(id);
        if (got == null || id != _matchId || !identical(source, _source)) return;
        _stats = got;
        if (_phones > 0) push();
      } catch (_) {
        // Les dernières stats connues restent.
      }
    }());
  }
}
