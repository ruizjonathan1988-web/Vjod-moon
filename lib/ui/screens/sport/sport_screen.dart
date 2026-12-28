import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:server_core/server_core.dart';

import '../../widgets/vjod/vjod_section.dart';
import '../../../data/repositories/user_views_repository.dart';
import '../../../data/services/sport/match_catch_up.dart';
import '../../../data/services/sport/score_guard.dart';
import '../../../data/services/sport/sport_hub.dart';
import '../../../data/services/sport/sportarr_client.dart' as arr;
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_sports.dart' as tv;
import '../../../data/services/vjod/vjod_alerts.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/while_seen.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/offline_aware_image.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../settings/sport_config_screen.dart';
import '../vjod_tv/ma_tv_player_screen.dart';
import '../vjod_tv/ma_tv_sports_screen.dart';
import '../../../data/services/vjod/ma_tv_recordings.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../vjod_tv/ma_tv_widgets.dart' show maTvRoute;
import '../../navigation/tab_scroll_memory.dart';
import '../../../data/services/vjod/direct_hub.dart' show directReplayIsMatch;
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../vjod_tv/ma_tv_replay_screen.dart' show playReplay;

/// VJOD 5.33 — l'onglet « Sport », dans le style de Films : un grand titre,
/// les filtres, puis des rangées d'affiches.
/// - En direct : les matchs du jour de Ma TV, « Regarder » sur la chaîne ;
/// - Bientôt : les prochains événements des compétitions suivies (Sportarr) ;
/// - À revoir : ce que Sportarr a récupéré, dans la médiathèque Sport ;
/// - Mes compétitions, et la recherche pour en demander une nouvelle.
class SportScreen extends StatefulWidget {
  /// VJOD 5.53 : l'alerte « C'est parti » ouvre directement la chaîne du match.
  final String? watchEventId;

  const SportScreen({super.key, this.watchEventId});

  /// Un autre Ma TV pour les essais.
  @visibleForTesting
  static MaTvClient? clientForTest;

  @override
  State<SportScreen> createState() => _SportScreenState();
}

/// Un match récupéré, lu dans la médiathèque Sport de Jellyfin.
class _Replay {
  final String id;
  final String title;
  final String subtitle;
  final String? imageUrl;

  const _Replay({required this.id, required this.title, required this.subtitle, this.imageUrl});
}

/// Une alerte de match touchée : [covered] si un autre écran était déjà posé
/// sur Sport à ce moment-là, [opening] une fois sa chaîne demandée.
class _AlertWatch {
  _AlertWatch(this.id, {required this.covered});

  final String id;
  bool covered;
  bool opening = false;
}

const _liveRed = Color(0xFFE5484D);

class _SportScreenState extends State<SportScreen> {
  late final ScrollController _tabScroll = TabScrollMemory.controller('sport');
  late final arr.SportarrClient? _arr =
      GetIt.instance.isRegistered<arr.SportarrClient>() ? GetIt.instance<arr.SportarrClient>() : null;
  final MaTvClient _tv = SportScreen.clientForTest ?? MaTvClient();

  SportFilter _filter = SportFilter.all;

  List<tv.SportEvent> _live = const [];

  /// Tout ce que Ma TV donne, matchs terminés compris.
  List<tv.SportEvent> _day = const [];
  MaTvRecordings? _recs = MaTvRecorder.last;
  List<arr.SportEvent> _upcoming = const [];
  List<_Replay> _replays = const [];

  /// VJOD 5.40 : les matchs du replay télé (RMC Sport…), qui tombaient avant
  /// dans Films.
  List<ReplayItem> _tvReplays = const [];
  List<arr.SportLeague> _leagues = const [];
  bool _loading = true;

  /// Ma TV n'a pas donné les matchs du jour : à ne pas confondre avec une
  /// journée sans match.
  bool _liveFailed = false;

  /// Un des deux replays (Ma TV, médiathèque) n'a pas répondu.
  bool _tvReplaysFailed = false;
  bool _replaysFailed = false;

  /// « Réessayer » attend sa réponse : un second appui ne redemande rien.
  bool _retryingLive = false;
  bool _retryingReplays = false;

  /// Les demandes à Ma TV, et la dernière qui a abouti : l'échec d'une demande
  /// plus ancienne n'annonce plus de panne.
  int _liveAsked = 0;
  int _liveAnswered = 0;

  void _noteLiveFailure(int request) {
    // Sans Ma TV reliée, ce n'est pas une panne.
    if (!mounted || request < _liveAnswered || !_tv.isConfigured) return;
    setState(() => _liveFailed = true);
  }

  Future<void> _retryLive() async {
    if (_retryingLive) return;
    setState(() => _retryingLive = true);
    await _loadLive();
    if (!mounted) return;
    setState(() => _retryingLive = false);
    if (!_liveFailed) _keepFocus();
  }

  Future<void> _retryReplays() async {
    if (_retryingReplays) return;
    setState(() => _retryingReplays = true);
    await Future.wait([_loadReplays(), _loadTvReplays()]);
    if (!mounted) return;
    setState(() => _retryingReplays = false);
    if (!_replaysFailed && !_tvReplaysFailed) _keepFocus();
  }

  /// Le bouton « Réessayer » est parti avec la panne : la télécommande
  /// reprend au filtre choisi.
  void _keepFocus() {
    if (!PlatformDetection.isTV) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final now = FocusManager.instance.primaryFocus;
      if (now == null || now is FocusScopeNode) _filterFocus[_filter.index].requestFocus();
    });
  }

  /// À la télécommande, le filtre qui vient d'être choisi depuis une page
  /// vide : son bouton part avec elle.
  final _filterFocus = [for (final f in SportFilter.values) FocusNode(debugLabel: 'sport ${f.name}')];

  void _goTo(SportFilter filter) {
    setState(() => _filter = filter);
    if (PlatformDetection.isTV) _filterFocus[filter.index].requestFocus();
  }

  String? _error;
  tv.SportsChoices _choices = tv.SportsChoices.read();
  final _whileSeen = WhileSeen();

  // Recherche d'une compétition à demander.
  bool _searching = false;
  bool _searchBusy = false;
  String? _searchedFor;
  String? _searchError;
  List<arr.SportLeague> _results = const [];
  final _searchCtl = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchTvKey = GlobalKey<CustomTVTextFieldState>();

  bool get _arrReady => _arr?.isConfigured ?? false;

  @override
  void initState() {
    super.initState();
    _expectWatch(widget.watchEventId);
    unawaited(_loadAll());
    // Les scores bougent : « En direct » se relit chaque minute, tant que
    // l'onglet se voit.
    _whileSeen.every(const Duration(minutes: 1), _loadLive);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _whileSeen.follow(context);
  }

  @override
  void didUpdateWidget(SportScreen old) {
    super.didUpdateWidget(old);
    final want = widget.watchEventId;
    if (want != null && want != old.watchEventId) {
      _expectWatch(want);
      unawaited(_loadLive());
    }
  }

  @override
  void dispose() {
    for (final n in _filterFocus) {
      n.dispose();
    }
    _tabScroll.dispose();
    _whileSeen.dispose();
    _watchLimit?.cancel();
    _watchRetry?.cancel();
    _searchCtl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ── Chargement ───────────────────────────────────────────────────────

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await Future.wait([_loadLive(), _loadArr(), _loadReplays(), _loadTvReplays()]);
    if (mounted) setState(() => _loading = false);
  }

  /// L'alerte touchée, tant que son match n'est pas ouvert.
  _AlertWatch? _alert;
  Timer? _watchLimit;
  Timer? _watchRetry;

  /// Un film, le lecteur ou un autre écran est posé sur cette page.
  bool get _covered => !TickerMode.getValuesNotifier(context).value.enabled;

  /// Passé 20 secondes, on n'ouvre plus rien : la personne regarde peut-être
  /// déjà autre chose.
  void _expectWatch(String? id) {
    _dropWatch();
    _missed = null;
    if (id == null) return;
    final alert = _alert = _AlertWatch(id, covered: _covered);
    // L'alerte a pu fermer elle-même ce qui couvrait Sport : on le voit une
    // fois l'écran redessiné.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) alert.covered = _covered;
    });
    _watchLimit = Timer(const Duration(seconds: 20), () {
      if (_takeWatch(alert)) _sayRetry(id);
    });
  }

  void _sayRetry(String id, [String text = 'Ma TV ne répond pas pour le moment.']) => _say(
    text,
    action: SnackBarAction(
      label: 'Réessayer',
      onPressed: () {
        if (!mounted) return;
        _expectWatch(id);
        unawaited(_loadLive());
      },
    ),
  );

  /// L'alerte abandonnée parce que VJOD n'était plus devant : on le dit au
  /// retour.
  String? _missed;

  void _sayMissed() {
    final id = _missed;
    _missed = null;
    if (mounted && id != null) _sayRetry(id, 'Tu as quitté VJOD avant l’ouverture du match.');
  }

  /// Partie voir autre chose depuis : rien ne s'ouvre par-dessus. Mais une
  /// alerte touchée pendant qu'on regarde déjà quelque chose s'ouvre bien.
  bool _stillWanted(_AlertWatch a) =>
      mounted && identical(a, _alert) && (a.covered || !_covered);

  /// Clôt l'alerte ; vrai s'il faut encore y répondre. Rien ne s'ouvre quand
  /// l'appli n'est plus devant.
  bool _takeWatch(_AlertWatch a) {
    final wanted = _stillWanted(a);
    if (identical(a, _alert)) _dropWatch();
    if (!wanted || SchedulerBinding.instance.framesEnabled) return wanted;
    _missed = a.id;
    _whileSeen.run(_sayMissed);
    return false;
  }

  void _dropWatch() {
    _alert = null;
    _watchLimit?.cancel();
    _watchRetry?.cancel();
  }

  void _retryWatch() {
    final alert = _alert;
    if (!mounted || alert == null || alert.opening) return;
    _watchRetry?.cancel();
    _watchRetry = Timer(const Duration(seconds: 5), () => unawaited(_loadLive()));
  }

  Future<void> _loadLive() async {
    final request = ++_liveAsked;
    final c = tv.SportsChoices.read();
    // En même temps que les matchs : leurs scores dépendent de cette liste.
    final recordings = _loadRecordings();
    try {
      final data = await _tv.sports(kinds: c.kinds, teams: tv.sportServerTeams(c.teams, c.reminders), limit: 120);
      if (data == null) {
        _noteLiveFailure(request);
        return _retryWatch();
      }
      if (request > _liveAnswered) _liveAnswered = request;
      // Au premier affichage, un instant pour elle ; ensuite les scores restent
      // cachés jusqu'à sa réponse.
      if (_recs == null) await recordings.timeout(const Duration(seconds: 2), onTimeout: () {});
      if (!mounted) return;
      setState(() {
        _choices = c;
        _day = data.events;
        _live = sportLiveRow(data.events, DateTime.now());
        // En même temps que les matchs : sinon « Pas de match » passerait.
        _liveFailed = false;
      });
      final alert = _alert;
      if (alert != null && !alert.opening) {
        final e = data.events.where((e) => e.id == alert.id && e.channels.isNotEmpty).firstOrNull;
        if (!_stillWanted(alert) || !SchedulerBinding.instance.framesEnabled) {
          _takeWatch(alert);
        } else if (e == null) {
          _dropWatch();
          _say('Ma TV n’a plus de chaîne pour ce match.');
        } else {
          alert.opening = true;
          unawaited(_watchChannel(e, alert: alert));
        }
      }
      await recordings;
    } catch (e) {
      debugPrint('[Sport] Ma TV: $e');
      _noteLiveFailure(request);
      _retryWatch();
    }
  }

  /// Ce que la seedbox va enregistrer, pour le point rouge des cartes.
  Future<void> _loadRecordings() async {
    final r = await MaTvRecorder().list();
    if (mounted && r != null) setState(() => _recs = r);
  }

  MaTvRecording? _recordingOf(tv.SportEvent e) => sportRecordingOf(e, _recs, day: _day);

  bool _recorded(tv.SportEvent e) => _recordingOf(e) != null;

  /// « prévu », ou « en cours » quand la seedbox a commencé.
  String _recordedText(tv.SportEvent e) =>
      _recordingOf(e)?.recording ?? false ? 'Enregistrement en cours' : 'Enregistrement prévu';

  Future<void> _loadArr() async {
    final client = _arr;
    if (client == null || !client.isConfigured) return;
    try {
      final results = await Future.wait([client.library(), client.upcoming()]);
      if (!mounted) return;
      setState(() {
        _leagues = results[0] as List<arr.SportLeague>;
        _upcoming = sportUpcomingRow(results[1] as List<arr.SportEvent>, DateTime.now());
        // Sportarr répond : la panne affichée avant n'est plus vraie.
        _error = null;
      });
    } on arr.SportException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadTvReplays() async {
    if (!MaTvClient().isConfigured) return;
    try {
      final page = await MaTvReplay().page();
      if (mounted) setState(() => _tvReplaysFailed = page == null);
      if (page == null) return;
      final seen = <String>{};
      final list = <ReplayItem>[
        for (final e in [...page.hero, for (final r in page.rows) ...r.items])
          if (directReplayIsMatch(e) && seen.add(e.id)) e,
      ]..sort((a, b) => (b.aired ?? DateTime(0)).compareTo(a.aired ?? DateTime(0)));
      final names = {for (final c in page.channels) c.chan: c.name};
      if (mounted) {
        setState(() {
          _tvReplays = list.take(20).toList();
          _tvReplayNames = names;
        });
      }
    } catch (e) {
      debugPrint('[Sport] replay télé: $e');
      if (mounted) setState(() => _tvReplaysFailed = true);
    }
  }

  Map<String, String> _tvReplayNames = const {};

  Future<void> _loadReplays() async {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<MediaServerClient>() || !getIt.isRegistered<UserViewsRepository>()) return;
    try {
      final libs = await getIt<UserViewsRepository>().getUserViews();
      final lib = libs.where((l) => isSportLibraryName(l.name)).firstOrNull;
      if (lib == null) {
        if (mounted) setState(() => _replaysFailed = false);
        return;
      }
      final client = getIt<MediaServerClient>();
      final res = await client.itemsApi.getItems(
        parentId: lib.id,
        includeItemTypes: const ['Episode', 'Movie', 'Video'],
        sortBy: 'DateCreated',
        sortOrder: 'Descending',
        recursive: true,
        limit: 40,
        enableTotalRecordCount: false,
        enableImageTypes: 'Primary,Thumb,Backdrop',
      );
      final items = (res['Items'] as List? ?? const []).whereType<Map>();
      final list = <_Replay>[];
      for (final raw in items) {
        final m = Map<String, dynamic>.from(raw);
        final id = m['Id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final series = m['SeriesName']?.toString();
        final name = m['Name']?.toString() ?? '';
        list.add(_Replay(
          id: id,
          title: name,
          subtitle: series ?? '',
          imageUrl: _replayImage(client, m),
        ));
      }
      if (mounted) {
        setState(() {
          _replays = list;
          _replaysFailed = false;
        });
      }
    } catch (e) {
      debugPrint('[Sport] médiathèque Sport: $e');
      if (mounted) setState(() => _replaysFailed = true);
    }
  }

  /// L'image d'un match récupéré : la sienne, sinon celle de la compétition.
  String? _replayImage(MediaServerClient client, Map<String, dynamic> m) {
    final id = m['Id'].toString();
    final tags = m['ImageTags'];
    final primary = tags is Map ? tags['Primary']?.toString() : null;
    if (primary != null) return client.imageApi.getPrimaryImageUrl(id, maxWidth: 520, tag: primary);
    final thumbId = m['ParentThumbItemId']?.toString();
    if (thumbId != null) {
      return client.imageApi.getThumbImageUrl(thumbId, maxWidth: 520, tag: m['ParentThumbImageTag']?.toString());
    }
    final backdropId = m['ParentBackdropItemId']?.toString();
    final backdrops = m['ParentBackdropImageTags'];
    if (backdropId != null && backdrops is List && backdrops.isNotEmpty) {
      return client.imageApi.getBackdropImageUrl(backdropId, maxWidth: 520, tag: backdrops.first.toString());
    }
    final seriesId = m['SeriesId']?.toString();
    final seriesTag = m['SeriesPrimaryImageTag']?.toString();
    if (seriesId != null && seriesTag != null) {
      return client.imageApi.getPrimaryImageUrl(seriesId, maxWidth: 360, tag: seriesTag);
    }
    return null;
  }

  // ── Actions ──────────────────────────────────────────────────────────

  void _say(String text, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        action: action,
        // Un message avec bouton resterait sinon affiché sans fin.
        persist: false,
        duration: Duration(seconds: action == null ? 4 : 8),
      ));
  }

  /// VJOD 5.37 : enregistrer un match sur sa chaîne (ou annuler s'il est
  /// déjà prévu). La seedbox enregistre (télé éteinte comprise), de 5
  /// minutes avant le coup d'envoi jusqu'à la fin prévue du sport.
  Future<void> _recordMatch(tv.SportEvent e) async {
    if (e.channels.isEmpty) return;
    final recorder = MaTvRecorder();
    final known = _recordingOf(e);
    final title = sportRecordTitle(e);
    String msg;
    if (known != null) {
      // Déjà commencé, ou pas demandé depuis Sport : on dit ce qui s'arrête.
      // La liste a jusqu'à une minute de retard : l'heure compte aussi.
      final running = known.recording || !known.start.isAfter(DateTime.now());
      if ((running || known.title != title) && !await _confirmStop(known, running: running)) return;
      msg = await recorder.remove(known.id) ? 'Enregistrement annulé.' : 'Ma TV ne répond pas pour le moment.';
    } else {
      final now = DateTime.now();
      final start = e.live ? now : e.start.subtract(const Duration(minutes: 5));
      final err = await recorder.add(
        channelId: e.channels.first.id,
        start: start,
        end: sportRecordEnd(e, now),
        title: title,
        subtitle: e.competition,
      );
      msg = err ?? (e.live
          ? 'Enregistrement en cours de $title (même télé éteinte).'
          : 'Enregistrement prévu : $title, ${sportWhen(e.start, DateTime.now())}.');
    }
    if (!mounted) return;
    _say(msg);
    await _loadRecordings();
  }

  Future<bool> _confirmStop(MaTvRecording r, {required bool running}) async {
    final choice = await showVjodActionSheet(
      context,
      title: running ? 'Arrêter l’enregistrement ?' : 'Annuler l’enregistrement ?',
      subtitle: [
        r.title,
        r.channelName,
        if (running) 'ce qui est déjà enregistré sera perdu',
      ].where((x) => x.isNotEmpty).join(' · '),
      actions: [
        const VjodSheetAction('keep', Icons.fiber_manual_record_rounded, 'Continuer l’enregistrement', accent: true),
        VjodSheetAction('stop', Icons.close_rounded, running ? 'Arrêter et effacer' : 'Annuler'),
      ],
    );
    return mounted && choice == 'stop';
  }

  /// VJOD 5.38 : la fiche d'un match, la même que partout dans VJOD :
  /// regarder, enregistrer, être prévenu, suivre les équipes et la
  /// compétition.
  Future<void> _matchSheet(tv.SportEvent e) async {
    final recorded = _recorded(e);
    final reminded = _choices.reminders.contains(e.id);
    bool follows(String key) => _choices.teams.any((t) => t.toLowerCase() == key.toLowerCase());
    final league = tv.sportFollowKey(tv.SportFollowKind.league, e.competition);
    final choice = await showVjodActionSheet(
      context,
      title: e.away.isEmpty ? e.home : '${e.home} – ${e.away}',
      subtitle: [
        e.live ? 'En direct' : sportWhen(e.start, DateTime.now()),
        if (e.competition.isNotEmpty) e.competition,
        if (e.channels.isNotEmpty) e.channels.first.name,
      ].join(' · '),
      actions: [
        if (e.channels.isNotEmpty)
          VjodSheetAction('watch', Icons.play_arrow_rounded, e.live ? 'Regarder' : 'Regarder la chaîne maintenant', accent: e.live),
        if (!kIsWeb && e.channels.isNotEmpty && canCatchUp(live: e.live, start: e.start, now: DateTime.now()))
          const VjodSheetAction('late', Icons.fast_forward_rounded, 'Rattraper le match en accéléré'),
        if (e.channels.isNotEmpty)
          VjodSheetAction('rec', Icons.fiber_manual_record_rounded,
              recorded ? 'Annuler l’enregistrement' : 'Enregistrer le match', accent: !recorded),
        if (!e.live)
          VjodSheetAction('remind', reminded ? Icons.notifications_off_outlined : Icons.notifications_none_rounded,
              reminded ? 'Ne plus me prévenir' : 'Me prévenir au coup d’envoi'),
        for (final side in [e.home, e.away])
          if (side.trim().isNotEmpty)
            VjodSheetAction('team:$side', follows(side) ? Icons.star_rounded : Icons.star_border_rounded,
                follows(side) ? 'Ne plus suivre $side' : 'Suivre $side'),
        if (e.competition.trim().isNotEmpty)
          VjodSheetAction('league', follows(league) ? Icons.emoji_events : Icons.emoji_events_outlined,
              follows(league) ? 'Ne plus suivre ${e.competition}' : 'Suivre ${e.competition}'),
        if (e.hidden) const VjodSheetAction('score', Icons.visibility_outlined, 'Voir le score'),
        if (e.channels.isEmpty)
          const VjodSheetAction('all', Icons.sports_soccer_rounded, 'Chercher la chaîne dans les matchs du jour'),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'watch':
        await _watchChannel(e);
      case 'late':
        await _watchChannel(e, fromKickOff: true);
      case 'rec':
        await _recordMatch(e);
      case 'remind':
        await _remind(e);
      case 'league':
        await _toggleTeam(league);
      case 'score':
        await _showScore(e);
      case 'all':
        await _openTvSports();
      default:
        if (choice.startsWith('team:')) await _toggleTeam(choice.substring(5));
    }
  }

  /// « Voir le score » d'un match enregistré pas encore vu.
  Future<void> _showScore(tv.SportEvent e) async {
    await ScoreGuard.showScore(e);
    if (!mounted) return;
    setState(() {});
    final score = _live.where((x) => x.id == e.id).firstOrNull?.scoreText ?? '';
    _say(score.isEmpty ? 'Pas encore de score pour ce match.' : '${e.home} $score ${e.away}');
  }

  /// Un match du jour : il se regarde sur sa chaîne ; sans chaîne, on est
  /// prévenu au coup d'envoi, ou l'on cherche la chaîne dans TV › Sports.
  Future<void> _openLive(tv.SportEvent e) async {
    if (e.channels.isEmpty) return _matchSheet(e);
    // Pas encore commencé : la fiche du match (enregistrer, regarder la
    // chaîne, être prévenu, suivre).
    if (!e.live) return _matchSheet(e);
    return _watchChannel(e);
  }

  /// « Me prévenir » de la Une : au coup d'envoi, une alerte.
  Future<void> _remind(tv.SportEvent e) async {
    final was = _choices.reminders.contains(e.id);
    await tv.SportsChoices.toggleReminder(e.id, event: e);
    if (!mounted) return;
    setState(() => _choices = tv.SportsChoices.read());
    if (!was && await _phoneSilent()) return;
    _say(was ? 'Tu ne seras plus prévenu.' : 'Tu seras prévenu au coup d’envoi de ${e.home} – ${e.away}.');
  }

  /// Vrai, et dit pourquoi, quand le téléphone refuse les alertes de VJOD :
  /// ne pas promettre une alerte qui ne sonnera pas.
  Future<bool> _phoneSilent() async {
    if (await VjodAlerts.phoneRings(ask: true) || !mounted) return !mounted;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text(VjodAlerts.phoneSilentText),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(label: 'Réglages', onPressed: () => unawaited(openAppSettings())),
      ));
    return true;
  }

  Future<void> _watchChannel(tv.SportEvent e, {bool fromKickOff = false, _AlertWatch? alert}) async {
    final chans = await _tv.channelsByIds([for (final c in e.channels) c.id]);
    if (!mounted) return;
    if (alert != null && !_takeWatch(alert)) return;
    if (chans == null || chans.isEmpty) {
      alert == null ? _say('Ma TV ne répond pas pour le moment.') : _sayRetry(alert.id);
      return;
    }
    var index = sportBestChannel(chans, e.channels.first.id, [e.home, e.away, e.competition]);
    if (fromKickOff) {
      // VJOD 5.78 : la chaîne dont la seedbox a gardé le coup d'envoi
      // (regardée ou enregistrée depuis le début) passe devant.
      final kept = await Future.wait([for (final c in chans) _tv.shiftInfo(c)]);
      if (!mounted) return;
      bool holds(int i) => kept[i]?.holds(e.start) ?? false;
      if (!holds(index)) {
        final other = [for (var i = 0; i < chans.length; i++) if (holds(i)) i].firstOrNull;
        if (other != null) index = other;
      }
    }
    await _play(chans, index, catchUp: fromKickOff ? e : null);
  }

  Future<void> _play(List<MaTvChannel> chans, int index, {tv.SportEvent? catchUp}) async {
    await Navigator.of(context, rootNavigator: true).push(
      maTvRoute<void>(
        (_) => MaTvPlayerScreen(
          channels: chans,
          startIndex: index,
          categoryId: 'sports',
          categoryLabel: 'Sport',
          catchUp: catchUp,
        ),
      ),
    );
    if (mounted) unawaited(_loadLive());
  }

  /// Tous les matchs du jour, avec les cotes, les équipes suivies et les
  /// réglages : l'écran Sports de la TV.
  Future<void> _openTvSports() async {
    final pick = await Navigator.of(context, rootNavigator: true).push<MaTvSportsPick>(
      maTvRoute((_) => const MaTvSportsScreen()),
    );
    if (!mounted) return;
    setState(() => _choices = tv.SportsChoices.read());
    if (pick != null) await _play(pick.channels, pick.index);
  }

  void _openUpcoming(arr.SportEvent e) {
    _say('${e.title} arrivera tout seul dans « À revoir » après l’événement.');
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SportConfigScreen()));
    if (!mounted) return;
    setState(() {});
    unawaited(_loadArr());
  }

  Future<void> _openLeague(arr.SportLeague league) async {
    final client = _arr;
    if (client == null) return;
    final requested = await showDialog<bool>(
      context: context,
      builder: (context) => _LeagueSheet(league: league, client: client),
    );
    if (requested == true && mounted) {
      _say('${league.name} est demandée : ses prochains événements arriveront tout seuls.');
      await _loadArr();
      final q = _searchedFor;
      if (q != null) unawaited(_search(q));
    }
  }

  // ── Recherche ────────────────────────────────────────────────────────

  void _toggleSearch() {
    if (_searching) {
      _searchCtl.clear();
      setState(() {
        _searching = false;
        _searchBusy = false;
        _searchedFor = null;
        _searchError = null;
        _results = const [];
      });
      return;
    }
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _searchFocus.requestFocus();
      if (PlatformDetection.isTV) _searchTvKey.currentState?.openKeyboard();
    });
  }

  Future<void> _search(String text) async {
    final client = _arr;
    final q = text.trim();
    if (client == null || q.length < 2) return;
    setState(() {
      _searchBusy = true;
      _searchError = null;
      // Les résultats d'avant ne passent pas sous un autre mot.
      if (q != _searchedFor) _results = const [];
      _searchedFor = q;
    });
    try {
      final found = await client.search(q, library: _leagues);
      // Une réponse lente n'écrase pas une recherche plus récente.
      if (mounted && q == _searchedFor) setState(() => _results = found);
    } on arr.SportException catch (e) {
      if (mounted && q == _searchedFor) setState(() => _searchError = e.message);
    } finally {
      if (mounted && q == _searchedFor) setState(() => _searchBusy = false);
    }
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (!PlatformDetection.isTV || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.select) {
      _searchTvKey.currentState?.openKeyboard();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Affichage ────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.sport,
        child: VjodSectionPage(VjodSection.sport, child: Builder(builder: _buildBody)),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final width = MediaQuery.sizeOf(context).width;
    final s = isMobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
    final navbarIsTop = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0)) : 0.0;
    final left = isMobile ? 16.0 : 64 * s;
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 16 * s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20 * s,
        runSpacing: 10,
        children: [
          Text('SPORT', style: vjodDisplay(48 * s)),
          if (_arrReady)
            VjodRoundButton(
              size: 48 * s.clamp(0.8, 1.2),
              scale: s,
              background: _searching ? vjodInk.withValues(alpha: 0.18) : Colors.white,
              semanticLabel: _searching ? 'Fermer la recherche' : 'Demander une compétition',
              onTap: _toggleSearch,
              child: Icon(
                _searching ? Icons.close_rounded : Icons.search_rounded,
                color: _searching ? vjodInk : const Color(0xFF141414),
                size: 26 * s.clamp(0.8, 1.2),
              ),
            ),
          if (_searching) _searchField(s),
          if (!_searching)
            VjodSegmented(
              scale: s,
              options: const ['Tout', 'En direct', 'Bientôt', 'À revoir', 'Mes suivis'],
              selected: _filter.index,
              focusNodes: _filterFocus,
              onSelect: (i) => setState(() => _filter = SportFilter.values[i]),
            ),
          VjodFocusable(
            onTap: _openSettings,
            builder: (context, focused) => VjodButton(
              label: _arrReady ? 'Sportarr' : 'Relier Sportarr',
              icon: _arrReady ? Icons.tune_rounded : Icons.link_rounded,
              compact: true,
              ringed: focused,
              scale: s,
              onTap: _openSettings,
            ),
          ),
          if (!_searching)
            Text(
              'Tout le sport : les matchs en direct, ceux qui arrivent, ceux à revoir et tes compétitions.',
              style: TextStyle(color: vjodInk.withValues(alpha: 0.55), fontSize: 17 * s),
            ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadAll,
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth - 2 * left;
                return ListView(
                  controller: _tabScroll,
                  padding: EdgeInsets.fromLTRB(left, 0, left, 40),
                  children: _searching ? _searchContent(s, wide) : _hubContent(s, wide),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _searchField(double s) {
    const hint = 'Une compétition : Ligue 1, UFC, F1…';
    final big = (PlatformDetection.isTV ? 28.0 : 22.0) * s.clamp(0.85, 1.2);
    final style = TextStyle(color: vjodInk, fontSize: big, fontWeight: FontWeight.w600);
    final hintStyle = TextStyle(color: vjodInk.withValues(alpha: 0.55), fontSize: big * 0.75);
    final icon = Icon(Icons.search_rounded, color: vjodInk, size: big);
    final height = big * 2.4;
    return SizedBox(
      width: (480 * s).clamp(260.0, 600.0),
      height: height,
      child: PlatformDetection.isTV
          ? Focus(
              focusNode: _searchFocus,
              onKeyEvent: _onSearchKey,
              child: ListenableBuilder(
                listenable: _searchFocus,
                builder: (context, _) => CustomTVTextField(
                  key: _searchTvKey,
                  controller: _searchCtl,
                  isFocused: _searchFocus.hasFocus,
                  inputPurpose: InputPurpose.search,
                  preferSystemIme: GetIt.instance<UserPreferences>().get(UserPreferences.preferSystemImeKeyboard),
                  hint: hint,
                  textStyle: style,
                  hintStyle: hintStyle,
                  prefixIcon: icon,
                  filled: true,
                  fillColor: AppColorScheme.surfaceVariant,
                  borderRadius: height / 2,
                  focusedBorderColor: vjodInk,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  popParentOnKeyboardClose: false,
                  onFieldSubmitted: (v) => unawaited(_search(v)),
                ),
              ),
            )
          : TextField(
              controller: _searchCtl,
              focusNode: _searchFocus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (v) => unawaited(_search(v)),
              style: style,
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: hintStyle,
                prefixIcon: icon,
                filled: true,
                fillColor: AppColorScheme.surfaceVariant,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(height / 2),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
    );
  }

  /// Le titre d'une section et sa panne, en un seul élément de la liste : les
  /// cartes d'après ne changent pas de rang quand la panne arrive ou s'en va,
  /// et gardent la sélection.
  Widget _sectionOr(String title, double s, Widget? failure) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _section(title, s),
      if (failure != null) Padding(padding: EdgeInsets.symmetric(vertical: 8 * s), child: failure),
    ],
  );

  Widget _section(String title, double s) => Padding(
    padding: EdgeInsets.only(top: 24 * s, bottom: 10 * s),
    child: Text(title, style: TextStyle(color: vjodInk, fontSize: 22 * s, fontWeight: FontWeight.w700)),
  );

  Widget _note(String text, double s) => Padding(
    padding: EdgeInsets.only(top: 8 * s, bottom: 8 * s),
    child: Text(text, style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16 * s)),
  );

  /// Une rangée qui défile de côté sous « Tout », une grille sous un filtre.
  /// La grille est donnée ligne par ligne : la page ne construit que celles
  /// qu'on approche. [width] : la largeur d'une carte, [last] celle de la
  /// dernière si elle diffère ; [wide] : la place.
  List<Widget> _cards(
    List<Widget> cards,
    double height,
    double s, {
    required bool row,
    required double width,
    double? last,
    required double wide,
  }) {
    final gap = 15 * s;
    if (!row) {
      final widths = [for (final (i, _) in cards.indexed) i == cards.length - 1 ? last ?? width : width];
      final out = <Widget>[];
      var from = 0;
      for (final count in sportCardLines(widths, wide, gap)) {
        out.add(Padding(
          padding: EdgeInsets.only(top: from == 0 ? 0 : 18 * s),
          child: Wrap(spacing: gap, runSpacing: 18 * s, children: cards.sublist(from, from + count)),
        ));
        from += count;
      }
      return out;
    }
    return [SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: cards.length,
        separatorBuilder: (_, _) => SizedBox(width: gap),
        itemBuilder: (context, i) => cards[i],
      ),
    )];
  }

  List<Widget> _searchContent(double s, double wide) {
    final q = _searchedFor;
    if (_searchBusy) {
      return [Padding(padding: EdgeInsets.only(top: 24 * s), child: const Align(alignment: Alignment.centerLeft, child: CircularProgressIndicator()))];
    }
    final note = sportSearchNote(query: q, error: _searchError, found: _results.isNotEmpty);
    return [
      if (note != null) _note(note, s),
      if (_results.isNotEmpty) ...[
        _section('Compétitions', s),
        ..._cards(
          [for (final l in _results) _leagueCard(l, s, autofocus: false)],
          0,
          s,
          row: false,
          width: 165 * s,
          wide: wide,
        ),
      ],
    ];
  }

  List<Widget> _hubContent(double s, double wide) {
    final all = _filter == SportFilter.all;
    final out = <Widget>[];
    var focusGiven = false;
    bool takeFocus() {
      if (focusGiven || !PlatformDetection.isTV) return false;
      focusGiven = true;
      return true;
    }

    final wideW = 300 * s;
    final wideH = wideW * 9 / 16 + 62 * s;
    final posterW = 165 * s;
    final posterH = posterW * 1.5 + 52 * s;

    if (_error != null) out.add(_note(_error!, s));
    if (_loading && _live.isEmpty && _upcoming.isEmpty && _replays.isEmpty && _tvReplays.isEmpty && _leagues.isEmpty) {
      out.add(Padding(padding: EdgeInsets.only(top: 24 * s), child: const Align(alignment: Alignment.centerLeft, child: CircularProgressIndicator())));
      return out;
    }

    // VJOD 5.77 : un match enregistré et pas encore vu n'a plus de score.
    final guard = ScoreGuard.read(recordings: _recs);
    final live = [for (final e in _live) guard.safe(e)];

    // La Une : un match à la fois, proposé, jamais lancé tout seul.
    final hero = all ? sportHeroPick(live, _choices.teams) : null;
    if (hero != null) out.add(_hero(hero, s, autofocus: takeFocus()));

    if (all || _filter == SportFilter.live) {
      out.add(
        _sectionOr(
          'En direct et aujourd’hui',
          s,
          _liveFailed
              ? VjodRetry(
                  art: _live.isEmpty && !all ? VjodEmptyArt.server : null,
                  title: _live.isEmpty && !all ? 'Ma TV ne répond pas' : null,
                  message: _retryingLive
                      ? 'Nouvel essai…'
                      : _live.isEmpty
                      ? 'Ma TV n’a pas donné les matchs du jour.'
                      : 'Ma TV ne répond plus : ces matchs ne sont peut-être plus à jour.',
                  alignment: CrossAxisAlignment.start,
                  scale: s,
                  onRetry: () => unawaited(_retryLive()),
                )
              : null,
        ),
      );
      final now = DateTime.now();
      final cards = <Widget>[
        for (final e in live)
          _WideCard(
            width: wideW,
            scale: s,
            autofocus: takeFocus(),
            dot: e.live || _recorded(e) ? _liveRed : AppColorScheme.statusRequested,
            status: _recorded(e) ? '⏺ ${_recordedText(e)} · ${sportLiveLine(e, now)}' : sportLiveLine(e, now),
            title: '${e.home} – ${e.away}',
            art: _MatchArt(event: e, scale: s),
            onTap: () => unawaited(_matchSheet(e)),
          ),
        _MoreCard(
          width: wideW * 0.6,
          height: wideW * 9 / 16,
          scale: s,
          label: 'Tous les matchs du jour',
          icon: Icons.sports_soccer_rounded,
          onTap: () => unawaited(_openTvSports()),
        ),
      ];
      if (_live.isEmpty && !_liveFailed) {
        out.add(
          all
              ? _note('Aucun match aujourd’hui dans les sports que tu suis.', s)
              : VjodEmpty(
                  art: VjodEmptyArt.sport,
                  title: 'Pas de match aujourd’hui',
                  message: 'Aucun match dans les sports que tu suis.',
                  action: 'Matchs à revoir',
                  icon: Icons.replay_rounded,
                  scale: s,
                  onAction: () => _goTo(SportFilter.replay),
                ),
        );
      }
      out.addAll(_cards(cards, wideH, s, row: all, width: wideW, last: wideW * 0.6, wide: wide));
    }

    if (all || _filter == SportFilter.upcoming) {
      if (_upcoming.isNotEmpty || !all) out.add(_section('Bientôt', s));
      if (!_arrReady && !all) {
        out.add(_note('Relie Sportarr pour voir les prochains événements de tes compétitions.', s));
      } else if (_upcoming.isEmpty && !all) {
        out.add(_note('Rien de prévu pour l’instant dans tes compétitions.', s));
      } else if (_upcoming.isNotEmpty) {
        final now = DateTime.now();
        out.addAll(_cards([
          for (final e in _upcoming.take(all ? 20 : 60))
            _WideCard(
              width: wideW,
              scale: s,
              autofocus: takeFocus(),
              imageUrl: e.imageUrl,
              dot: AppColorScheme.statusRequested,
              status: [sportWhen(e.date, now), ?e.leagueName].join(' · '),
              title: e.title,
              onTap: () => _openUpcoming(e),
            ),
        ], wideH, s, row: all, width: wideW, wide: wide));
      }
    }

    if (all || _filter == SportFilter.replay) {
      final any = _replays.isNotEmpty || _tvReplays.isNotEmpty;
      final failed = _replaysFailed || _tvReplaysFailed;
      if (any || !all || failed) {
        out.add(
          _sectionOr(
            'À revoir',
            s,
            failed
                ? VjodRetry(
                    message: _retryingReplays
                        ? 'Nouvel essai…'
                        : any
                        ? 'Certains matchs à revoir n’ont pas pu être chargés.'
                        : 'Les matchs à revoir n’ont pas pu être chargés.',
                    alignment: CrossAxisAlignment.start,
                    scale: s,
                    onRetry: () => unawaited(_retryReplays()),
                  )
                : null,
          ),
        );
      }
      if (!any && failed) {
        // La panne est dite : pas de « rien encore ».
      } else if (!any && !all) {
        out.add(_note('Les matchs récupérés par Sportarr arriveront ici.', s));
      } else if (any) {
        out.addAll(_cards([
          for (final r in _replays)
            _WideCard(
              width: wideW,
              scale: s,
              autofocus: takeFocus(),
              imageUrl: r.imageUrl,
              dot: AppColorScheme.statusAvailable,
              status: r.subtitle.isEmpty ? 'Prêt' : 'Prêt · ${r.subtitle}',
              title: guard.on ? titleWithoutScore(r.title) : r.title,
              onTap: () => context.push(Destinations.item(r.id)),
            ),
          for (final e in _tvReplays)
            _WideCard(
              width: wideW,
              scale: s,
              autofocus: takeFocus(),
              imageUrl: e.image.isEmpty ? null : e.image,
              dot: AppColorScheme.statusAvailable,
              status: ['Replay', _tvReplayNames[e.chan] ?? e.chan, if (e.dayLabel.isNotEmpty) e.dayLabel].join(' · '),
              title: e.show,
              onTap: () => unawaited(playReplay(context, e)),
            ),
        ], wideH, s, row: all, width: wideW, wide: wide));
      }
    }

    if (all || _filter == SportFilter.mine) {
      // VJOD 5.37 : suivre une équipe, une compétition ou un joueur : ses
      // matchs passent en premier, dans la Une, et sur l'Accueil (« Sport en
      // direct ») pendant qu'ils se jouent. « Choisir » ouvre tout le choix.
      final suggestions = sportTeamSuggestions(_live, _choices.teams, limit: 6);
      out.add(_section('Mes suivis', s));
      out.add(Wrap(
        spacing: 10 * s,
        runSpacing: 10 * s,
        children: [
          _chooseChip(s),
          for (final t in _choices.teams) _teamChip(t, followed: true, s: s),
          for (final t in suggestions) _teamChip(t, followed: false, s: s),
        ],
      ));
      out.add(_section('Mes compétitions', s));
      if (!_arrReady) {
        out.add(_note('Relie Sportarr (bouton en haut) pour suivre des compétitions.', s));
      } else if (_leagues.isEmpty) {
        out.add(_note('Aucune compétition suivie. Appuie sur la loupe pour en demander une.', s));
      } else {
        out.addAll(_cards([
          for (final l in _leagues) _leagueCard(l, s, autofocus: takeFocus()),
        ], posterH, s, row: all, width: posterW, wide: wide));
      }
    }
    return out;
  }

  Widget _chooseChip(double s) => VjodFocusable(
    onTap: () => unawaited(_openFollowPicker()),
    builder: (context, focused) => AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: 46 * s,
      padding: EdgeInsets.symmetric(horizontal: 18 * s),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: focused ? vjodInk : vjodRed,
        borderRadius: BorderRadius.circular(999),
        boxShadow: vjodFocusRing(s, on: focused),
      ),
      child: Text(
        '+ Choisir équipes, compétitions, joueurs',
        style: TextStyle(color: focused ? vjodPage : Colors.white, fontSize: 17 * s, fontWeight: FontWeight.w700),
      ),
    ),
  );

  Future<void> _openFollowPicker() async {
    final sides = sportTeamSuggestions(_live, const [], limit: 200);
    final competitions = <String>{
      for (final e in _live) if (e.competition.trim().isNotEmpty) e.competition.trim(),
      for (final l in _leagues) l.name,
    }.toList()..sort();
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: vjodPage,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FollowPicker(sides: sides, competitions: competitions),
    );
    if (!mounted) return;
    setState(() => _choices = tv.SportsChoices.read());
    unawaited(_loadLive());
  }

  Widget _teamChip(String team, {required bool followed, required double s}) => VjodFocusable(
    onTap: () => unawaited(_toggleTeam(team)),
    builder: (context, focused) => AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: 46 * s,
      padding: EdgeInsets.symmetric(horizontal: 18 * s),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: followed || focused ? vjodInk : vjodButton,
        borderRadius: BorderRadius.circular(999),
        boxShadow: vjodFocusRing(s, on: focused),
      ),
      child: Text(
        '${followed ? '✓' : '+'} ${switch (tv.sportFollowKind(team)) {
          tv.SportFollowKind.league => '🏆 ',
          tv.SportFollowKind.player => '👤 ',
          tv.SportFollowKind.team => '',
        }}${tv.sportFollowLabel(team)}',
        style: TextStyle(color: followed || focused ? vjodPage : vjodInk, fontSize: 17 * s, fontWeight: FontWeight.w700),
      ),
    ),
  );

  Future<void> _toggleTeam(String team) async {
    final was = _choices.teams.any((t) => t.toLowerCase() == team.toLowerCase());
    await tv.SportsChoices.toggleTeam(team);
    if (!mounted) return;
    setState(() => _choices = tv.SportsChoices.read());
    if (!was && await _phoneSilent()) return;
    final name = tv.sportFollowLabel(team);
    _say(was ? 'Tu ne suis plus $name.' : 'Tu suis $name : ses matchs passent en premier.');
  }

  /// La Une : le match du moment, en grand, avec un seul bouton évident.
  Widget _hero(tv.SportEvent e, double s, {required bool autofocus}) {
    final reminded = _choices.reminders.contains(e.id);
    final chan = e.channels.isEmpty ? '' : e.channels.first.name;
    final tag = e.live
        ? ['● EN DIRECT', if (e.clockText.isNotEmpty && e.clockText.toLowerCase() != 'en direct') e.clockText, if (chan.isNotEmpty) chan.toUpperCase()].join(' · ')
        : [sportWhen(e.start, DateTime.now()).toUpperCase(), if (chan.isNotEmpty) chan.toUpperCase()].join(' · ');
    final title = [e.away.isEmpty ? e.home : '${e.home} – ${e.away}', if (e.live && e.scoreText.isNotEmpty) e.scoreText].join('  ');
    final label = e.live ? 'Regarder' : (reminded ? 'Tu seras prévenu' : 'Me prévenir');
    final isMobile = PlatformDetection.useMobileUi;
    return Padding(
      padding: EdgeInsets.only(top: 4 * s, bottom: 8 * s),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        // VJOD 5.42 : hauteur minimale seulement. Sur le Fold fermé, les
        // boutons passent sur deux lignes et étaient coupés en bas.
        child: Container(
          constraints: BoxConstraints(minHeight: (isMobile ? 220 : 280) * s),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                e.live ? _liveRed.withValues(alpha: 0.30) : AppColorScheme.surfaceVariant,
                AppColorScheme.surface,
              ],
            ),
          ),
          child: Padding(
                padding: EdgeInsets.all((isMobile ? 20 : 28) * s),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      tag,
                      style: TextStyle(
                        color: e.live ? _liveRed : AppColorScheme.statusRequested,
                        fontSize: 16 * s,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                    SizedBox(height: 8 * s),
                    Text(title.toUpperCase(), maxLines: 2, overflow: TextOverflow.ellipsis, style: vjodDisplay((isMobile ? 40 : 60) * s)),
                    SizedBox(height: 6 * s),
                    Text(e.competition, style: TextStyle(color: vjodInk.withValues(alpha: 0.75), fontSize: 18 * s)),
                    SizedBox(height: 14 * s),
                    Wrap(
                      spacing: 12 * s,
                      runSpacing: 10 * s,
                      children: [
                        VjodFocusable(
                          autofocus: autofocus,
                          onTap: () => unawaited(e.live ? _openLive(e) : _remind(e)),
                          builder: (context, focused) => VjodButton(
                            label: label,
                            icon: e.live ? Icons.play_arrow_rounded : Icons.notifications_none_rounded,
                            light: true,
                            ringed: focused,
                            scale: s,
                            compact: isMobile,
                            onTap: () => unawaited(e.live ? _openLive(e) : _remind(e)),
                          ),
                        ),
                        if (e.channels.isNotEmpty)
                          VjodFocusable(
                            onTap: () => unawaited(_recordMatch(e)),
                            builder: (context, focused) => VjodButton(
                              label: _recorded(e) ? _recordedText(e) : 'Enregistrer',
                              icon: Icons.fiber_manual_record_rounded,
                              light: focused,
                              scale: s,
                              compact: isMobile,
                              onTap: () => unawaited(_recordMatch(e)),
                            ),
                          ),
                        VjodFocusable(
                          onTap: () => unawaited(_openTvSports()),
                          builder: (context, focused) => VjodButton(
                            label: 'Tous les matchs du jour',
                            light: focused,
                            scale: s,
                            compact: isMobile,
                            onTap: () => unawaited(_openTvSports()),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
        ),
      ),
    );
  }

  Widget _leagueCard(arr.SportLeague l, double s, {required bool autofocus}) {
    final (label, color) = !l.inLibrary
        ? ('À demander', AppColorScheme.accent)
        : l.monitored
            ? ('Suivie', AppColorScheme.statusAvailable)
            : ('En pause', vjodInk.withValues(alpha: 0.5));
    return _PosterCard(
      width: 165 * s,
      scale: s,
      autofocus: autofocus,
      imageUrl: l.imageUrl,
      dot: color,
      status: label,
      title: l.name,
      onTap: () => unawaited(_openLeague(l)),
    );
  }
}

/// La pastille de couleur et son mot, comme sous les affiches de Films.
class _StatusLine extends StatelessWidget {
  final Color dot;
  final String text;
  final double scale;

  const _StatusLine({required this.dot, required this.text, required this.scale});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Row(
      children: [
        Container(width: 7 * s, height: 7 * s, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        SizedBox(width: 6 * s),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: dot == AppColorScheme.accent ? vjodInk : dot,
              fontSize: 15 * s,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// Une affiche (compétition), comme celles de Films.
class _PosterCard extends StatelessWidget {
  final double width;
  final double scale;
  final bool autofocus;
  final String? imageUrl;
  final Color dot;
  final String status;
  final String title;
  final VoidCallback onTap;

  const _PosterCard({
    required this.width,
    required this.scale,
    required this.autofocus,
    required this.imageUrl,
    required this.dot,
    required this.status,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final url = imageUrl;
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: width * 1.5,
              width: width,
              decoration: BoxDecoration(
                color: AppColorScheme.surface,
                borderRadius: BorderRadius.circular(4),
                boxShadow: vjodFocusRing(s, on: focused),
              ),
              clipBehavior: Clip.antiAlias,
              child: url == null
                  ? Center(
                      child: Padding(
                        padding: EdgeInsets.all(12 * s),
                        child: Text(title, textAlign: TextAlign.center, style: vjodDisplay(26 * s)),
                      ),
                    )
                  : OfflineAwareImage(imageUrl: url, fit: BoxFit.cover),
            ),
            SizedBox(height: 6 * s),
            _StatusLine(dot: dot, text: status, scale: s),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 14 * s),
            ),
          ],
        ),
      ),
    );
  }
}

/// Une vignette large (match, événement), comme « Prêts tout de suite ».
class _WideCard extends StatelessWidget {
  final double width;
  final double scale;
  final bool autofocus;
  final String? imageUrl;
  final Widget? art;
  final Color dot;
  final String status;
  final String title;
  final VoidCallback onTap;

  const _WideCard({
    required this.width,
    required this.scale,
    required this.autofocus,
    required this.dot,
    required this.status,
    required this.title,
    required this.onTap,
    this.imageUrl,
    this.art,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final url = imageUrl;
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: width * 9 / 16,
              width: width,
              decoration: BoxDecoration(
                color: AppColorScheme.surface,
                borderRadius: BorderRadius.circular(4),
                boxShadow: vjodFocusRing(s, on: focused),
              ),
              clipBehavior: Clip.antiAlias,
              child: art ??
                  (url == null
                      ? Center(child: Icon(Icons.emoji_events_outlined, size: 48 * s, color: vjodInk.withValues(alpha: 0.4)))
                      : OfflineAwareImage(imageUrl: url, fit: BoxFit.cover)),
            ),
            SizedBox(height: 6 * s),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: vjodInk, fontSize: 17 * s, fontWeight: FontWeight.w700),
            ),
            _StatusLine(dot: dot, text: status, scale: s),
          ],
        ),
      ),
    );
  }
}

/// Un match de Ma TV n'a pas d'image : la compétition, les deux équipes et
/// le score, écrits en grand.
class _MatchArt extends StatelessWidget {
  final tv.SportEvent event;
  final double scale;

  const _MatchArt({required this.event, required this.scale});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final e = event;
    final score = e.scoreText;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            e.live ? _liveRed.withValues(alpha: 0.35) : AppColorScheme.surfaceVariant,
            AppColorScheme.surface,
          ],
        ),
      ),
      padding: EdgeInsets.all(14 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            e.competition.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 12 * s, fontWeight: FontWeight.w700, letterSpacing: 1),
          ),
          const Spacer(),
          Text(e.home, maxLines: 1, overflow: TextOverflow.ellipsis, style: vjodDisplay(26 * s)),
          Text(e.away, maxLines: 1, overflow: TextOverflow.ellipsis, style: vjodDisplay(26 * s)),
          const Spacer(),
          Text(
            score.isNotEmpty ? score : e.clockText,
            style: TextStyle(color: e.live ? _liveRed : vjodInk, fontSize: 18 * s, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// La dernière case d'une rangée : ouvrir l'écran complet.
class _MoreCard extends StatelessWidget {
  final double width;
  final double height;
  final double scale;
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _MoreCard({
    required this.width,
    required this.height,
    required this.scale,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return VjodFocusable(
      onTap: onTap,
      builder: (context, focused) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: AppColorScheme.surface,
            borderRadius: BorderRadius.circular(4),
            boxShadow: vjodFocusRing(s, on: focused),
          ),
          padding: EdgeInsets.all(12 * s),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 36 * s, color: vjodInk),
              SizedBox(height: 8 * s),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(color: vjodInk, fontSize: 16 * s, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        )],
      ),
    );
  }
}

/// La fiche d'une compétition, au style VJOD : son nom en grand, ce qu'on
/// en a, et « Demander » quand elle n'est pas encore suivie.
class _LeagueSheet extends StatefulWidget {
  const _LeagueSheet({required this.league, required this.client});

  final arr.SportLeague league;
  final arr.SportarrClient client;

  @override
  State<_LeagueSheet> createState() => _LeagueSheetState();
}

class _LeagueSheetState extends State<_LeagueSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _request() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.request(widget.league);
      if (mounted) Navigator.of(context).pop(true);
    } on arr.SportException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.league;
    final description = l.description ?? '';
    final url = l.imageUrl;
    final status = !l.inLibrary
        ? null
        : l.monitored
            ? 'Suivie : ${l.fileCount} événement(s) récupéré(s) sur ${l.eventCount}.'
            : 'En pause dans Sportarr : réactive-la là-bas pour reprendre.';
    return Dialog(
      backgroundColor: AppColorScheme.background,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (url != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(width: 150, height: 225, child: OfflineAwareImage(imageUrl: url, fit: BoxFit.cover)),
                ),
                const SizedBox(width: 24),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (l.subtitle.isNotEmpty)
                      Text(
                        l.subtitle.toUpperCase(),
                        style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1),
                      ),
                    const SizedBox(height: 6),
                    Text(l.name.toUpperCase(), style: vjodDisplay(40)),
                    if (status != null) ...[
                      const SizedBox(height: 10),
                      _StatusLine(
                        dot: l.monitored ? AppColorScheme.statusAvailable : vjodInk.withValues(alpha: 0.5),
                        text: status,
                        scale: 1,
                      ),
                    ],
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        description,
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: vjodInk.withValues(alpha: 0.85), fontSize: 15, height: 1.35),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: const TextStyle(color: _liveRed)),
                    ],
                    const SizedBox(height: 22),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        if (!l.inLibrary)
                          VjodFocusable(
                            autofocus: true,
                            onTap: _request,
                            builder: (context, focused) => VjodButton(
                              label: _busy ? 'Demande…' : 'Demander',
                              icon: Icons.add_rounded,
                              light: true,
                              ringed: focused,
                              onTap: _request,
                            ),
                          ),
                        VjodFocusable(
                          autofocus: l.inLibrary,
                          onTap: () => Navigator.of(context).pop(false),
                          builder: (context, focused) => VjodButton(
                            label: 'Fermer',
                            ringed: focused,
                            onTap: () => Navigator.of(context).pop(false),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// VJOD 5.37 : choisir ce qu'on suit, en trois sortes (équipes,
/// compétitions, joueurs). On tape un nom ou on le prend dans la liste ; un
/// appui le suit ou ne le suit plus.
class _FollowPicker extends StatefulWidget {
  const _FollowPicker({required this.sides, required this.competitions});

  final List<String> sides;
  final List<String> competitions;

  @override
  State<_FollowPicker> createState() => _FollowPickerState();
}

class _FollowPickerState extends State<_FollowPicker> {
  static const _kinds = [tv.SportFollowKind.team, tv.SportFollowKind.league, tv.SportFollowKind.player];
  final _field = TextEditingController();
  final _fieldFocus = FocusNode();
  final _tvKey = GlobalKey<CustomTVTextFieldState>();
  int _kind = 0;
  String _q = '';
  List<String> _follows = tv.SportsChoices.read().teams;

  @override
  void initState() {
    super.initState();
    _field.addListener(() {
      if (mounted && _field.text != _q) setState(() => _q = _field.text);
    });
  }

  @override
  void dispose() {
    _field.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  void _submit(String v) {
    if (v.trim().isEmpty) return;
    unawaited(_toggle(v.trim()));
    _field.clear();
    setState(() => _q = '');
  }

  tv.SportFollowKind get _k => _kinds[_kind];

  bool _isFollowed(String name) {
    final key = tv.sportFollowKey(_k, name).toLowerCase();
    return _follows.any((f) => f.toLowerCase() == key);
  }

  Future<void> _toggle(String name) async {
    if (name.trim().isEmpty) return;
    await tv.SportsChoices.toggleTeam(tv.sportFollowKey(_k, name));
    if (!mounted) return;
    setState(() => _follows = tv.SportsChoices.read().teams);
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final mine = [
      for (final f in _follows)
        if (tv.sportFollowKind(f) == _k) tv.sportFollowLabel(f),
    ];
    final pool = _k == tv.SportFollowKind.league ? widget.competitions : widget.sides;
    final mineLower = {for (final m in mine) m.toLowerCase()};
    final list = [
      ...mine.where((m) => q.isEmpty || m.toLowerCase().contains(q)),
      for (final p in pool)
        if (!mineLower.contains(p.toLowerCase()) && (q.isEmpty || p.toLowerCase().contains(q))) p,
    ].take(80).toList();
    final typedNew = q.isNotEmpty && !list.any((x) => x.toLowerCase() == q);
    final hint = switch (_k) {
      tv.SportFollowKind.team => 'PSG, Stade Toulousain, Lakers…',
      tv.SportFollowKind.league => 'Ligue 1, Top 14, UFC, NBA…',
      tv.SportFollowKind.player => 'Ciryl Gane, Mbappé, Alcaraz…',
    };
    Widget tile(String name, {bool add = false}) {
      final on = !add && _isFollowed(name);
      return VjodFocusable(
        onTap: () => unawaited(_toggle(name)),
        builder: (context, focused) => Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: focused ? vjodButton : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            boxShadow: vjodFocusRing(1, on: focused),
          ),
          child: Row(
            children: [
              Icon(
                add ? Icons.add_rounded : (on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded),
                color: on ? vjodRed : vjodInk,
                size: 24,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  add ? 'Suivre « $name »' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: vjodInk, fontSize: 17, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 18, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('MES SUIVIS', style: vjodDisplay(30)),
              const SizedBox(height: 4),
              Text(
                'Leurs matchs passent en premier dans Sport, dans la Une et sur l’Accueil.',
                style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 14),
              ),
              const SizedBox(height: 12),
              VjodSegmented(
                options: const ['Équipes', 'Compétitions', 'Joueurs'],
                selected: _kind,
                onSelect: (i) => setState(() => _kind = i),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: PlatformDetection.isTV
                    ? Focus(
                        focusNode: _fieldFocus,
                        onKeyEvent: (node, event) {
                          if (event is KeyDownEvent &&
                              (event.logicalKey == LogicalKeyboardKey.enter ||
                                  event.logicalKey == LogicalKeyboardKey.select)) {
                            _tvKey.currentState?.openKeyboard();
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: ListenableBuilder(
                          listenable: _fieldFocus,
                          builder: (context, _) => CustomTVTextField(
                            key: _tvKey,
                            controller: _field,
                            isFocused: _fieldFocus.hasFocus,
                            inputPurpose: InputPurpose.search,
                            preferSystemIme: GetIt.instance<UserPreferences>().get(UserPreferences.preferSystemImeKeyboard),
                            hint: hint,
                            textStyle: TextStyle(color: vjodInk, fontSize: 18),
                            hintStyle: TextStyle(color: vjodInk.withValues(alpha: 0.45), fontSize: 16),
                            prefixIcon: Icon(Icons.search_rounded, color: vjodInk),
                            filled: true,
                            fillColor: vjodButton,
                            borderRadius: 14,
                            focusedBorderColor: vjodInk,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                            popParentOnKeyboardClose: false,
                            onFieldSubmitted: _submit,
                          ),
                        ),
                      )
                    : TextField(
                        controller: _field,
                        focusNode: _fieldFocus,
                        style: TextStyle(color: vjodInk, fontSize: 18),
                        decoration: InputDecoration(
                          hintText: hint,
                          hintStyle: TextStyle(color: vjodInk.withValues(alpha: 0.45)),
                          prefixIcon: Icon(Icons.search_rounded, color: vjodInk),
                          filled: true,
                          fillColor: vjodButton,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                        ),
                        onSubmitted: _submit,
                      ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (typedNew) tile(_q.trim(), add: true),
                    for (final name in list) tile(name),
                    if (list.isEmpty && !typedNew)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'Tape un nom pour le suivre.',
                          style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 15),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
