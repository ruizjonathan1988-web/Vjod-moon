// « Ton année VJOD » : le récap de l'année en histoires animées, une page
// après l'autre (doigt : toucher à droite/à gauche, appui long = pause ;
// télécommande : droite/OK, gauche), en musique : le générique de ta série
// ou de ton film n°1, sinon la musique VJOD maison. Pour tout le monde :
// l'historique de chacun ; les admins ont en plus toute la maison
// (Playback Reporting).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../auth/repositories/user_repository.dart';
import '../../../data/services/theme_audio_player.dart';
import '../../../data/services/theme_music_service.dart';
import '../../../data/services/vjod/vjod_year.dart';
import '../../../data/services/vjod/vjod_year_music.dart';
import '../../../data/services/vjod/watch_month.dart';

class VjodYearScreen extends StatefulWidget {
  /// Lectures déjà connues (tests) : sinon, demandées à Jellyfin.
  final List<YearPlay>? plays;

  /// Profil raconté d'abord (tests) : sinon, celui connecté.
  final String? me;

  const VjodYearScreen({super.key, this.plays, this.me});

  @override
  State<VjodYearScreen> createState() => _VjodYearScreenState();
}

/// Une page : ses couleurs et son contenu, animé par [a] (0 → 1 à l'entrée).
class _Page {
  final List<Color> colors;
  final Widget Function(Animation<double> a, double s) build;

  /// Série ou film dont l'image passe en fond.
  final String? art;

  /// Page à choix (le quiz) : elle attend la réponse avant de défiler.
  final bool quiz;

  /// Pluie de confettis à l'arrivée.
  final bool confetti;
  const _Page(this.colors, this.build, {this.art, this.quiz = false, this.confetti = false});
}

class _VjodYearScreenState extends State<VjodYearScreen> with TickerProviderStateMixin {
  static const _pageTime = Duration(seconds: 7);

  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  late final AnimationController _clock = AnimationController(vsync: this, duration: _pageTime)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _go(1);
    });
  late final AnimationController _bg = AnimationController(vsync: this, duration: const Duration(seconds: 24))..repeat();

  late final _year = widget.plays?.firstOrNull?.at.year ?? VjodYear.yearFor(DateTime.now());
  List<YearPlay>? _plays;
  List<String> _people = const [];
  VjodYear? _data;
  List<_Page> _pages = const [];
  int _index = 0;
  bool _paused = false;
  bool _busy = true;
  final _keys = FocusNode(debugLabel: 'ton-annee');
  late final AnimationController _boom = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));

  // Le serveur, pour les images et la musique (vide en test).
  String _base = '';
  String _token = '';
  String _tokenParam = 'ApiKey';
  String _userId = '';

  /// Élément vu → élément aux belles images (la série d'un épisode).
  Map<String, String> _art = const {};

  // Le quiz « Devine ta série n°1 ».
  List<String> _quizChoices = const [];
  String _quizAnswer = '';
  String? _quizPick;

  // La musique.
  ThemeAudioPlayer? _player;
  Timer? _fade;
  int _musicGen = 0;
  bool _muted = false;
  String _musicLabel = '';
  String? _musicWho = '\u0000';
  AppLifecycleListener? _life;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // L'appli passe derrière : la musique s'arrête.
    _life = AppLifecycleListener(onHide: _stopMusic);
  }

  @override
  void dispose() {
    _enter.dispose();
    _clock.dispose();
    _bg.dispose();
    _boom.dispose();
    _keys.dispose();
    _life?.dispose();
    _stopMusic();
    super.dispose();
  }

  Future<void> _load() async {
    final given = widget.plays;
    if (given != null) {
      final people = VjodYear.peopleOf(given);
      setState(() {
        _busy = false;
        _plays = given;
        _people = people;
      });
      _tell(people.contains(widget.me) ? widget.me : null);
      return;
    }
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<MediaServerClient>()) {
      setState(() {
        _busy = false;
        _error = 'Pas de serveur Jellyfin sur cet appareil.';
      });
      return;
    }
    final c = getIt<MediaServerClient>();
    _base = c.baseUrl;
    _token = c.accessToken ?? '';
    _tokenParam = c.serverType.tokenQueryParam;
    _userId = c.userId ?? '';
    final user = getIt.isRegistered<UserRepository>() ? getIt<UserRepository>().currentUser : null;
    final me = user?.name ?? '';
    // Les admins voient toute la maison (Playback Reporting) ; les autres, ou
    // sans ce module, leur propre historique.
    List<YearPlay>? plays;
    var e = '';
    if (user?.isAdministrator ?? false) {
      (plays, e) = await VjodYear.load(baseUrl: _base, token: _token, year: _year);
    }
    if ((plays == null || plays.isEmpty) && _userId.isNotEmpty) {
      final (mine, e2) =
          await VjodYear.loadMine(baseUrl: _base, token: _token, userId: _userId, who: me, year: _year);
      if (mine != null && (plays == null || mine.isNotEmpty)) {
        plays = mine;
        e = '';
      } else if (e2.isNotEmpty) {
        // L'historique du profil a échoué aussi : c'est sa raison qui compte
        // (sinon un admin lit « réservé aux administrateurs »).
        e = e2;
      }
    }
    if (!mounted) return;
    final people = plays == null ? const <String>[] : VjodYear.peopleOf(plays);
    setState(() {
      _busy = false;
      _error = e;
      _plays = plays;
      _people = people;
    });
    if (plays != null) _tell(people.contains(me) ? me : null);
  }

  /// Raconte l'année de [who] (null = toute la maison), depuis le début.
  void _tell(String? who) {
    final d = VjodYear.of(_plays!, year: _year, who: who);
    final quiz = d.topSeries.length >= 2 ? d.topSeries : (d.topFilms.length >= 2 ? d.topFilms : const <(String, double)>[]);
    setState(() {
      _data = d;
      _quizAnswer = quiz.isEmpty ? '' : quiz.first.$1;
      // Le n°1 et deux autres, rangés par ordre alphabétique pour ne rien trahir.
      _quizChoices = [for (final q in quiz.take(3)) q.$1]..sort();
      _quizPick = null;
      _pages = _buildPages(d);
      _index = 0;
      _paused = false;
    });
    _start();
    unawaited(_prepareMedia(d));
  }

  // ---- Images et musique ----

  Future<void> _prepareMedia(VjodYear y) async {
    if (_base.isEmpty) return;
    final art = await VjodYear.artIds(baseUrl: _base, token: _token, userId: _userId, ids: y.itemIds.values);
    if (!mounted || _data != y) return;
    setState(() => _art = {..._art, ...art});
    // « Revoir » garde la musique en cours ; une autre personne a la sienne.
    if (_musicWho == y.who && _player != null) return;
    _musicWho = y.who;
    await _startMusic(y);
  }

  String? _artUrl(String? title, {bool poster = false}) {
    if (_base.isEmpty || title == null) return null;
    final id = _data?.itemIds[title];
    if (id == null || id.isEmpty) return null;
    final art = _art[id] ?? id;
    final kind = poster ? 'Primary?maxHeight=420' : 'Backdrop?maxWidth=1280';
    return '$_base/Items/$art/Images/$kind&quality=85&$_tokenParam=${Uri.encodeQueryComponent(_token)}';
  }

  Future<void> _startMusic(VjodYear y) async {
    final gen = ++_musicGen;
    _stopMusic(keepGen: true);
    // La musique des fiches se tait pendant le récap.
    try {
      if (GetIt.instance.isRegistered<ThemeMusicService>()) {
        GetIt.instance<ThemeMusicService>().forceStop(suppressionDuration: const Duration(seconds: 2));
      }
    } catch (_) {}
    final order = [for (final t in [...y.topSeries, ...y.topFilms]) (t.$1, y.itemIds[t.$1] ?? '')];
    String url;
    String label;
    final song = await VjodYear.themeSong(baseUrl: _base, token: _token, userId: _userId, ids: order);
    if (song != null) {
      url = '$_base/Audio/${song.$2}/stream?static=true&audioCodec=mp3&audioBitrate=192000&'
          '$_tokenParam=${Uri.encodeQueryComponent(_token)}';
      label = 'Générique : ${song.$1}';
    } else {
      try {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/vjod_annee.wav');
        if (!await f.exists()) await f.writeAsBytes(await compute((_) => VjodYearMusic.wav(), null));
        url = f.path;
        label = 'Musique VJOD';
      } catch (_) {
        return;
      }
    }
    if (!mounted || gen != _musicGen) return;
    try {
      final player = ThemeAudioPlayer.create();
      _player = player;
      await player.setVolume(0);
      await player.open(url);
      await player.setLoop();
      if (!mounted || gen != _musicGen) {
        await player.dispose();
        return;
      }
      setState(() => _musicLabel = label);
      _fadeTo(_muted ? 0 : 70);
    } catch (_) {}
  }

  void _fadeTo(double target) {
    _fade?.cancel();
    final player = _player;
    if (player == null) return;
    final from = player.currentVolume;
    var step = 0;
    _fade = Timer.periodic(const Duration(milliseconds: 80), (t) {
      step++;
      unawaited(player.setVolume((from + (target - from) * step / 20).clamp(0, 100)));
      if (step >= 20) t.cancel();
    });
  }

  void _stopMusic({bool keepGen = false}) {
    if (!keepGen) _musicGen++;
    _fade?.cancel();
    final p = _player;
    _player = null;
    if (p == null) return;
    unawaited(() async {
      try {
        await p.setVolume(0);
        await p.pause();
        await p.dispose();
      } catch (_) {}
    }());
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _fadeTo(_muted ? 0 : 70);
  }

  bool get _waitingQuiz => _pages.isNotEmpty && _pages[_index].quiz && _quizPick == null;

  void _answer(String choice) {
    if (_quizPick != null) return;
    setState(() => _quizPick = choice);
    if (choice == _quizAnswer) _boom.forward(from: 0);
    _keys.requestFocus();
    _clock.forward(from: 0.4);
  }

  void _start() {
    _enter.forward(from: 0);
    if (_pages[_index].confetti) _boom.forward(from: 0);
    if (_index >= _pages.length - 1) {
      _clock.value = 1;
    } else if (_waitingQuiz) {
      // Le quiz attend la réponse : ses boutons prennent la main.
      _clock.value = 0;
      _clock.stop();
    } else {
      _clock.forward(from: 0);
      // En quittant la carte de fin, la télécommande revient aux pages.
      _keys.requestFocus();
    }
  }

  void _go(int step) {
    final next = _index + step;
    if (next < 0 || next >= _pages.length) return;
    if (step > 0 && _waitingQuiz) return;
    setState(() {
      _index = next;
      _paused = false;
    });
    _start();
  }

  void _pause(bool on) {
    if (_index >= _pages.length - 1 || _waitingQuiz) return;
    setState(() => _paused = on);
    if (on) {
      _clock.stop();
    } else {
      _clock.forward();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || _pages.isEmpty) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final last = _index >= _pages.length - 1;
    if (k == LogicalKeyboardKey.arrowLeft) {
      _go(-1);
      return KeyEventResult.handled;
    }
    if (last || _waitingQuiz) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.space) {
      _go(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.arrowDown) {
      _pause(!_paused);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---- Petits morceaux animés ----

  /// Monte et apparaît entre [from] et [to] (fractions de l'entrée).
  static Widget _rise(Animation<double> a, double from, double to, Widget child, {double dy = 0.35}) {
    final c = CurvedAnimation(parent: a, curve: Interval(from, to, curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: c,
      child: SlideTransition(position: Tween(begin: Offset(0, dy), end: Offset.zero).animate(c), child: child),
    );
  }

  /// Grossit d'un coup, avec un petit rebond.
  static Widget _pop(Animation<double> a, double from, double to, Widget child) {
    final c = CurvedAnimation(parent: a, curve: Interval(from, to, curve: Curves.elasticOut));
    final f = CurvedAnimation(parent: a, curve: Interval(from, math.min(1, from + 0.15)));
    return FadeTransition(opacity: f, child: ScaleTransition(scale: c, child: child));
  }

  /// Un nombre qui défile jusqu'à [value].
  static Widget _count(Animation<double> a, double value, String Function(double) show, TextStyle style) {
    final c = CurvedAnimation(parent: a, curve: const Interval(0.15, 0.75, curve: Curves.easeOutExpo));
    return AnimatedBuilder(
      animation: c,
      builder: (_, _) => Text(show(value * c.value), style: style, textAlign: TextAlign.center),
    );
  }

  static TextStyle _t(double s, double size, {FontWeight w = FontWeight.w700, double alpha = 1, double h = 1.15}) =>
      TextStyle(
        color: Colors.white.withValues(alpha: alpha),
        fontSize: size * s,
        fontWeight: w,
        height: h,
        letterSpacing: size >= 40 ? -1.5 : 0,
      );

  static String _hoursBig(double h) => h >= 10 ? '${h.round()} h' : WatchMonth.hours(h);

  /// Liste classée qui arrive ligne par ligne.
  static Widget _ranking(Animation<double> a, double s, List<(String, double)> rows, {String? highlight}) {
    final max = rows.isEmpty || rows.first.$2 <= 0 ? 1.0 : rows.first.$2;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++)
          _rise(
            a,
            0.2 + i * 0.1,
            0.55 + i * 0.1,
            Padding(
              padding: EdgeInsets.symmetric(vertical: 6 * s),
              child: Row(
                children: [
                  SizedBox(
                    width: 34 * s,
                    child: Text('${i + 1}', style: _t(s, 22, w: FontWeight.w900, alpha: i == 0 ? 1 : 0.6)),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rows[i].$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _t(
                            s,
                            i == 0 ? 20 : 16,
                            w: rows[i].$1 == highlight || i == 0 ? FontWeight.w900 : FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 4 * s),
                        _bar(a, 0.35 + i * 0.1, rows[i].$2 / max, s, bright: rows[i].$1 == highlight || i == 0),
                      ],
                    ),
                  ),
                  SizedBox(width: 12 * s),
                  Text(WatchMonth.hours(rows[i].$2), style: _t(s, 14, alpha: 0.8)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  static Widget _bar(Animation<double> a, double from, double value, double s, {bool bright = false}) {
    final c = CurvedAnimation(parent: a, curve: Interval(from.clamp(0, 0.9), 1, curve: Curves.easeOutCubic));
    return AnimatedBuilder(
      animation: c,
      builder: (_, _) => ClipRRect(
        borderRadius: BorderRadius.circular(4 * s),
        child: LinearProgressIndicator(
          value: value.clamp(0, 1) * c.value,
          minHeight: 6 * s,
          backgroundColor: Colors.white.withValues(alpha: 0.12),
          color: Colors.white.withValues(alpha: bright ? 0.95 : 0.55),
        ),
      ),
    );
  }

  // ---- Les pages ----

  List<_Page> _buildPages(VjodYear y) {
    final home = y.who == null;
    String w(String tu, String vous) => home ? vous : tu;
    final pages = <_Page>[];

    pages.add(_Page(const [Color(0xFF1B0A3C), Color(0xFF6A1B9A), Color(0xFFE91E63)], (a, s) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _rise(a, 0, 0.3, Text(home ? 'L’année de la maison' : 'Ton année', style: _t(s, 22, alpha: 0.85))),
          SizedBox(height: 8 * s),
          _pop(a, 0.1, 0.7, Text('VJOD', style: _t(s, 84, w: FontWeight.w900, h: 1))),
          _pop(a, 0.3, 0.9, Text('${y.year}', style: _t(s, 64, w: FontWeight.w900, alpha: 0.9, h: 1))),
          SizedBox(height: 24 * s),
          if (!home) _rise(a, 0.55, 0.85, Text(y.who!, style: _t(s, 24, w: FontWeight.w800))),
          SizedBox(height: 18 * s),
          _rise(a, 0.7, 1, Text('Appuie pour avancer', style: _t(s, 13, alpha: 0.6))),
        ],
      );
    }, art: y.topSeries.firstOrNull?.$1 ?? y.topFilms.firstOrNull?.$1));

    if (y.isEmpty) {
      pages.add(_Page(const [Color(0xFF263238), Color(0xFF37474F), Color(0xFF546E7A)], (a, s) {
        return _rise(
          a,
          0,
          0.5,
          Text('Rien de regardé cette année… pour l’instant !',
              textAlign: TextAlign.center, style: _t(s, 28, w: FontWeight.w800)),
        );
      }));
    } else {
      if (y.first != null) {
        pages.add(_Page(const [Color(0xFF0D47A1), Color(0xFF1565C0), Color(0xFF00ACC1)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _rise(a, 0, 0.35, Text('${y.year} a commencé avec', style: _t(s, 22, alpha: 0.85))),
            SizedBox(height: 20 * s),
            _pop(a, 0.25, 0.9, Text(y.first!, textAlign: TextAlign.center, style: _t(s, 44, w: FontWeight.w900))),
          ]);
        }, art: y.first));
      }

      pages.add(_Page(const [Color(0xFFB71C1C), Color(0xFFE65100), Color(0xFFFFB300)], (a, s) {
        return Column(mainAxisSize: MainAxisSize.min, children: [
          _rise(a, 0, 0.3, Text(w('Cette année, tu as regardé', 'Cette année, la maison a regardé'), textAlign: TextAlign.center, style: _t(s, 22, alpha: 0.9))),
          SizedBox(height: 12 * s),
          _count(a, y.totalHours, _hoursBig, _t(s, 92, w: FontWeight.w900, h: 1)),
          SizedBox(height: 12 * s),
          _rise(a, 0.6, 0.85, Text(VjodYear.compare(y.totalHours), textAlign: TextAlign.center, style: _t(s, 20, w: FontWeight.w600))),
          SizedBox(height: 28 * s),
          _rise(
            a,
            0.75,
            1,
            Row(mainAxisSize: MainAxisSize.min, children: [
              _stat(s, '${y.films}', y.films > 1 ? 'films' : 'film'),
              SizedBox(width: 36 * s),
              _stat(s, '${y.episodes}', y.episodes > 1 ? 'épisodes' : 'épisode'),
            ]),
          ),
        ]);
      }));

      pages.add(_Page(const [Color(0xFF004D40), Color(0xFF00897B), Color(0xFF76FF03)], (a, s) {
        final total = DateTime(y.year + 1).difference(DateTime(y.year)).inDays;
        final ring = CurvedAnimation(parent: a, curve: const Interval(0.1, 0.8, curve: Curves.easeOutCubic));
        return Column(mainAxisSize: MainAxisSize.min, children: [
          _rise(a, 0, 0.3, Text('VJOD s’est allumé', style: _t(s, 22, alpha: 0.9))),
          SizedBox(height: 20 * s),
          SizedBox(
            width: 200 * s,
            height: 200 * s,
            child: AnimatedBuilder(
              animation: ring,
              builder: (_, _) => Stack(alignment: Alignment.center, children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: y.activeDays / total * ring.value,
                    strokeWidth: 14 * s,
                    strokeCap: StrokeCap.round,
                    backgroundColor: Colors.white.withValues(alpha: 0.15),
                    color: Colors.white,
                  ),
                ),
                Text('${(y.activeDays * ring.value).round()}', style: _t(s, 64, w: FontWeight.w900)),
              ]),
            ),
          ),
          SizedBox(height: 20 * s),
          _rise(a, 0.6, 0.9, Text('jours sur $total', style: _t(s, 24, w: FontWeight.w800))),
          SizedBox(height: 8 * s),
          _rise(
            a,
            0.75,
            1,
            Text(
              y.activeDays * 2 >= total ? 'Un jour sur deux, au moins. Fidèle !' : 'Toujours là pour les bonnes soirées.',
              style: _t(s, 16, alpha: 0.8),
            ),
          ),
        ]);
      }));

      if (_quizChoices.length >= 2) {
        final films = y.topSeries.length < 2;
        pages.add(_Page(const [Color(0xFF0A0A23), Color(0xFF3949AB), Color(0xFFFFC400)], (a, s) => _quiz(a, s, home, films),
            quiz: true));
      }

      if (y.topSeries.isNotEmpty) {
        final top = y.topSeries.first;
        pages.add(_Page(const [Color(0xFF311B92), Color(0xFF512DA8), Color(0xFF00E5FF)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _rise(a, 0, 0.3, Text(w('Ta série de l’année', 'La série de l’année'), style: _t(s, 22, alpha: 0.9))),
            SizedBox(height: 20 * s),
            _pop(a, 0.2, 0.85, Text(top.$1, textAlign: TextAlign.center, style: _t(s, 52, w: FontWeight.w900))),
            SizedBox(height: 16 * s),
            _rise(a, 0.6, 0.9, Text('${WatchMonth.hours(top.$2)} avec elle', style: _t(s, 22, w: FontWeight.w700))),
          ]);
        }, art: y.topSeries.firstOrNull?.$1, confetti: true));
      }

      if (y.binge != null) {
        final (serie, n, day) = y.binge!;
        pages.add(_Page(const [Color(0xFF880E4F), Color(0xFFC2185B), Color(0xFFFF6E40)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _rise(a, 0, 0.3, Text(w('Ton marathon', 'Le marathon de l’année'), style: _t(s, 22, alpha: 0.9))),
            SizedBox(height: 8 * s),
            _count(a, n.toDouble(), (v) => '${v.round()}', _t(s, 110, w: FontWeight.w900, h: 1)),
            _rise(a, 0.45, 0.75, Text('épisodes de $serie', textAlign: TextAlign.center, style: _t(s, 26, w: FontWeight.w800))),
            SizedBox(height: 10 * s),
            _rise(a, 0.65, 0.95, Text('le ${VjodYear.day(day)}, d’une traite', style: _t(s, 18, alpha: 0.85))),
          ]);
        }, art: y.binge?.$1));
      }

      if (y.topSeries.length > 1) {
        pages.add(_Page(const [Color(0xFF1A237E), Color(0xFF283593), Color(0xFF7C4DFF)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _rise(a, 0, 0.3, Text(w('Tes séries', 'Les séries de la maison'), style: _t(s, 30, w: FontWeight.w900))),
            SizedBox(height: 16 * s),
            _ranking(a, s, y.topSeries),
          ]);
        }, art: y.topSeries.length > 1 ? y.topSeries[1].$1 : null));
      }

      if (y.topFilms.isNotEmpty) {
        pages.add(_Page(const [Color(0xFF3E2723), Color(0xFFBF360C), Color(0xFFFFD54F)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _rise(a, 0, 0.3, Text(w('Tes films', 'Les films de la maison'), style: _t(s, 30, w: FontWeight.w900))),
            SizedBox(height: 16 * s),
            _ranking(a, s, y.topFilms),
          ]);
        }, art: y.topFilms.firstOrNull?.$1));
      }

      if (y.bestMonth >= 0) {
        pages.add(_Page(const [Color(0xFF01579B), Color(0xFF0277BD), Color(0xFF64FFDA)], (a, s) {
          final max = y.months.reduce(math.max);
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _rise(a, 0, 0.3, Text(w('Ton mois', 'Le mois de la maison'), style: _t(s, 22, alpha: 0.9))),
            _pop(a, 0.15, 0.7, Text(VjodYear.monthNames[y.bestMonth], style: _t(s, 56, w: FontWeight.w900))),
            SizedBox(height: 20 * s),
            SizedBox(
              height: 150 * s,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (var m = 0; m < 12; m++)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 3 * s),
                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        AnimatedBuilder(
                          animation: a,
                          builder: (_, _) {
                            final t = Curves.easeOutBack.transform(((a.value - 0.25 - m * 0.03) / 0.45).clamp(0.0, 1.0));
                            return Container(
                              height: math.max(4 * s, 120 * s * (max <= 0 ? 0 : y.months[m] / max) * t),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: m == y.bestMonth ? 1 : 0.35),
                                borderRadius: BorderRadius.circular(5 * s),
                              ),
                            );
                          },
                        ),
                        SizedBox(height: 6 * s),
                        Text(VjodYear.monthNames[m].substring(0, 1).toUpperCase(),
                            style: _t(s, 12, alpha: m == y.bestMonth ? 1 : 0.6)),
                      ]),
                    ),
                  ),
              ]),
            ),
            SizedBox(height: 14 * s),
            _rise(a, 0.7, 1, Text('${WatchMonth.hours(y.months[y.bestMonth])} ce mois-là', style: _t(s, 18, alpha: 0.9))),
          ]);
        }));
      }

      if (y.persona != null) {
        final p = y.persona!;
        pages.add(_Page(const [Color(0xFF0B0B2B), Color(0xFF283593), Color(0xFFAA00FF)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _rise(a, 0, 0.3, Text(w('Tu es…', 'La maison est…'), style: _t(s, 24, alpha: 0.9))),
            SizedBox(height: 14 * s),
            _pop(a, 0.2, 0.85, Text(p.title, textAlign: TextAlign.center, style: _t(s, 54, w: FontWeight.w900))),
            SizedBox(height: 14 * s),
            _rise(a, 0.55, 0.85, Text(p.line, textAlign: TextAlign.center, style: _t(s, 20, w: FontWeight.w600))),
            if (y.bestWeekday >= 0) ...[
              SizedBox(height: 24 * s),
              _rise(a, 0.7, 1, Text('Jour préféré : le ${VjodYear.weekdayNames[y.bestWeekday]}', style: _t(s, 18, alpha: 0.85))),
            ],
          ]);
        }));
      }

      if (y.biggestDay != null) {
        final (day, h) = y.biggestDay!;
        pages.add(_Page(const [Color(0xFF1B5E20), Color(0xFF43A047), Color(0xFFFFEB3B)], (a, s) {
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _rise(a, 0, 0.3, Text(w('Ton plus gros jour', 'Le plus gros jour'), style: _t(s, 22, alpha: 0.9))),
            SizedBox(height: 14 * s),
            _pop(a, 0.15, 0.75, Text(VjodYear.day(day), style: _t(s, 56, w: FontWeight.w900))),
            SizedBox(height: 10 * s),
            _count(a, h, WatchMonth.hours, _t(s, 34, w: FontWeight.w800)),
            _rise(a, 0.7, 1, Text('devant l’écran ce jour-là', style: _t(s, 18, alpha: 0.85))),
          ]);
        }));
      }

      if (!home && y.people.length > 1 && y.rank > 0) {
        pages.add(_Page(const [Color(0xFF4A148C), Color(0xFF7B1FA2), Color(0xFFFF4081)], (a, s) {
          final r = y.rank;
          final headline = r == 1 ? 'Champion de la maison !' : 'n°$r de la maison';
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _rise(a, 0, 0.25, Text('À la maison, tu es', textAlign: TextAlign.center, style: _t(s, 22, alpha: 0.9))),
            _pop(a, 0.1, 0.6, Text(headline, textAlign: TextAlign.center, style: _t(s, 44, w: FontWeight.w900))),
            SizedBox(height: 16 * s),
            _ranking(a, s, y.people.take(5).toList(), highlight: y.who),
          ]);
        }, confetti: true));
      }
    }

    // La carte de fin : le résumé et la suite.
    pages.add(_Page(const [Color(0xFF12002B), Color(0xFF4A0072), Color(0xFFFF1744)], (a, s) => _end(a, s, y), confetti: true));
    return pages;
  }

  /// Le quiz : trois titres, un seul est le n°1.
  Widget _quiz(Animation<double> a, double s, bool home, bool films) {
    final pick = _quizPick;
    final right = pick == _quizAnswer;
    final what = films ? 'ton film n°1' : 'ta série n°1';
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _rise(a, 0, 0.3, Text('Petit quiz', style: _t(s, 18, w: FontWeight.w800, alpha: 0.8))),
      SizedBox(height: 6 * s),
      _rise(
        a,
        0.1,
        0.45,
        Text(home ? 'Devinez ${films ? 'le film n°1' : 'la série n°1'} de la maison' : 'Devine $what',
            textAlign: TextAlign.center, style: _t(s, 34, w: FontWeight.w900)),
      ),
      SizedBox(height: 22 * s),
      for (var i = 0; i < _quizChoices.length; i++)
        _rise(
          a,
          0.3 + i * 0.12,
          0.65 + i * 0.12,
          Padding(
            padding: EdgeInsets.symmetric(vertical: 5 * s),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                autofocus: i == 0 && pick == null,
                style: FilledButton.styleFrom(
                  backgroundColor: pick == null
                      ? Colors.white.withValues(alpha: 0.14)
                      : _quizChoices[i] == _quizAnswer
                      ? const Color(0xFF00C853)
                      : _quizChoices[i] == pick
                      ? const Color(0xFFD50000)
                      : Colors.white.withValues(alpha: 0.06),
                  foregroundColor: Colors.white,
                  padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 14 * s),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                ),
                onPressed: () => _answer(_quizChoices[i]),
                child: Text(_quizChoices[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(s, 18, w: FontWeight.w800)),
              ),
            ),
          ),
        ),
      SizedBox(height: 16 * s),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 400),
        transitionBuilder: (c, an) => ScaleTransition(scale: CurvedAnimation(parent: an, curve: Curves.elasticOut), child: c),
        child: pick == null
            ? const SizedBox.shrink()
            : Text(right ? 'Bien vu !' : 'Raté !', key: ValueKey(right), style: _t(s, 40, w: FontWeight.w900)),
      ),
    ]);
  }

  static Widget _stat(double s, String n, String label) => Column(children: [
        Text(n, style: _t(s, 40, w: FontWeight.w900)),
        Text(label, style: _t(s, 15, alpha: 0.85)),
      ]);

  Widget _end(Animation<double> a, double s, VjodYear y) {
    final home = y.who == null;
    final others = [for (final p in _people) if (p != y.who) p].take(4).toList();
    Widget button(String label, IconData icon, VoidCallback onTap, {bool autofocus = false}) => Padding(
          padding: EdgeInsets.symmetric(vertical: 4 * s),
          child: FilledButton.tonalIcon(
            autofocus: autofocus,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.16),
              foregroundColor: Colors.white,
              padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 12 * s),
            ),
            onPressed: onTap,
            icon: Icon(icon, size: 18 * s),
            label: Text(label, style: _t(s, 15, w: FontWeight.w700)),
          ),
        );
    final posters = [
      for (final t in [y.topSeries.firstOrNull?.$1, y.topFilms.firstOrNull?.$1, y.topSeries.elementAtOrNull(1)?.$1])
        if (_artUrl(t, poster: true) case final url?) url,
    ];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (posters.isNotEmpty) ...[
        SizedBox(
          height: 150 * s,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < posters.length; i++)
              _rise(
                a,
                0.05 * i,
                0.5 + 0.05 * i,
                Transform.rotate(
                  angle: (i - (posters.length - 1) / 2) * 0.12,
                  child: Container(
                    margin: EdgeInsets.symmetric(horizontal: 6 * s),
                    width: 100 * s,
                    height: 150 * s,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10 * s),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 16, offset: Offset(0, 6))],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.network(posters[i], fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                  ),
                ),
                dy: 0.6,
              ),
          ]),
        ),
        SizedBox(height: 14 * s),
      ],
      _pop(
        a,
        0,
        0.6,
        Container(
          padding: EdgeInsets.all(20 * s),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(24 * s),
            border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('VJOD ${y.year}', style: _t(s, 16, w: FontWeight.w900, alpha: 0.8)),
            Text(home ? 'Toute la maison' : y.who!, style: _t(s, 30, w: FontWeight.w900)),
            SizedBox(height: 14 * s),
            if (!y.isEmpty) ...[
              Row(mainAxisSize: MainAxisSize.min, children: [
                _stat(s, _hoursBig(y.totalHours), 'regardées'),
                SizedBox(width: 28 * s),
                _stat(s, '${y.films}', 'films'),
                SizedBox(width: 28 * s),
                _stat(s, '${y.episodes}', 'épisodes'),
              ]),
              SizedBox(height: 12 * s),
              if (y.topSeries.isNotEmpty) Text('Série : ${y.topSeries.first.$1}', style: _t(s, 15)),
              if (y.topFilms.isNotEmpty) Text('Film : ${y.topFilms.first.$1}', style: _t(s, 15)),
              if (y.persona != null) Text(y.persona!.title, style: _t(s, 15, w: FontWeight.w900)),
            ],
          ]),
        ),
      ),
      SizedBox(height: 18 * s),
      _rise(
        a,
        0.4,
        0.9,
        Column(mainAxisSize: MainAxisSize.min, children: [
          button('Revoir', Icons.replay_rounded, () => _tell(y.who), autofocus: true),
          for (final p in others) button('L’année de $p', Icons.person_rounded, () => _tell(p)),
          if (!home && _people.length > 1) button('Toute la maison', Icons.home_rounded, () => _tell(null)),
          button('Fermer', Icons.close_rounded, () => Navigator.of(context).maybePop()),
        ]),
      ),
    ]);
  }

  // ---- L'écran ----

  @override
  Widget build(BuildContext context) {
    if (_busy || _pages.isEmpty) {
      return Scaffold(
        backgroundColor: const Color(0xFF12002B),
        appBar: AppBar(title: const Text('Ton année VJOD'), backgroundColor: Colors.transparent),
        body: Center(
          child: _busy
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                ),
        ),
      );
    }
    final page = _pages[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _keys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: LayoutBuilder(builder: (context, box) {
          final s = (math.min(box.maxWidth, box.maxHeight * 0.75) / 400).clamp(0.75, 2.2).toDouble();
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _go(d.localPosition.dx < box.maxWidth / 3 ? -1 : 1),
            onLongPressStart: (_) => _pause(true),
            onLongPressEnd: (_) => _pause(false),
            child: Stack(children: [
              // Le fond : un dégradé qui glisse d'une page à l'autre, et des halos qui flottent.
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeInOut,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: page.colors,
                    ),
                  ),
                ),
              ),
              // L'image de la série ou du film, qui avance doucement.
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 900),
                  child: _artUrl(page.art) == null
                      ? const SizedBox.expand(key: ValueKey('rien'))
                      : AnimatedBuilder(
                          key: ValueKey(_artUrl(page.art)),
                          animation: _clock,
                          child: ShaderMask(
                            shaderCallback: (r) => LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.white.withValues(alpha: 0.55), Colors.white.withValues(alpha: 0.15)],
                            ).createShader(r),
                            blendMode: BlendMode.dstIn,
                            child: Image.network(
                              _artUrl(page.art)!,
                              fit: BoxFit.cover,
                              width: double.infinity,
                              height: double.infinity,
                              errorBuilder: (_, _, _) => const SizedBox.shrink(),
                            ),
                          ),
                          builder: (_, child) => Transform.scale(scale: 1.04 + 0.08 * _clock.value, child: child),
                        ),
                ),
              ),
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(painter: _Halos(_bg, page.colors.last)),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(child: CustomPaint(painter: _Confetti(_boom))),
                ),
              ),
              SafeArea(
                child: Column(children: [
                  // Les barres de progression, une par page.
                  Padding(
                    padding: EdgeInsets.fromLTRB(12 * s, 10 * s, 12 * s, 0),
                    child: Row(children: [
                      for (var i = 0; i < _pages.length; i++)
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 2 * s),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: i == _index
                                  ? AnimatedBuilder(
                                      animation: _clock,
                                      builder: (_, _) => LinearProgressIndicator(
                                        value: _clock.value,
                                        minHeight: 3 * s,
                                        backgroundColor: Colors.white.withValues(alpha: 0.25),
                                        color: Colors.white,
                                      ),
                                    )
                                  : Container(
                                      height: 3 * s,
                                      color: Colors.white.withValues(alpha: i < _index ? 1 : 0.25),
                                    ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16 * s, 6 * s, 4 * s, 0),
                    child: Row(children: [
                      Text('Ton année VJOD', style: _t(s, 13, w: FontWeight.w800, alpha: 0.85)),
                      const Spacer(),
                      if (_paused) Icon(Icons.pause_rounded, color: Colors.white70, size: 20 * s),
                      if (_musicLabel.isNotEmpty)
                        IconButton(
                          tooltip: _muted ? 'Remettre la musique' : 'Couper la musique',
                          onPressed: _toggleMute,
                          icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white, size: 22 * s),
                        ),
                      IconButton(
                        tooltip: 'Fermer',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: Icon(Icons.close_rounded, color: Colors.white, size: 22 * s),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.symmetric(horizontal: 28 * s, vertical: 12 * s),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: 520 * s),
                          child: KeyedSubtree(key: ValueKey('${_data?.who}-$_index'), child: page.build(_enter, s)),
                        ),
                      ),
                    ),
                  ),
                  if (_musicLabel.isNotEmpty && !_muted)
                    Padding(
                      padding: EdgeInsets.only(bottom: 10 * s),
                      child: Text('♪  $_musicLabel', style: _t(s, 12, w: FontWeight.w600, alpha: 0.7)),
                    ),
                ]),
              ),
            ]),
          );
        }),
      ),
    );
  }
}

/// Des halos de lumière qui tournent doucement derrière le texte.
class _Halos extends CustomPainter {
  final Animation<double> t;
  final Color color;
  _Halos(this.t, this.color) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.max(size.width, size.height);
    for (var i = 0; i < 3; i++) {
      final angle = (t.value + i / 3) * 2 * math.pi;
      final c = Offset(
        size.width * (0.5 + 0.35 * math.cos(angle * (i.isEven ? 1 : -1))),
        size.height * (0.5 + 0.3 * math.sin(angle * (i == 1 ? 2 : 1))),
      );
      final radius = r * (0.35 + 0.1 * i);
      final paint = Paint()
        ..shader = RadialGradient(colors: [
          (i == 1 ? Colors.white : color).withValues(alpha: i == 1 ? 0.10 : 0.35),
          Colors.transparent,
        ]).createShader(Rect.fromCircle(center: c, radius: radius));
      canvas.drawCircle(c, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_Halos old) => old.color != color;
}

/// Une pluie de confettis, de haut en bas, le temps de [t].
class _Confetti extends CustomPainter {
  final Animation<double> t;
  _Confetti(this.t) : super(repaint: t);

  static const _colors = [
    Color(0xFFFFD600), Color(0xFFFF4081), Color(0xFF00E5FF), Color(0xFF76FF03), Color(0xFFFFFFFF), Color(0xFFFF6D00),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v <= 0 || v >= 1) return;
    final rnd = math.Random(7);
    final paint = Paint();
    final fade = v > 0.8 ? (1 - v) / 0.2 : 1.0;
    for (var i = 0; i < 90; i++) {
      final x0 = rnd.nextDouble() * size.width;
      final speed = 0.7 + rnd.nextDouble() * 0.6;
      final sway = (rnd.nextDouble() - 0.5) * 80;
      final spin = rnd.nextDouble() * 12;
      final delay = rnd.nextDouble() * 0.25;
      final p = ((v - delay) / (1 - delay)).clamp(0.0, 1.0);
      if (p <= 0) continue;
      final y = -20 + p * speed * (size.height + 40);
      final x = x0 + math.sin(p * 6 + i) * sway;
      paint.color = _colors[i % _colors.length].withValues(alpha: fade);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p * spin);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: 9, height: 5), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Confetti old) => false;
}

/// À l'ouverture, de mi-décembre à mi-janvier, une fois par profil et par
/// année : « Ton année VJOD est prête ! ».
Future<void> maybeShowVjodYear(BuildContext context, {DateTime? now, String? profile, String? name}) async {
  // Pas pendant les tests des autres écrans (l'accueil s'ouvre souvent en décembre).
  if (now == null && !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return;
  final today = now ?? DateTime.now();
  final inSeason = (today.month == 12 && today.day >= 15) || (today.month == 1 && today.day <= 15);
  if (!inSeason) return;
  final getIt = GetIt.instance;
  final who = profile ??
      (getIt.isRegistered<MediaServerClient>() ? getIt<MediaServerClient>().userId : null);
  if (who == null || who.isEmpty) return;
  final userName = name ??
      (getIt.isRegistered<UserRepository>() ? getIt<UserRepository>().currentUser?.name : null);
  if (!VjodYear.allowedFor(userName)) return;
  final year = VjodYear.yearFor(today);
  final SharedPreferences prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    return;
  }
  final key = 'vjod_annee_vue_${year}_$who';
  if (prefs.getBool(key) ?? false) return;
  await prefs.setBool(key, true);
  if (!context.mounted) return;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.auto_awesome_rounded, size: 40),
      title: Text('Ton année VJOD $year est prête !'),
      content: const Text('Tes séries, tes films, ton marathon, ton profil de spectateur… en musique.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Plus tard')),
        FilledButton(autofocus: true, onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Voir')),
      ],
    ),
  );
  if (go == true && context.mounted) {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VjodYearScreen()));
  }
}
