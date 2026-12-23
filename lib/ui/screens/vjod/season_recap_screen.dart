// « Prêt pour la nouvelle saison » : le résumé des saisons déjà vues, un
// moment après l'autre, en images et lu par Pop (voix d'Android). Doigt :
// toucher à droite ou à gauche, appui long = pause. Télécommande : droite/OK,
// gauche, bas = pause, haut = la voix.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../playback/arena/arena_native.dart';
import '../../../util/vjod_season_recap.dart';
import '../../widgets/offline_aware_image.dart';

class SeasonRecapScreen extends StatefulWidget {
  const SeasonRecapScreen({
    super.key,
    required this.title,
    required this.recap,
    required this.imageOf,
    this.voice = const ArenaNative(),
  });

  /// Le nom de la série.
  final String title;
  final SeasonRecap recap;
  final String? Function(AggregatedItem episode) imageOf;
  final ArenaNative voice;

  @override
  State<SeasonRecapScreen> createState() => _SeasonRecapScreenState();
}

class _SeasonRecapScreenState extends State<SeasonRecapScreen> with SingleTickerProviderStateMixin {
  static const _voiceKey = 'vjod_season_recap_voice';

  late final AnimationController _clock = AnimationController(vsync: this)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && !_last) _go(1);
    });
  late final AppLifecycleListener _life;
  final _keys = FocusNode(debugLabel: 'resume-saison');
  final _button = FocusNode(debugLabel: 'resume-saison-fin');

  int _index = 0;
  bool _paused = false;
  bool _speaks = true;

  List<RecapMoment> get _moments => widget.recap.moments;
  int get _pages => _moments.length + 2;
  bool get _last => _index == _pages - 1;
  RecapMoment? get _moment => _index == 0 || _last ? null : _moments[_index - 1];

  @override
  void initState() {
    super.initState();
    // L'appli passe derrière : tout s'arrête, et reprend d'un appui.
    _life = AppLifecycleListener(onHide: () => _pause(true));
    unawaited(_begin());
  }

  Future<void> _begin() async {
    try {
      _speaks = (await SharedPreferences.getInstance()).getBool(_voiceKey) ?? true;
    } catch (_) {
      // Réglage illisible : la voix reste allumée.
    }
    if (mounted) _start();
  }

  @override
  void dispose() {
    unawaited(widget.voice.hush());
    _life.dispose();
    _clock.dispose();
    _keys.dispose();
    _button.dispose();
    super.dispose();
  }

  String get _arrival {
    final season = widget.recap.season;
    if (widget.recap.firstEpisode != null) return 'La saison $season t’attend.';
    final date = widget.recap.airDate?.toLocal();
    if (date == null) return 'La saison $season arrive bientôt.';
    return 'La saison $season arrive le ${DateFormat('d MMMM', 'fr').format(date)}.';
  }

  String get _spoken {
    if (_index == 0) return '${widget.title}. Avant la saison ${widget.recap.season}, voici ce qu’il s’est passé.';
    if (_last) return 'C’est parti ! $_arrival';
    return _moment!.text;
  }

  /// Fait taire la page d'avant, puis lit celle-ci.
  Future<void> _say() async {
    await widget.voice.hush();
    if (mounted && _speaks && !_paused) await widget.voice.speak(_spoken);
  }

  void _start() {
    setState(() => _paused = false);
    unawaited(_say());
    if (_last) {
      _clock.value = 1;
      // Le bouton de fin prend la main dès qu'il est à l'écran.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _last) _button.requestFocus();
      });
      return;
    }
    // La télécommande revient aux pages quand on quitte celle de fin.
    _keys.requestFocus();
    _clock
      ..duration = _moment?.length ?? seasonRecapCover
      ..forward(from: 0);
  }

  void _go(int step) {
    final next = _index + step;
    if (next < 0 || next >= _pages) return;
    _index = next;
    _start();
  }

  void _pause(bool on) {
    if (_last || on == _paused) {
      if (on) unawaited(widget.voice.hush());
      return;
    }
    if (!on) {
      // La voix ne sait pas reprendre au milieu : la page recommence.
      _start();
      return;
    }
    setState(() => _paused = true);
    _clock.stop();
    unawaited(widget.voice.hush());
  }

  void _toggleVoice() {
    setState(() => _speaks = !_speaks);
    unawaited(_say());
    unawaited(() async {
      try {
        await (await SharedPreferences.getInstance()).setBool(_voiceKey, _speaks);
      } catch (_) {}
    }());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowLeft) {
      _go(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp && ArenaNative.supported) {
      _toggleVoice();
      return KeyEventResult.handled;
    }
    // Sur la page de fin, le bouton prend les autres touches.
    if (_last) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.gameButtonA ||
        k == LogicalKeyboardKey.space) {
      _paused ? _pause(false) : _go(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.mediaPlayPause) {
      _pause(!_paused);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static TextStyle _style(double size, {FontWeight weight = FontWeight.w600, double alpha = 1}) => TextStyle(
        color: Colors.white.withValues(alpha: alpha),
        fontSize: size,
        fontWeight: weight,
        height: 1.35,
      );

  @override
  Widget build(BuildContext context) {
    // Les pages sans épisode empruntent l'image du premier et du dernier.
    final episode = (_moment ?? (_last ? _moments.last : _moments.first)).episode;
    final image = widget.imageOf(episode);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _keys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: LayoutBuilder(
          builder: (context, box) {
            final s = (math.min(box.maxWidth, box.maxHeight) / 540).clamp(0.75, 2.0).toDouble();
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                if (d.localPosition.dx < box.maxWidth / 3) {
                  _go(-1);
                } else {
                  _paused ? _pause(false) : _go(1);
                }
              },
              onLongPressStart: (_) => _pause(true),
              onLongPressEnd: (_) => _pause(false),
              child: Stack(
                children: [
                  if (image != null)
                    Positioned.fill(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 600),
                        child: SizedBox.expand(
                          key: ValueKey(image),
                          child: OfflineAwareImage(
                            imageUrl: image,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x80000000), Color(0x40000000), Color(0xF0000000)],
                          stops: [0, 0.3, 0.85],
                        ),
                      ),
                    ),
                  ),
                  SafeArea(
                    minimum: EdgeInsets.all(20 * s),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _bars(s),
                        SizedBox(height: 8 * s),
                        _top(s),
                        // Un long résumé en gros caractères défile au lieu de
                        // déborder.
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: SingleChildScrollView(
                              reverse: true,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: 820 * s),
                                child: _text(s),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _bars(double s) => Row(
        children: [
          for (var i = 0; i < _pages; i++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 2 * s),
                child: AnimatedBuilder(
                  animation: _clock,
                  builder: (_, _) => LinearProgressIndicator(
                    value: i < _index ? 1 : (i == _index ? _clock.value : 0),
                    minHeight: 3 * s,
                    borderRadius: BorderRadius.circular(2 * s),
                    backgroundColor: Colors.white.withValues(alpha: 0.25),
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _top(double s) => Row(
        children: [
          Expanded(
            child: Text(
              _paused ? 'En pause' : widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _style(16 * s, alpha: 0.85),
            ),
          ),
          // La télécommande a ses touches ; ces boutons sont pour le doigt.
          ExcludeFocus(
            child: Row(
              children: [
                if (ArenaNative.supported)
                  IconButton(
                    tooltip: _speaks ? 'Couper la voix de Pop' : 'Entendre la voix de Pop',
                    onPressed: _toggleVoice,
                    icon: Icon(_speaks ? Icons.volume_up : Icons.volume_off, color: Colors.white),
                  ),
                IconButton(
                  tooltip: 'Fermer',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _text(double s) {
    final moment = _moment;
    final season = widget.recap.season;
    final first = widget.recap.firstEpisode;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (moment != null) ...[
          Text(
            'Saison ${moment.season} · Épisode ${moment.number}',
            style: _style(17 * s, weight: FontWeight.w800, alpha: 0.8),
          ),
          SizedBox(height: 8 * s),
          Text(moment.text, style: _style(25 * s)),
        ] else if (_last) ...[
          Text('C’est parti !', style: _style(46 * s, weight: FontWeight.w900)),
          Text(_arrival, style: _style(24 * s, alpha: 0.9)),
          SizedBox(height: 18 * s),
          FilledButton(
            focusNode: _button,
            onPressed: () => Navigator.of(context).pop(first != null),
            child: Text(first == null ? 'Fermer' : 'Regarder l’épisode ${first.indexNumber}'),
          ),
        ] else ...[
          Text('Prêt pour la saison $season ?', style: _style(46 * s, weight: FontWeight.w900)),
          Text('Ce que tu as vu, en ${widget.recap.minutes} min', style: _style(24 * s, alpha: 0.9)),
        ],
      ],
    );
  }
}
