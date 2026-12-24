import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../../data/services/vjod/arena/arena.dart';
import '../../../../playback/arena/arena_native.dart';
import '../../../screensaver/screensaver_controller.dart';
import '../../../navigation/destinations.dart';
import '../../../widgets/vjod/vjod_widgets.dart';
import 'arena_widgets.dart';

/// VJOD 5.89 : la chaîne Arena. Les matchs en cours, en images (sans le son
/// du jeu), avec les phrases de Pop. Quand un match finit, elle passe au
/// suivant ; ◀ et ▶ changent de match.
class ArenaChannelScreen extends StatefulWidget {
  const ArenaChannelScreen({super.key, this.initial, this.api});

  final ArenaMatchRef? initial;
  final ArenaApi? api;

  @override
  State<ArenaChannelScreen> createState() => _ArenaChannelScreenState();
}

class _ArenaChannelScreenState extends State<ArenaChannelScreen> {
  static const _native = ArenaNative();

  late final ArenaApi _api = widget.api ?? ArenaApi();
  final _pop = ArenaCommentary();
  late ArenaMatchRef? _ref = widget.initial;
  List<ArenaLive> _lives = const [];
  Uint8List? _image;
  int _n = 0;
  ArenaCup? _cup;
  String _bubble = '';
  String _message = '';
  bool _voice = false;
  bool _asked = false;
  Timer? _tick;
  Timer? _bubbleTimer;
  ScreensaverController? _screensaver;

  @override
  void initState() {
    super.initState();
    if (GetIt.instance.isRegistered<ScreensaverController>()) {
      _screensaver = GetIt.instance<ScreensaverController>()..setPlaybackActive(true);
    }
    unawaited(ArenaVoice.read().then((on) => _voice = on));
    unawaited(_images());
    unawaited(_follow());
    _tick = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_awake) unawaited(_follow());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _bubbleTimer?.cancel();
    _screensaver?.setPlaybackActive(false);
    _api.close();
    unawaited(_native.hush());
    _swap(null);
    super.dispose();
  }

  bool get _awake {
    final life = WidgetsBinding.instance.lifecycleState;
    return mounted && (life == null || life == AppLifecycleState.resumed);
  }

  /// Une image après l'autre : Ma TV garde la demande jusqu'à la suivante.
  Future<void> _images() async {
    while (mounted) {
      final ref = _ref;
      if (ref == null || !_awake) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      final clock = Stopwatch()..start();
      final got = await _api.nextFrame(ref, _n);
      if (!mounted) return;
      if (ref != _ref) continue;
      final frame = got.frame;
      if (got.over) {
        // Le mot de la fin de Pop, puis le match suivant s'il y en a un.
        await _follow();
        if (!mounted) return;
        if (ref == _ref) _tune(null);
        await _follow();
      } else if (frame != null) {
        setState(() {
          _n = frame.n;
          _swap(frame.bytes);
          _message = '';
        });
      } else if (clock.elapsed < const Duration(seconds: 1)) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  /// Change l'image. L'ancienne quitte la mémoire de l'appli : à plusieurs
  /// par seconde, elles en chassaient toutes les jaquettes.
  void _swap(Uint8List? next) {
    final old = _image;
    _image = next;
    if (old != null) unawaited(MemoryImage(old).evict());
  }

  void _tune(ArenaMatchRef? ref) => setState(() {
    _ref = ref;
    _n = 0;
    _swap(null);
    if (ref?.cup != _cup?.id) _cup = null;
  });

  /// Les matchs en direct, et ce que Pop vient de dire.
  Future<void> _follow() async {
    if (_asked) return;
    _asked = true;
    try {
      final home = await _api.home();
      if (!mounted) return;
      final lives = home.value?.lives ?? _lives;
      setState(() {
        _lives = lives;
        if (lives.isEmpty && _image == null) {
          _message = home.error.isNotEmpty ? home.error : 'Aucun match en direct pour l’instant.';
        }
      });
      if (_ref == null && lives.isNotEmpty) _tune(ArenaMatchRef(lives.first.cup, lives.first.match));
      final ref = _ref;
      if (ref == null) return;
      final cup = (await _api.cup(ref.cup)).value;
      if (!mounted || cup == null) return;
      final fresh = _pop.fresh(cup);
      setState(() => _cup = cup);
      if (fresh.isEmpty) return;
      _say(fresh.last.text);
      if (_voice) {
        for (final line in fresh) {
          unawaited(_native.speak(line.text));
        }
      }
    } finally {
      _asked = false;
    }
  }

  void _say(String text) {
    _bubbleTimer?.cancel();
    setState(() => _bubble = text);
    _bubbleTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _bubble = '');
    });
  }

  void _zap(int step) {
    if (_lives.length < 2) return;
    final i = _lives.indexWhere((l) => l.cup == _ref?.cup && l.match == _ref?.match);
    final next = _lives[(i + step) % _lives.length];
    _tune(ArenaMatchRef(next.cup, next.match));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.channelUp => 1,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.channelDown => -1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    _zap(step);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final s = arenaScale(context);
    final side = arenaSide(context, s);
    final match = _ref == null ? null : _cup?.match(_ref!.match);
    final image = _image;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 200) _zap(v < 0 ? 1 : -1);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (image != null)
                Image.memory(image, fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.medium)
              else
                Center(
                  child: Padding(
                    padding: EdgeInsets.all(side),
                    child: _message.isEmpty
                        ? const CircularProgressIndicator()
                        : PopBubble(text: _message, scale: s),
                  ),
                ),
              SafeArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(side - 8, 14 * s, side, 0),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Row(
                      children: [
                        BackButton(color: Colors.white, onPressed: () => context.popOrHome()),
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 5 * s),
                          decoration: BoxDecoration(color: vjodRed, borderRadius: BorderRadius.circular(6 * s)),
                          child: Text('ARENA', style: vjodDisplay(18 * s, color: Colors.white)),
                        ),
                        SizedBox(width: 12 * s),
                        if (match != null)
                          Flexible(
                            child: Container(
                              padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 5 * s),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(6 * s),
                              ),
                              child: Text(
                                '${match.a} contre ${match.b} · ${match.roundName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white, fontSize: 17 * s, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_bubble.isNotEmpty)
                SafeArea(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, 0, side, 20 * s),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: PopBubble(text: _bubble, scale: s),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
