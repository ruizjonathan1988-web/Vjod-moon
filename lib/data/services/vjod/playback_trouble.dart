// VJOD 5.91 : ce qui se passe mal pendant une lecture part tout seul vers la
// page Ma TV, sans bouton : l'image qui se bloque, les coupures à répétition,
// le démarrage trop long. Les trois lecteurs (chaînes, films IPTV, serveur)
// racontent ici ce qu'ils font ; cette classe décide ce qui mérite d'être
// signalé. Une lecture qui échoue tout de bon est déjà signalée par le
// lecteur lui-même ([MaTvReports.play]).
import 'dart:async';

import 'package:flutter/widgets.dart';

import 'ma_tv_reports.dart';

/// Ce qui joue, au moment du signalement.
typedef PlaybackNow = ({String player, Duration position});

enum _Phase { idle, waiting, playing }

class PlaybackTrouble {
  PlaybackTrouble({
    required this.where,
    required this.now,
    void Function(MaTvReport report, String key)? send,
    DateTime Function()? clock,
    bool Function()? inForeground,
  }) : _send = send ?? ((r, key) => MaTvReports.instance.report(r, key: key)),
       _clock = clock ?? DateTime.now,
       _inForeground = inForeground ?? _appVisible;

  /// `tv`, `iptv` ou `serveur`.
  final String where;
  final PlaybackNow Function() now;
  final void Function(MaTvReport, String) _send;
  final DateTime Function() _clock;
  final bool Function() _inForeground;

  /// L'image bloquée plus longtemps que ça est une coupure.
  static const freeze = Duration(seconds: 8);

  /// Après un saut dans le film, le lecteur a le droit de chercher plus longtemps.
  static const freezeAfterSeek = Duration(seconds: 20);

  /// Trois petites coupures en dix minutes : la lecture saccade.
  static const repeated = 3;
  static const repeatedWithin = Duration(minutes: 10);
  static const _blink = Duration(seconds: 1);

  /// L'image arrivée après ça : démarrage trop long.
  static const slowStart = Duration(seconds: 20);

  /// Fermé sans avoir vu l'image après au moins ça.
  static const gaveUp = Duration(seconds: 10);

  /// Au-delà, l'appareil dormait sans doute : la mesure ne veut rien dire.
  static const _asleep = Duration(minutes: 5);

  static const _seekStep = Duration(seconds: 5);

  _Phase _phase = _Phase.idle;
  String _key = '';
  String _title = '';
  String _channel = '';
  String _source = '';
  DateTime? _openedAt;
  DateTime? _stalledAt;
  bool _stallIsSeek = false;

  /// Le flux a lâché : seule une nouvelle image (ou la position qui avance)
  /// met fin à la coupure, pas un lecteur qui cesse de remplir sa réserve.
  bool _lost = false;
  bool _stallReported = false;
  DateTime? _seekAt;
  Duration? _lastPosition;
  Duration _resumed = Duration.zero;
  Timer? _timer;
  final List<DateTime> _cuts = [];

  static bool _appVisible() {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
  }

  /// Une lecture s'ouvre. Rouvrir la même (nouvel essai, autre source, autre
  /// moteur) ne remet pas le compteur à zéro : c'est l'attente de la personne
  /// qui compte.
  void open(String key, {String title = '', String channel = '', String source = ''}) {
    if (_phase != _Phase.idle && key == _key) return;
    close();
    _phase = _Phase.waiting;
    _key = key;
    _title = title;
    _channel = channel;
    _source = source;
    _openedAt = _clock();
  }

  /// L'image est là (la première, ou de retour après une coupure).
  void picture() {
    if (_phase == _Phase.playing) {
      _endStall();
      return;
    }
    if (_phase != _Phase.waiting) return;
    _phase = _Phase.playing;
    final waited = _clock().difference(_openedAt!);
    if (waited >= slowStart && waited < _asleep) {
      _report('slow', 'Démarrage trop long : image après ${waited.inSeconds} s');
    }
  }

  /// Le lecteur remplit sa réserve (ou a perdu le flux) ; false quand il repart.
  void buffering(bool on) {
    if (_phase != _Phase.playing) return;
    if (!on) {
      if (!_lost) _endStall();
      return;
    }
    if (_stalledAt != null) return;
    final t = _clock();
    final seek = _seekAt;
    _stalledAt = t;
    _stallReported = false;
    _resumed = Duration.zero;
    _stallIsSeek = seek != null && t.difference(seek) < const Duration(seconds: 3);
    _arm(_stallIsSeek ? freezeAfterSeek : freeze);
  }

  /// Le flux s'est arrêté en pleine lecture. Signalé si l'image ne revient pas.
  void interrupted() {
    if (_phase != _Phase.playing) return;
    buffering(true);
    _lost = true;
  }

  /// La personne a sauté ailleurs dans le film.
  void seeked() {
    _seekAt = _clock();
    if (_stalledAt == null || _stallIsSeek) return;
    _stallIsSeek = true;
    if (!_stallReported) _arm(freezeAfterSeek);
  }

  /// La position, à chaque nouvelle du moteur : un grand pas est un saut, de
  /// petits pas pendant une coupure disent que l'image est repartie.
  void position(Duration p) {
    final last = _lastPosition;
    _lastPosition = p;
    if (last == null || _phase != _Phase.playing) return;
    final step = p - last;
    if (step.abs() > _seekStep) {
      seeked();
    } else if (_stalledAt != null && step > Duration.zero) {
      _resumed += step;
      if (_resumed >= _blink) _endStall();
    }
  }

  /// Pause voulue, ou coupure sans intérêt : on oublie celle en cours.
  void pause() => _clearStall();

  /// La lecture a échoué et le lecteur l'a déjà signalé.
  void failed() {
    _clearStall();
    _phase = _Phase.idle;
  }

  /// La lecture se ferme.
  void close() {
    if (_phase == _Phase.waiting) {
      final waited = _clock().difference(_openedAt!);
      if (waited >= gaveUp && waited < _asleep) {
        _report('slow', 'Fermé avant l’image, après ${waited.inSeconds} s d’attente');
      }
    } else if (_lost && !_stallReported && _clock().difference(_stalledAt!) >= const Duration(seconds: 3)) {
      _report('cut', 'Lecture interrompue, puis fermée');
    }
    _clearStall();
    _phase = _Phase.idle;
    _cuts.clear();
    _seekAt = null;
    _lastPosition = null;
  }

  void _arm(Duration after) {
    _timer?.cancel();
    _timer = Timer(after, () {
      _timer = null;
      if (_stalledAt == null || _phase != _Phase.playing || !_inForeground()) return;
      _stallReported = true;
      _report('cut', _lost
          ? 'Lecture interrompue'
          : 'Image bloquée plus de ${after.inSeconds} s${_stallIsSeek ? ' après un saut' : ''}');
    });
  }

  void _endStall() {
    final since = _stalledAt;
    if (since == null) return;
    final t = _clock();
    final counts = !_stallIsSeek && t.difference(since) >= _blink && _inForeground();
    _clearStall();
    if (!counts) return;
    _cuts
      ..removeWhere((c) => t.difference(c) > repeatedWithin)
      ..add(t);
    if (_cuts.length < repeated) return;
    _cuts.clear();
    _report('cut', 'Coupures répétées : $repeated en moins de ${repeatedWithin.inMinutes} min');
  }

  void _clearStall() {
    _timer?.cancel();
    _timer = null;
    _stalledAt = null;
    _stallIsSeek = false;
    _lost = false;
  }

  void _report(String kind, String message) {
    final n = now();
    final at = _clock();
    // Le même souci sur le même titre : une fois par tranche de six heures.
    // Une télé garde VJOD ouvert des jours.
    final slot = at.millisecondsSinceEpoch ~/ const Duration(hours: 6).inMilliseconds;
    _send(
      MaTvReport(
        kind: kind,
        message: message,
        where: where,
        title: _title,
        channel: _channel,
        source: _source,
        player: n.player,
        position: n.position.inSeconds,
        at: at.millisecondsSinceEpoch ~/ 1000,
      ),
      '$kind|$where|$_key|${message.split(RegExp(r'\d')).first}|$slot',
    );
  }
}
