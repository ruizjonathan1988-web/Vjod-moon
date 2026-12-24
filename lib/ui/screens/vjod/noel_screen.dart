/// L'accueil des fêtes : « Joyeux Noël », avec un film de Noël du serveur prêt
/// à lancer. Il s'ouvre une fois par jour et par profil, par-dessus l'Accueil
/// qui se charge derrière, et se ferme avec Retour.
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/services/vjod/noel_films.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/detail_trailer.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../navigation/destinations.dart';
import '../../navigation/playback_launcher.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/track_selector_dialog.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../detail/item_detail_screen.dart'
    show shouldForceTranscodeForDolbyVisionQueue;

const _logo = 'assets/images/vjod_logo.png';
const _boitier = 'assets/images/vjod_noel.webp';

/// À l'ouverture de l'Accueil, du 15 décembre au 1er janvier, une fois par
/// jour et par profil.
Future<void> maybeShowNoel(
  BuildContext context, {
  DateTime? now,
  String? profile,
}) async {
  // Pas pendant les tests des autres écrans (l'accueil s'ouvre en décembre).
  if (now == null &&
      !kIsWeb &&
      Platform.environment.containsKey('FLUTTER_TEST')) {
    return;
  }
  final jour = now ?? DateTime.now();
  final fetes = Fetes.du(jour);
  if (fetes == null) return;
  final getIt = GetIt.instance;
  final qui =
      profile ??
      (getIt.isRegistered<MediaServerClient>()
          ? getIt<MediaServerClient>().userId
          : null);
  if (qui == null || qui.isEmpty) return;
  final SharedPreferences prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    return;
  }
  final cle = 'vjod_noel_vu_$qui';
  final date = '${jour.year}-${jour.month}-${jour.day}';
  if (prefs.getString(cle) == date || !context.mounted) return;
  // Un lien, une alerte ou la voix a déjà ouvert autre chose : ne rien couvrir.
  final router = GoRouter.of(context);
  final chemin = router.routerDelegate.currentConfiguration.uri.path;
  if (chemin != Destinations.home ||
      ModalRoute.of(context)?.isCurrent == false) {
    return;
  }
  final navigateur = Navigator.of(context, rootNavigator: true);
  await prefs.setString(cle, date);
  if (!navigateur.mounted) return;
  final destination = await navigateur.push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => NoelScreen(fetes: fetes),
    ),
  );
  if (destination == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    router.push(destination);
  });
}

enum _Etat { cherche, pret, vide, panne }

class NoelScreen extends StatefulWidget {
  final Fetes fetes;

  /// Remplace la recherche sur le serveur, pour les tests.
  @visibleForTesting
  final Future<FilmsDeNoel> Function()? chercher;

  const NoelScreen({super.key, required this.fetes, this.chercher});

  @override
  State<NoelScreen> createState() => _NoelScreenState();
}

class _NoelScreenState extends State<NoelScreen> {
  final _zone = FocusScopeNode(debugLabel: 'Noel');
  final _bouton = FocusNode(debugLabel: 'NoelPrincipal');

  _Etat _etat = _Etat.cherche;
  FilmsDeNoel _films = const FilmsDeNoel();

  /// « Lancer la magie » a été pressé avant la fin de la recherche.
  bool _attendu = false;
  bool _occupe = false;
  bool _parti = false;
  bool _attendBande = false;

  /// En mode enfant, la fiche n'offre ni la bande-annonce ni le choix du
  /// fichier : ici non plus.
  final _modeEnfant =
      GetIt.instance.isRegistered<UserPreferences>() &&
      GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_garderLaSelection);
    unawaited(_chercher());
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_garderLaSelection);
    _bouton.dispose();
    _zone.dispose();
    super.dispose();
  }

  /// L'Accueil finit de charger derrière et prend la sélection pour sa
  /// première rangée : elle revient ici tant que cet écran est devant.
  void _garderLaSelection() {
    if (!mounted || _parti || _zone.hasFocus) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _parti || _zone.hasFocus) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final dernier = _zone.focusedChild;
      (dernier ?? _bouton).requestFocus();
    });
  }

  Future<void> _chercher() async {
    FilmsDeNoel films;
    _Etat etat;
    try {
      films = await (widget.chercher ?? chargerFilmsDeNoel)();
      etat = films.principal == null ? _Etat.vide : _Etat.pret;
    } catch (e) {
      debugPrint('[Noel] Recherche impossible : ${e.runtimeType}');
      films = const FilmsDeNoel();
      etat = _Etat.panne;
    }
    if (!mounted) return;
    final lancer = _attendu && etat == _Etat.pret;
    setState(() {
      _films = films;
      _etat = etat;
      _attendu = false;
    });
    if (lancer) _lancer(films.principal!);
  }

  void _reessayer() {
    setState(() {
      _etat = _Etat.cherche;
      _films = const FilmsDeNoel();
    });
    _bouton.requestFocus();
    unawaited(_chercher());
  }

  /// Ne ferme que cet écran : s'il se referme déjà, ou si un message est passé
  /// devant, fermer retirerait autre chose.
  void _fermer([String? destination]) {
    if (_parti || ModalRoute.of(context)?.isCurrent != true) return;
    _parti = true;
    Navigator.of(context).pop(destination);
  }

  void _lancer(AggregatedItem film) => _fermer(
    Destinations.item(film.id, serverId: film.serverId, autoPlay: true),
  );

  void _principal() {
    switch (_etat) {
      case _Etat.cherche:
        setState(() => _attendu = true);
      case _Etat.pret:
        _lancer(_films.principal!);
      case _Etat.vide || _Etat.panne:
        _fermer();
    }
  }

  void _dire(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String get _lectureRatee => vjodText(
    context,
    fr: 'La lecture n’a pas pu démarrer. Réessaie dans un instant.',
    en: 'Playback could not start. Try again in a moment.',
    ru: 'Не удалось начать воспроизведение. Попробуй ещё раз.',
    zh: '无法开始播放，请稍后再试。',
  );

  /// Lance [item] dans le lecteur, et revient ici à la fin.
  Future<void> _lire(
    AggregatedItem item, {
    Duration depart = Duration.zero,
    String? source,
    int? audio,
  }) async {
    final manager = GetIt.instance<PlaybackManager>();
    await launchPlayerWhilePreparing(
      context,
      manager: manager,
      destination: Destinations.videoPlayer,
      startPlayback: (session) async {
        final transcode = await shouldForceTranscodeForDolbyVisionQueue(
          context,
          [item],
          mediaSourceId: source,
        );
        if (!mounted) return false;
        await runPlaybackStart(
          session,
          () => manager.playItems(
            [item],
            startPosition: depart,
            mediaSourceId: source,
            audioStreamIndex: audio,
            audioSelectionExplicit: audio != null,
            enableDirectPlay: !transcode,
            enableDirectStream: !transcode,
          ),
        );
        return true;
      },
    );
  }

  /// Une action à la fois, et une panne se dit.
  Future<void> _seul(Future<void> Function() action) async {
    if (_occupe || _parti) return;
    _occupe = true;
    try {
      await action();
    } catch (e) {
      debugPrint('[Noel] Lecture impossible : ${e.runtimeType}');
      if (mounted) _dire(_lectureRatee);
    } finally {
      _occupe = false;
    }
  }

  static String? _lienBandeAnnonce(AggregatedItem film) => film.remoteTrailers
      .map((t) => t['Url'])
      .whereType<String>()
      .where((u) => u.isNotEmpty)
      .firstOrNull;

  Future<void> _bandeAnnonce(AggregatedItem film) => _seul(() async {
    if (film.localTrailerCount > 0) {
      setState(() => _attendBande = true);
      List<Map<String, dynamic>> locales;
      try {
        locales = await GetIt.instance<MediaServerClient>().itemsApi
            .getLocalTrailers(film.id)
            .timeout(const Duration(seconds: 8));
      } catch (e) {
        if (_lienBandeAnnonce(film) == null) rethrow;
        locales = const [];
      } finally {
        if (mounted) setState(() => _attendBande = false);
      }
      if (!mounted) return;
      final premiere = locales.where((t) => t['Id'] != null).firstOrNull;
      if (premiere != null) {
        return _lire(
          AggregatedItem(
            id: '${premiere['Id']}',
            serverId: film.serverId,
            rawData: premiere,
          ),
        );
      }
    }
    final lien = _lienBandeAnnonce(film);
    if (lien == null) {
      _dire(
        vjodText(
          context,
          fr: 'La bande-annonce de ce film est introuvable.',
          en: 'No trailer found for this film.',
          ru: 'Трейлер не найден.',
          zh: '找不到该影片的预告片。',
        ),
      );
      return;
    }
    if (opensTrailersExternally() && await launchTrailerExternally(lien)) {
      return;
    }
    if (mounted) await context.push(Destinations.trailer(url: lien));
  });

  Future<void> _sources(AggregatedItem film) => _seul(() async {
    final choix = await showStyledPlayerDialog<_Version>(
      context,
      title: vjodText(
        context,
        fr: 'Sources & langues',
        en: 'Sources & languages',
        ru: 'Источники и языки',
        zh: '片源与语言',
      ),
      subtitle: film.name,
      maxWidth: 560,
      builder: (ctx) => _ListeVersions(versions: _versionsDe(film)),
    );
    if (choix == null || !mounted) return;
    if (choix.source == null) {
      _fermer(Destinations.item(film.id, serverId: film.serverId));
      return;
    }
    await _lire(
      film,
      depart: film.isPlayed
          ? Duration.zero
          : (film.playbackPosition ?? Duration.zero),
      source: choix.source,
      audio: choix.audio,
    );
  });

  void _liste() {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => NoelListeScreen(films: _films.tous),
        ),
      ),
    );
  }

  /// « Prêt · Le Grinch · 2018 · 1 h 25 · 4K HDR · FR ».
  List<String> _details(AggregatedItem film) {
    final duree = film.runtime;
    final largeur = film.sourceVideoWidth ?? 0;
    final image = largeur >= 3200
        ? '4K'
        : largeur >= 1700
        ? 'HD'
        : '';
    final hdr = film.hdrType;
    final langues = <String>{
      for (final piste in _pistesAudio(film)) ?_codeLangue(piste['Language']),
    };
    return [
      film.name,
      if (film.productionYear != null) '${film.productionYear}',
      if (duree != null && duree.inMinutes > 0)
        duree.inHours > 0
            ? '${duree.inHours} h ${'${duree.inMinutes % 60}'.padLeft(2, '0')}'
            : '${duree.inMinutes} min',
      if (image.isNotEmpty) hdr == null ? image : '$image HDR',
      if (langues.isNotEmpty) langues.take(3).join(' '),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: vjodPage,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [Color(0xFF14202B), Color(0xFF0C1016), Color(0xFF0B0B0D)],
          ),
        ),
        child: SafeArea(
          child: FocusScope(
            node: _zone,
            autofocus: true,
            child: LayoutBuilder(builder: _page),
          ),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, BoxConstraints place) {
    final l = place.maxWidth;
    final h = place.maxHeight;
    final cote = l > h * 1.15 && l >= 600;
    // Les tailles sont celles d'une image de 1280 sur 720.
    final s = cote
        ? math.min(l / 1280, h / 720).clamp(0.62, 1.6)
        : math.min(l / 480, h / 970).clamp(0.72, 1.35);
    final corps = _corps(context, s, centre: !cote);
    final boitier = _Boitier(
      annee: widget.fetes.annee,
      pret: _etat == _Etat.pret,
      scale: s,
    );
    final marge = cote ? 58 * s : 20 * s;
    return Stack(
      fit: StackFit.expand,
      children: [
        SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: marge, vertical: 20 * s),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(0, h - 40 * s)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Align(
                  alignment: cote ? Alignment.centerLeft : Alignment.center,
                  child: Image.asset(
                    _logo,
                    key: const Key('noel-logo'),
                    height: 40 * s,
                    semanticLabel: 'VJOD',
                  ),
                ),
                SizedBox(height: (cote ? 4 : 14) * s),
                _titre(context, s, cote: cote),
                SizedBox(height: (cote ? 14 : 4) * s),
                if (cote)
                  Row(
                    children: [
                      SizedBox(width: 440 * s, child: boitier),
                      SizedBox(width: 24 * s),
                      Expanded(child: corps),
                    ],
                  )
                else ...[
                  SizedBox(
                    width: math.min(320 * s, h * 0.36),
                    child: boitier,
                  ),
                  SizedBox(height: 8 * s),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 560 * s),
                    child: corps,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (PlatformDetection.isTV && _etat == _Etat.pret)
          Positioned(
            right: marge,
            bottom: 28 * s,
            child: ListenableBuilder(
              listenable: _bouton,
              builder: (context, _) => _bouton.hasFocus
                  ? _Pastille(
                      scale: s,
                      couleur: AppColorScheme.statusAvailable,
                      texte: vjodText(
                        context,
                        fr: 'Prêt à lire · OK pour lancer',
                        en: 'Ready · press OK to play',
                        ru: 'Готово · нажми OK',
                        zh: '已就绪 · 按 OK 播放',
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }

  Widget _titre(BuildContext context, double s, {required bool cote}) {
    final noel = widget.fetes.noel;
    final titre = noel
        ? vjodText(
            context,
            fr: 'JOYEUX NOËL',
            en: 'MERRY CHRISTMAS',
            ru: 'С РОЖДЕСТВОМ',
            zh: '圣诞快乐',
          )
        : vjodText(
            context,
            fr: 'JOYEUSES FÊTES',
            en: 'HAPPY HOLIDAYS',
            ru: 'С ПРАЗДНИКАМИ',
            zh: '节日快乐',
          );
    final voeu = noel
        ? vjodText(
            context,
            fr: 'JE VOUS SOUHAITE DE JOYEUSES FÊTES',
            en: 'WISHING YOU HAPPY HOLIDAYS',
            ru: 'ЖЕЛАЮ ВАМ СЧАСТЛИВЫХ ПРАЗДНИКОВ',
            zh: '祝大家节日愉快',
          )
        : vjodText(
            context,
            fr: 'JE VOUS SOUHAITE UNE BELLE FIN D’ANNÉE',
            en: 'WISHING YOU A WONDERFUL END OF YEAR',
            ru: 'ЖЕЛАЮ ВАМ ЧУДЕСНОГО КОНЦА ГОДА',
            zh: '祝大家岁末愉快',
          );
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            titre,
            style: vjodDisplay((cote ? 88 : 60) * s, height: 1.2),
          ),
        ),
        SizedBox(height: 4 * s),
        Text(
          '$voeu (${widget.fetes.annee})',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: vjodInk.withValues(alpha: 0.72),
            fontSize: (cote ? 18 : 15) * s,
            letterSpacing: 0.6,
          ),
        ),
        SizedBox(height: 10 * s),
        Container(width: 80 * s, height: 3 * s, color: vjodRed),
      ],
    );
  }

  Widget _corps(BuildContext context, double s, {required bool centre}) {
    final film = _films.principal;
    final attenue = TextStyle(
      color: vjodInk.withValues(alpha: 0.72),
      fontSize: 17 * s,
      height: 1.4,
    );
    final enCours = _films.enCours;
    final accueil = vjodText(
      context,
      fr: 'Aller à l’Accueil',
      en: 'Go to Home',
      ru: 'На главную',
      zh: '前往主页',
    );
    final sansFilm = _etat == _Etat.vide || _etat == _Etat.panne;
    return Column(
      crossAxisAlignment: centre
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          vjodText(
            context,
            fr: 'VOS FILMS ET SÉRIES PRÉFÉRÉS VOUS ATTENDENT POUR LES FÊTES',
            en: 'YOUR FAVOURITE FILMS AND SERIES ARE WAITING FOR THE HOLIDAYS',
            ru: 'ВАШИ ЛЮБИМЫЕ ФИЛЬМЫ И СЕРИАЛЫ ЖДУТ ВАС НА ПРАЗДНИКАХ',
            zh: '您喜爱的影视剧正等着您共度佳节',
          ),
          textAlign: centre ? TextAlign.center : TextAlign.start,
          style: vjodDisplay(28 * s, height: 1.25),
        ),
        SizedBox(height: 8 * s),
        if (film != null)
          Text.rich(
            TextSpan(
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: EdgeInsets.only(right: 8 * s),
                    child: Icon(
                      Icons.circle,
                      color: AppColorScheme.statusAvailable,
                      size: 10 * s,
                    ),
                  ),
                ),
                TextSpan(
                  text: vjodText(
                    context,
                    fr: 'Prêt',
                    en: 'Ready',
                    ru: 'Готово',
                    zh: '已就绪',
                  ),
                  style: TextStyle(color: AppColorScheme.statusAvailable),
                ),
                for (final detail in _details(film))
                  TextSpan(text: '  ·  $detail'),
                if (_films.sansDetails)
                  TextSpan(
                    text: vjodText(
                      context,
                      fr: '  ·  langues et bande-annonce indisponibles',
                      en: '  ·  languages and trailer unavailable',
                      ru: '  ·  языки и трейлер недоступны',
                      zh: '  ·  语言和预告片不可用',
                    ),
                  ),
              ],
            ),
            key: const Key('noel-film'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: centre ? TextAlign.center : TextAlign.start,
            style: attenue,
          )
        else
          Text(
            switch (_etat) {
              _Etat.panne => vjodText(
                context,
                fr: 'Le serveur ne répond pas : les films de Noël ne sont pas disponibles pour l’instant.',
                en: 'The server is not answering: Christmas films are unavailable for now.',
                ru: 'Сервер не отвечает: рождественские фильмы пока недоступны.',
                zh: '服务器没有响应，圣诞影片暂不可用。',
              ),
              _Etat.vide => vjodText(
                context,
                fr: 'Aucun film de Noël sur le serveur pour ce profil.',
                en: 'No Christmas film on the server for this profile.',
                ru: 'Для этого профиля нет рождественских фильмов.',
                zh: '此用户没有可看的圣诞影片。',
              ),
              _ => vjodText(
                context,
                fr: 'Je cherche ton film de Noël…',
                en: 'Looking for your Christmas film…',
                ru: 'Ищу рождественский фильм…',
                zh: '正在寻找圣诞影片…',
              ),
            },
            textAlign: centre ? TextAlign.center : TextAlign.start,
            style: attenue,
          ),
        SizedBox(height: 10 * s),
        Text(
          vjodText(
            context,
            fr: 'Profitez de moments chaleureux en famille devant vos films et séries incontournables. Je vous remercie chaleureusement pour votre fidélité et vous souhaite d’excellentes fêtes de fin d’année.',
            en: 'Enjoy warm moments with your family in front of the films and series you love. Thank you for being here, and have a wonderful holiday season.',
            ru: 'Тёплых вам семейных вечеров за любимыми фильмами и сериалами. Спасибо, что вы с нами, и счастливых праздников.',
            zh: '愿您与家人在喜爱的影视剧前共度温馨时光。感谢您的一路相伴，祝您节日愉快。',
          ),
          textAlign: centre ? TextAlign.center : TextAlign.start,
          style: attenue.copyWith(color: vjodInk.withValues(alpha: 0.86)),
        ),
        SizedBox(height: 18 * s),
        Wrap(
          spacing: 14 * s,
          runSpacing: 14 * s,
          alignment: centre ? WrapAlignment.center : WrapAlignment.start,
          children: [
            // Toujours le même bouton : la sélection ne saute pas quand le
            // film arrive.
            _Bouton(
              key: const Key('noel-principal'),
              focusNode: _bouton,
              autofocus: true,
              scale: s,
              principal: true,
              icone: sansFilm ? Icons.home_rounded : Icons.play_arrow_rounded,
              texte: sansFilm
                  ? accueil
                  : _attendu
                  ? _instant(context)
                  : vjodText(
                      context,
                      fr: 'Lancer la magie',
                      en: 'Start the magic',
                      ru: 'Начать волшебство',
                      zh: '开启魔法',
                    ),
              onTap: _principal,
            ),
            if (enCours != null)
              _Bouton(
                key: const Key('noel-en-cours'),
                scale: s,
                point: AppColorScheme.statusPending,
                texte: vjodText(
                  context,
                  fr: 'En cours · ${enCours.name}',
                  en: 'Continue · ${enCours.name}',
                  ru: 'Продолжить · ${enCours.name}',
                  zh: '继续观看 · ${enCours.name}',
                ),
                onTap: () => _lancer(enCours),
              ),
            if (_etat == _Etat.panne || _films.sansDetails)
              _Bouton(
                scale: s,
                icone: Icons.refresh_rounded,
                texte: vjodText(
                  context,
                  fr: 'Réessayer',
                  en: 'Try again',
                  ru: 'Повторить',
                  zh: '重试',
                ),
                onTap: _reessayer,
              ),
            if (film != null &&
                !_modeEnfant &&
                (film.localTrailerCount > 0 || _lienBandeAnnonce(film) != null))
              _Bouton(
                key: const Key('noel-bande-annonce'),
                scale: s,
                icone: Icons.movie_outlined,
                texte: _attendBande
                    ? _instant(context)
                    : vjodText(
                  context,
                  fr: 'Bande-annonce',
                  en: 'Trailer',
                  ru: 'Трейлер',
                  zh: '预告片',
                ),
                onTap: () => unawaited(_bandeAnnonce(film)),
              ),
            if (film != null)
              _Bouton(
                key: const Key('noel-liste'),
                scale: s,
                icone: Icons.bookmark_border_rounded,
                texte: vjodText(
                  context,
                  fr: 'Ma liste de Noël',
                  en: 'My Christmas list',
                  ru: 'Мой рождественский список',
                  zh: '我的圣诞片单',
                ),
                onTap: _liste,
              ),
            if (film != null && !_modeEnfant && _versionsDe(film).isNotEmpty)
              _Bouton(
                key: const Key('noel-sources'),
                scale: s,
                icone: Icons.subtitles_outlined,
                texte: vjodText(
                  context,
                  fr: 'Sources & langues',
                  en: 'Sources & languages',
                  ru: 'Источники и языки',
                  zh: '片源与语言',
                ),
                onTap: () => unawaited(_sources(film)),
              ),
            if (!sansFilm)
              _Bouton(
                key: const Key('noel-accueil'),
                scale: s,
                icone: Icons.home_outlined,
                texte: accueil,
                onTap: _fermer,
              ),
          ],
        ),
      ],
    );
  }
}

String _instant(BuildContext context) => vjodText(
  context,
  fr: 'Un instant…',
  en: 'One moment…',
  ru: 'Минутку…',
  zh: '请稍候…',
);

/// Le boîtier cadeau sur son étagère. L'année est écrite par-dessus l'image,
/// qui resservira.
class _Boitier extends StatelessWidget {
  final int annee;
  final bool pret;
  final double scale;

  const _Boitier({
    required this.annee,
    required this.pret,
    required this.scale,
  });

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 1000 / 900,
        child: LayoutBuilder(
          builder: (context, place) {
            final u = place.maxWidth / 1000;
            return Stack(
              children: [
                Positioned.fill(
                  child: Image.asset(
                    _boitier,
                    cacheWidth: math.min(
                      1000,
                      (place.maxWidth * MediaQuery.devicePixelRatioOf(context))
                          .ceil(),
                    ),
                  ),
                ),
                Positioned(
                  left: 385 * u,
                  width: 216 * u,
                  top: 556 * u,
                  height: 42 * u,
                  child: FittedBox(
                    child: Text(
                      vjodText(
                        context,
                        fr: 'NOËL $annee',
                        en: 'CHRISTMAS $annee',
                        ru: 'РОЖДЕСТВО $annee',
                        zh: '圣诞 $annee',
                      ),
                      style: vjodDisplay(28, color: const Color(0xFFF2E3C2)),
                    ),
                  ),
                ),
                if (pret)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 742 * u,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.circle,
                          color: AppColorScheme.statusAvailable,
                          size: 10 * scale,
                        ),
                        SizedBox(width: 8 * scale),
                        Text(
                          vjodText(
                            context,
                            fr: 'Prêt',
                            en: 'Ready',
                            ru: 'Готово',
                            zh: '已就绪',
                          ),
                          style: TextStyle(
                            color: AppColorScheme.statusAvailable,
                            fontSize: 17 * scale,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Bouton extends StatelessWidget {
  final String texte;
  final IconData? icone;
  final Color? point;
  final bool principal;
  final bool autofocus;
  final FocusNode? focusNode;
  final double scale;
  final VoidCallback onTap;

  const _Bouton({
    super.key,
    required this.texte,
    required this.onTap,
    required this.scale,
    this.icone,
    this.point,
    this.principal = false,
    this.autofocus = false,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final encre = principal ? vjodPage : vjodInk;
    return Semantics(
      button: true,
      child: VjodFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        onTap: onTap,
        onKeyEvent: (_, event) {
          if (!isActivateKey(event)) return KeyEventResult.ignored;
          onTap();
          return KeyEventResult.handled;
        },
        builder: (context, focused) => Container(
          constraints: BoxConstraints(
            minHeight: math.max(PlatformDetection.isTV ? 0 : 48, 46 * s),
            maxWidth: 420 * s,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: (principal ? 24 : 18) * s,
            vertical: 8 * s,
          ),
          decoration: BoxDecoration(
            color: principal ? vjodInk : const Color(0xFF191D23),
            borderRadius: BorderRadius.circular(40 * s),
            border: principal
                ? null
                : Border.all(color: vjodInk.withValues(alpha: 0.24)),
            boxShadow: vjodFocusRing(s, on: focused),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (point != null) ...[
                Icon(Icons.circle, color: point, size: 11 * s),
                SizedBox(width: 9 * s),
              ] else if (icone != null) ...[
                Icon(icone, color: encre, size: (principal ? 26 : 21) * s),
                SizedBox(width: 8 * s),
              ],
              Flexible(
                child: Text(
                  texte,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: encre,
                    fontSize: (principal ? 19 : 17) * s,
                    fontWeight: principal ? FontWeight.w700 : FontWeight.w500,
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

class _Pastille extends StatelessWidget {
  final String texte;
  final Color couleur;
  final double scale;

  const _Pastille({
    required this.texte,
    required this.couleur,
    required this.scale,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: 16 * scale, vertical: 9 * scale),
    decoration: BoxDecoration(
      color: const Color(0xFF191D23),
      borderRadius: BorderRadius.circular(30 * scale),
      border: Border.all(color: vjodInk.withValues(alpha: 0.2)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, color: couleur, size: 11 * scale),
        SizedBox(width: 9 * scale),
        Text(texte, style: TextStyle(color: vjodInk, fontSize: 16 * scale)),
      ],
    ),
  );
}

/// Un fichier du film et une de ses langues. Sans [source] : la fiche.
class _Version {
  final String titre;
  final String details;
  final String? source;
  final int? audio;

  const _Version(this.titre, this.details, {this.source, this.audio});
}

List<Map<String, dynamic>> _flux(Map<String, dynamic> source) => [
  for (final f in (source['MediaStreams'] as List?) ?? const [])
    if (f is Map) f.cast<String, dynamic>(),
];

Iterable<Map<String, dynamic>> _pistesAudio(AggregatedItem film) => [
  for (final source in film.mediaSources) ..._flux(source),
].where((f) => f['Type'] == 'Audio');

String? _codeLangue(Object? langue) =>
    switch ('${langue ?? ''}'.toLowerCase().split('-').first) {
      'fre' || 'fra' || 'fr' => 'FR',
      'eng' || 'en' => 'EN',
      'rus' || 'ru' => 'RU',
      'chi' || 'zho' || 'zh' => 'ZH',
      '' || 'und' || 'null' => null,
      final autre => autre.toUpperCase(),
    };

List<_Version> _versionsDe(AggregatedItem film) {
  final versions = <_Version>[];
  for (final source in film.mediaSources) {
    final id = source['Id']?.toString();
    if (id == null || id.isEmpty) continue;
    final flux = _flux(source);
    final image = flux.where((f) => f['Type'] == 'Video').firstOrNull;
    final details = [
      if (film.mediaSources.length > 1) source['Name']?.toString() ?? '',
      image?['DisplayTitle']?.toString() ?? '',
    ].where((t) => t.isNotEmpty).join(' · ');
    final pistes = flux.where((f) => f['Type'] == 'Audio' && f['Index'] is int);
    if (pistes.isEmpty) {
      versions.add(
        _Version(source['Name']?.toString() ?? film.name, details, source: id),
      );
    }
    for (final piste in pistes) {
      versions.add(
        _Version(
          piste['DisplayTitle']?.toString() ??
              _codeLangue(piste['Language']) ??
              'Audio ${piste['Index']}',
          details,
          source: id,
          audio: piste['Index'] as int,
        ),
      );
    }
  }
  return versions;
}

class _ListeVersions extends StatelessWidget {
  final List<_Version> versions;

  const _ListeVersions({required this.versions});

  @override
  Widget build(BuildContext context) {
    final fiche = _Version(
      vjodText(
        context,
        fr: 'Sous-titres et autres choix',
        en: 'Subtitles and more',
        ru: 'Субтитры и другое',
        zh: '字幕及更多选项',
      ),
      vjodText(
        context,
        fr: 'Ouvre la fiche du film',
        en: 'Opens the film’s page',
        ru: 'Открывает страницу фильма',
        zh: '打开影片页面',
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final (i, v) in [...versions, fiche].indexed)
            ListTile(
              autofocus: i == 0,
              focusColor: vjodInk.withValues(alpha: 0.2),
              leading: Icon(
                v.source == null
                    ? Icons.subtitles_outlined
                    : Icons.play_arrow_rounded,
              ),
              title: Text(v.titre),
              subtitle: v.details.isEmpty ? null : Text(v.details),
              onTap: () => Navigator.of(context).pop(v),
            ),
        ],
      ),
    );
  }
}

/// « Ma liste de Noël » : tous les films de Noël du serveur pour ce profil.
class NoelListeScreen extends StatelessWidget {
  final List<AggregatedItem> films;

  const NoelListeScreen({super.key, required this.films});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: vjodPage,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, place) {
            final large = place.maxWidth >= 900;
            final s = (place.maxWidth / 1280).clamp(0.8, 1.6);
            final marge = large ? 58 * s : 16.0;
            final colonnes = (place.maxWidth / (large ? 185 * s : 130))
                .floor()
                .clamp(2, 8);
            const ecart = 18.0;
            final largeur =
                (place.maxWidth - 2 * marge - (colonnes - 1) * ecart) /
                colonnes;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(marge - 8, 20, marge, 6),
                  child: Row(
                    children: [
                      // Sur télé, la touche Retour suffit.
                      if (!PlatformDetection.isTV)
                        IconButton(
                          icon: const Icon(Icons.arrow_back_rounded),
                          color: vjodInk,
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          vjodText(
                            context,
                            fr: 'MA LISTE DE NOËL',
                            en: 'MY CHRISTMAS LIST',
                            ru: 'МОЙ РОЖДЕСТВЕНСКИЙ СПИСОК',
                            zh: '我的圣诞片单',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: vjodDisplay(36 * s, height: 1.25),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: EdgeInsets.fromLTRB(marge, 14, marge, 32),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: colonnes,
                      crossAxisSpacing: ecart,
                      mainAxisSpacing: 20,
                      mainAxisExtent:
                          largeur * 1.5 +
                          MediaQuery.textScalerOf(context).scale(44),
                    ),
                    itemCount: films.length,
                    itemBuilder: (context, i) =>
                        _Affiche(film: films[i], premier: i == 0),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Affiche extends StatelessWidget {
  final AggregatedItem film;
  final bool premier;

  const _Affiche({required this.film, required this.premier});

  @override
  Widget build(BuildContext context) {
    final tag = film.primaryImageTag;
    final sansImage = Container(
      color: vjodButton,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Text(
        film.name,
        textAlign: TextAlign.center,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: vjodInk),
      ),
    );
    void ouvrir() => unawaited(
      context.push(Destinations.item(film.id, serverId: film.serverId)),
    );
    return Semantics(
      button: true,
      child: VjodFocusable(
        autofocus: premier,
        onTap: ouvrir,
        onKeyEvent: (_, event) {
          if (!isActivateKey(event)) return KeyEventResult.ignored;
          ouvrir();
          return KeyEventResult.handled;
        },
        onFocusChange: (dessus) {
          if (dessus) Scrollable.ensureVisible(context, alignment: 0.4);
        },
        builder: (context, focused) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  boxShadow: vjodFocusRing(1, on: focused),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: tag == null
                      ? sansImage
                      : BoundedNetworkImage(
                          imageUrl: GetIt.instance<MediaServerClient>().imageApi
                              .getPrimaryImageUrl(
                                film.id,
                                maxWidth: 400,
                                tag: tag,
                              ),
                          maxWidth: 400,
                          errorBuilder: (_, _, _) => sansImage,
                        ),
                ),
              ),
            ),
            const SizedBox(height: 9),
            Flexible(
              child: Text(
                film.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: vjodInk.withValues(alpha: focused ? 1 : 0.75),
                  fontSize: 14,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
