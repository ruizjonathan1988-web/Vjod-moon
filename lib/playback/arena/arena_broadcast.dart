import 'dart:async';
import 'dart:typed_data';

/// VJOD 5.89 : envoie les images d'un match à la chaîne Arena. Le jeu passe
/// d'abord : une image toutes les [idle] quand personne ne regarde, une
/// toutes les [watched] sinon, jamais deux à la fois. Un appareil qui ne sait
/// pas prendre d'image, ou un match fini, et tout s'arrête sans bruit.
class ArenaBroadcast {
  ArenaBroadcast({
    required this.capture,
    required this.send,
    required this.active,
    this.idle = const Duration(seconds: 4),
    this.watched = const Duration(milliseconds: 160),
  });

  final Future<Uint8List?> Function() capture;
  final Future<({int? watchers, bool stop})> Function(Uint8List jpeg) send;

  /// Faux : le jeu est en pause ou caché, on n'envoie rien.
  final bool Function() active;
  final Duration idle;
  final Duration watched;

  static const _maxFailures = 5;

  Timer? _timer;
  bool _stopped = false;
  int _failures = 0;
  int _unsent = 0;

  bool get running => !_stopped && _timer != null;

  void start() {
    if (_timer == null && !_stopped) _plan(Duration.zero);
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
  }

  void _plan(Duration wait) {
    if (_stopped) return;
    _timer = Timer(wait, () => unawaited(_once()));
  }

  Future<void> _once() async {
    if (!active()) return _plan(const Duration(seconds: 1));
    final began = DateTime.now();
    final jpeg = await capture();
    if (_stopped) return;
    if (jpeg == null || jpeg.isEmpty) {
      if (++_failures >= _maxFailures) return stop();
      return _plan(idle * _failures);
    }
    _failures = 0;
    final reply = await send(jpeg);
    if (_stopped) return;
    if (reply.stop) return stop();
    final watchers = reply.watchers;
    if (watchers == null) {
      // Ma TV ou le réseau se tait (redémarrage, Wi-Fi) : ça revient. On
      // réessaie tant que le match dure, de moins en moins souvent.
      if (_unsent < _maxFailures) _unsent++;
      return _plan(idle * _unsent);
    }
    _unsent = 0;
    final left = (watchers > 0 ? watched : idle) - DateTime.now().difference(began);
    // Au moins un petit répit : le jeu et la manette d'abord.
    _plan(left < const Duration(milliseconds: 40) ? const Duration(milliseconds: 40) : left);
  }
}
