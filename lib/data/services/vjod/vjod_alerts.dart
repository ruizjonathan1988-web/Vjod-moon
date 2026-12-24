import 'dart:async';

import 'package:flutter/material.dart' show AppLifecycleState, Icons, WidgetsBinding, debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../auth/repositories/user_repository.dart';
import '../../../preference/user_preferences.dart';
import '../../../ui/navigation/app_router.dart';
import '../../../ui/navigation/deep_link_navigator.dart';
import '../../../ui/navigation/destinations.dart';
import '../../../ui/widgets/floating_notification.dart';
import '../../../ui/widgets/vjod/vjod_contribution_card.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_reminders.dart';
import '../../../util/vjod_watch_here.dart';
import '../local_notification_bootstrap.dart';
import '../seerr_notification_service.dart';
import 'kick_off_plan.dart';
import 'ma_tv.dart';
import 'ma_tv_recordings.dart';
import 'ma_tv_sports.dart';

/// Les enregistrements devenus prêts depuis la dernière fois ([shown] : ids
/// déjà annoncés ou déjà prêts au premier passage).
List<MaTvRecording> newlyReadyRecordings(List<MaTvRecording> items, Set<String> shown) => [
  for (final r in items)
    if ((r.status == 'done' || r.status == 'partial') && !shown.contains(r.id)) r,
];

/// Ce que dit l'alerte des enregistrements prêts : une seule pour tous, deux
/// alertes vers le même écran se remplaceraient dans le volet du téléphone.
({String title, String body})? readyRecordingsText(List<MaTvRecording> fresh) {
  if (fresh.isEmpty) return null;
  if (fresh.length == 1) {
    final r = fresh.single;
    return (title: 'Enregistrement prêt', body: r.subtitle.isEmpty ? r.title : '${r.title} · ${r.subtitle}');
  }
  return (title: '${fresh.length} enregistrements prêts', body: alertList([for (final r in fresh) r.title]));
}

/// VJOD 5.38 : les alertes du téléphone (et un bandeau dans l'appli sur les
/// autres appareils), tant que VJOD est ouvert :
/// - « C'est parti » quand un match suivi ou demandé commence ;
/// - « Enregistrement prêt » quand la seedbox a fini un enregistrement.
/// Les demandes arrivées passent déjà par les alertes de Seerr.
class VjodAlerts {
  VjodAlerts._();

  static bool _started = false;
  static const _shownKey = 'vjod_alerts_recordings_shown';
  static final Map<String, String> _states = <String, String>{};
  static bool _primed = false;

  static void start() {
    if (_started) return;
    _started = true;
    SportsChoices.onFollowChanged = (event) => unawaited(syncKickOffs(event: event));
    Timer(const Duration(seconds: 30), () => unawaited(check()));
    Timer.periodic(const Duration(minutes: 2), (_) => unawaited(check()));
  }

  static SeerrNotificationService? get _notify {
    final getIt = GetIt.instance;
    return getIt.isRegistered<SeerrNotificationService>() ? getIt<SeerrNotificationService>() : null;
  }

  static bool get _kids {
    final getIt = GetIt.instance;
    return getIt.isRegistered<UserPreferences>() && getIt<UserPreferences>().get(UserPreferences.kidsModeEnabled);
  }

  static bool _checking = false;

  static Future<void> check() async {
    // Un passage à la fois : un réseau lent ne fait pas annoncer deux fois.
    if (_checking) return;
    _checking = true;
    try {
      await _check();
    } finally {
      _checking = false;
    }
  }

  static Future<void> _check() async {
    final notify = _notify;
    if (notify == null || _kids) return;
    await _checkContribution(notify);
    await _checkNewEpisodes(notify);
    await _checkWatchHere();
    final client = MaTvClient();
    if (!client.isConfigured) return;
    await _checkKickOffs(notify, client);
    await _checkRecordings(notify, client);
  }

  static Future<void> _checkKickOffs(SeerrNotificationService notify, MaTvClient client) async {
    try {
      final c = SportsChoices.read();
      if (!_followsSomething(c)) {
        // Plus rien de suivi : l'alerte du dernier match part aussi.
        await _syncKickOffs(const [], full: true);
        return;
      }
      final data = await client.sports(kinds: c.kinds, teams: sportServerTeams(c.teams, c.reminders), limit: _eventsAsked);
      if (data == null) return;
      // Le premier passage ne fait que noter l'état : rien n'a « commencé ».
      final started = _primed
          ? kickOffs(Map.of(_states), data.events, reminders: c.reminders, teams: c.teams)
          : const <SportEvent>[];
      for (final e in data.events) {
        _states[e.id] = e.state;
      }
      _primed = true;
      await _syncKickOffs(data.events, full: true);
      final rang = started.isNotEmpty && await phoneRings();
      for (final e in started) {
        // Déjà programmée sur le téléphone : elle a sonné toute seule, sauf si
        // le téléphone refuse les alertes de VJOD.
        if (rang && _posted.containsKey(e.id)) continue;
        final chan = e.channels.isEmpty ? '' : ' sur ${e.channels.first.name}';
        notify.show('C’est parti : ${e.away.isEmpty ? e.home : '${e.home} – ${e.away}'}', '${e.competition}$chan',
            e.channels.isEmpty ? Destinations.sport : '${Destinations.sport}?watch=${Uri.encodeQueryComponent(e.id)}',
            key: 'kick:${e.id}',
            phone: rang);
      }
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }

  /// Le plus que Ma TV accepte : un samedi, les matchs en cours du monde
  /// entier prennent plus de 120 places.
  static const _eventsAsked = 300;

  static const _kickOffChannel = 'vjod_kickoffs';

  /// Si les coups d'envoi peuvent vraiment sonner sur ce téléphone. [ask] :
  /// demander le droit s'il manque. Vrai là où rien n'est programmé (TV, web) :
  /// le bandeau de VJOD s'en charge.
  static Future<bool> phoneRings({bool ask = false}) async {
    if (!PlatformDetection.isMobile) return true;
    try {
      final plugin = LocalNotificationBootstrap.instance.plugin;
      final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        var on = await android.areNotificationsEnabled() ?? true;
        if (!on && ask) on = await android.requestNotificationsPermission() ?? false;
        if (!on) return false;
        final channels = await android.getNotificationChannels() ?? const [];
        return !channels.any((c) => c.id == _kickOffChannel && c.importance == Importance.none);
      }
      final ios = plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) {
        if ((await ios.checkPermissions())?.isEnabled ?? true) return true;
        return ask && (await ios.requestPermissions(alert: true, badge: true, sound: true) ?? false);
      }
    } catch (e) {
      debugPrint('[Alertes] droit de notifier : $e');
    }
    return true;
  }

  /// Ce qu'on dit quand le téléphone ne sonnera pas.
  static const phoneSilentText =
      'C’est noté, mais ce téléphone bloque les alertes de VJOD : autorise ses notifications dans les réglages.';

  static bool _followsSomething(SportsChoices c) => c.on && (c.teams.isNotEmpty || c.reminders.isNotEmpty);

  static const _postedKey = 'vjod_alerts_kickoffs_posted';

  /// Jusqu'à la 5.95 : les numéros des matchs seulement, sans l'heure.
  static const _oldPostedKey = 'vjod_alerts_kickoffs_scheduled';
  static Map<String, KickOffMark> _posted = {};
  static bool _postedRead = false;

  /// Le premier passage complet de chaque ouverture repose tout.
  static bool _reposted = false;

  /// Une écriture à la fois : un appui pendant un passage ne se perd pas.
  static Future<void> _queue = Future<void>.value();

  static int _kickOffId(String eventId) => ('kick:$eventId').hashCode & 0x7fffffff;

  /// Ce qu'on suit vient de changer : l'alerte se pose ou se retire tout de
  /// suite, sans attendre le prochain passage (on peut fermer VJOD aussitôt).
  static Future<void> syncKickOffs({SportEvent? event}) async {
    if (!PlatformDetection.isMobile || _kids) return;
    // D'abord avec ce que le téléphone sait, même sans réseau : ce qui n'est
    // plus suivi se retire, et le match touché se pose.
    await _syncKickOffs([?event], full: false);
    if (event != null) return;
    try {
      final c = SportsChoices.read();
      if (!_followsSomething(c)) return;
      final client = MaTvClient();
      if (!client.isConfigured) return;
      final data = await client.sports(kinds: c.kinds, teams: sportServerTeams(c.teams, c.reminders), limit: _eventsAsked);
      if (data != null) await _syncKickOffs(data.events, full: true);
    } catch (e) {
      // Le prochain passage réessaie.
      debugPrint('[Alertes] coups d’envoi : $e');
    }
  }

  /// Une seule fois, en venant de la 5.95 ou d'avant, quand on a de quoi
  /// reposer : ce qui était posé est retiré. Le greffon gardait aussi des
  /// alertes de vieux matchs, perdues dans un redémarrage, que le récepteur de
  /// démarrage ferait sonner d'un coup. Rend les numéros de ces matchs.
  static Future<Set<String>> _forgetOldPosts(SharedPreferences prefs, FlutterLocalNotificationsPlugin plugin) async {
    final old = prefs.getStringList(_oldPostedKey);
    if (old == null) return const {};
    final mine = {_contribId, for (final id in _posted.keys) _kickOffId(id)};
    for (final p in await plugin.pendingNotificationRequests()) {
      if (!mine.contains(p.id)) await plugin.cancel(id: p.id);
    }
    await prefs.remove(_oldPostedKey);
    return old.toSet();
  }

  /// VJOD 5.54 : le coup d'envoi des matchs suivis est programmé sur le
  /// téléphone, l'alerte sonne même si VJOD est fermé ou en veille.
  /// [full] : [events] est tout ce que Ma TV connaît, pas un seul match.
  static Future<void> _syncKickOffs(List<SportEvent> events, {required bool full}) =>
      _queue = _queue.then((_) => _applyKickOffs(events, full: full));

  /// Un passage complet, comme si Ma TV avait répondu [events].
  @visibleForTesting
  static Future<void> kickOffsPass(List<SportEvent> events) => _syncKickOffs(events, full: true);

  static Future<void> _applyKickOffs(List<SportEvent> events, {required bool full}) async {
    if (!PlatformDetection.isMobile) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_postedRead) {
        _posted = readKickOffMarks(prefs.getString(_postedKey));
        _postedRead = true;
      }
      // Lus ici, à notre tour : un appui a pu les changer pendant l'attente.
      final c = SportsChoices.read();
      final now = DateTime.now();
      final plugin = LocalNotificationBootstrap.instance.plugin;
      if (full) {
        final old = await _forgetOldPosts(prefs, plugin);
        // Déjà sonnées avec l'ancienne version : pas de deuxième annonce.
        for (final e in events) {
          if (old.contains(e.id) && !e.start.isAfter(now)) _posted.putIfAbsent(e.id, () => KickOffMark.of(e));
        }
      }
      final plan = kickOffPlan(_posted, events, now, c, repost: full && !_reposted);
      // La mémoire suit chaque geste réussi : si le téléphone en refuse un, le
      // prochain passage reprend celui-là, et lui seul.
      final next = {...plan.keep};
      var failed = false;
      for (final id in plan.cancel) {
        try {
          await plugin.cancel(id: _kickOffId(id));
        } catch (e) {
          failed = true;
          next[id] = _posted[id]!;
          debugPrint('[Alertes] $id non retirée : $e');
        }
      }
      for (final e in plan.add) {
        try {
          await _postKickOff(plugin, e);
        } catch (error) {
          failed = true;
          final before = _posted[e.id];
          before == null ? next.remove(e.id) : next[e.id] = before;
          debugPrint('[Alertes] ${e.id} non posée : $error');
        }
      }
      _posted = next;
      await prefs.setString(_postedKey, writeKickOffMarks(_posted));
      if (full && !failed) _reposted = true;
    } catch (e) {
      // Le prochain passage réessaie.
      debugPrint('[Alertes] coups d’envoi : $e');
    }
  }

  static Future<void> _postKickOff(FlutterLocalNotificationsPlugin plugin, SportEvent e) {
    final chan = e.channels.isEmpty ? '' : ' sur ${e.channels.first.name}';
    final route = e.channels.isEmpty
        ? Destinations.sport
        : '${Destinations.sport}?watch=${Uri.encodeQueryComponent(e.id)}';
    return plugin.zonedSchedule(
      id: _kickOffId(e.id),
      title: 'C’est parti : ${e.away.isEmpty ? e.home : '${e.home} – ${e.away}'}',
      // Avec l'heure : un téléphone éteint pendant le match sonne en se
      // rallumant, l'alerte doit dire de quand elle date.
      body: '${e.clockText} · ${e.competition}$chan',
      scheduledDate: tz.TZDateTime.from(e.start.toUtc(), tz.UTC),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _kickOffChannel,
          'Coups d’envoi',
          channelDescription: 'Les matchs de tes équipes et ligues suivies qui commencent',
          importance: Importance.high,
          priority: Priority.high,
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: route,
    );
  }

  static Future<void> _checkRecordings(SeerrNotificationService notify, MaTvClient client) async {
    try {
      final recs = await MaTvRecorder(client: client).list();
      if (recs == null) return;
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_shownKey);
      final shown = (saved ?? const <String>[]).toSet();
      final fresh = newlyReadyRecordings(recs.items, shown);
      if (fresh.isEmpty && saved != null) return;
      final keep = [...shown, for (final r in fresh) r.id];
      await prefs.setStringList(_shownKey, keep.length > 200 ? keep.sublist(keep.length - 200) : keep);
      // Premier passage sur cet appareil : ce qui était déjà prêt ne sonne pas.
      if (saved == null) return;
      final text = readyRecordingsText(fresh);
      if (text != null) notify.show(text.title, text.body, Destinations.home, key: 'rec:${fresh.first.id}');
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }

  // ---------------------------------------------------------------------
  // VJOD 5.54 : le rappel du 10 du mois (participation au serveur).

  static const _contribScheduledKey = 'vjod_contrib_scheduled';
  static const _contribDoneKey = 'vjod_contrib_done_month';
  static bool _contribShownThisSession = false;
  static bool _contribReposted = false;
  static const _contribId = 0x0c0de10;

  /// Pas pour les administrateurs (ceux qui paient le serveur).
  static bool get _isAdmin {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserRepository>()) return true;
    return getIt<UserRepository>().currentUser?.isAdministrator ?? true;
  }

  static Future<void> _checkContribution(SeerrNotificationService notify) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_isAdmin) {
        if (PlatformDetection.isMobile && prefs.getString(_contribScheduledKey) != null) {
          await LocalNotificationBootstrap.instance.plugin.cancel(id: _contribId);
          await prefs.remove(_contribScheduledKey);
        }
        return;
      }
      final now = DateTime.now();
      if (PlatformDetection.isMobile) {
        // Programmé sur le téléphone : il sonne même VJOD fermé. Reprogrammé
        // pour le mois suivant à chaque ouverture après le 10.
        final next = nextContributionReminder(now);
        final stamp = next.toIso8601String();
        // Reposé aussi une fois par ouverture : un redémarrage a pu l'effacer.
        if (!_contribReposted || prefs.getString(_contribScheduledKey) != stamp) {
          await LocalNotificationBootstrap.instance.plugin.zonedSchedule(
            id: _contribId,
            title: contributionTitle,
            body: contributionBody,
            scheduledDate: tz.TZDateTime.from(next.toUtc(), tz.UTC),
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'vjod_contribution',
                'Rappel du serveur',
                channelDescription: 'Un petit rappel le 10 de chaque mois',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
                // VJOD 5.55 : l'alerte reste tant qu'on n'a pas dit « C'est fait ».
                autoCancel: false,
                ongoing: true,
                // L'image de Pop en bannière quand on déplie l'alerte.
                largeIcon: DrawableResourceAndroidBitmap('vjod_rappel_serveur'),
                styleInformation: BigPictureStyleInformation(
                  DrawableResourceAndroidBitmap('vjod_rappel_serveur'),
                  hideExpandedLargeIcon: true,
                  contentTitle: contributionTitle,
                  summaryText: 'Merci de faire vivre VJOD 💜',
                ),
              ),
              iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
            ),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            payload: Destinations.home,
          );
          await prefs.setString(_contribScheduledKey, stamp);
          _contribReposted = true;
        }
      }
      // VJOD 5.55 : partout (téléphone, TV, web), la carte revient à chaque
      // ouverture de VJOD tant qu'on n'a pas appuyé sur « C'est fait ».
      if (_contribShownThisSession) return;
      if (!contributionCardDue(now, prefs.getString(_contribDoneKey))) return;
      final context = appRouter.routerDelegate.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      _contribShownThisSession = true;
      // Sans attendre : les autres alertes continuent pendant que la carte est ouverte.
      unawaited(VjodContributionCard.show(context).then((done) async {
        if (!done) return;
        await prefs.setString(_contribDoneKey, monthKey(DateTime.now()));
        if (PlatformDetection.isMobile) {
          // Retire l'alerte affichée ; le prochain passage programme le mois suivant.
          await LocalNotificationBootstrap.instance.plugin.cancel(id: _contribId);
          await prefs.remove(_contribScheduledKey);
        }
      }).catchError((Object _) {}));
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }

  // ---------------------------------------------------------------------
  // VJOD 5.54 : « nouvel épisode » pour les séries que chacun suit
  // (ses favoris ♥ et les séries qu'il regarde), sur son propre compte.

  static const _episodesSinceKey = 'vjod_alerts_episodes_since';
  static const _episodesKnownKey = 'vjod_alerts_episodes_known';
  static DateTime? _episodesCheckedAt;

  static Future<void> _checkNewEpisodes(SeerrNotificationService notify) async {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<MediaServerClient>()) return;
    // En arrière-plan, le bandeau passerait sans être vu et l'épisode serait
    // noté : la tâche de fond s'en charge, ou le retour dans l'appli.
    final state = WidgetsBinding.instance.lifecycleState;
    if (PlatformDetection.isMobile && state != null && state != AppLifecycleState.resumed) return;
    final now = DateTime.now();
    // Toutes les 15 minutes suffisent : le serveur n'ajoute pas plus vite.
    if (_episodesCheckedAt != null && now.difference(_episodesCheckedAt!) < const Duration(minutes: 15)) return;
    _episodesCheckedAt = now;
    final userId = getIt.isRegistered<UserRepository>() ? getIt<UserRepository>().currentUser?.id ?? '' : '';
    final found = await newEpisodesSinceLastTime(getIt<MediaServerClient>(), userId);
    if (found == null) return;
    final split = splitEpisodeAlerts(found.alerts);
    for (final a in split.shown) {
      notify.show(a.title, a.body, a.episodeId.isEmpty ? Destinations.item(a.seriesId) : Destinations.item(a.episodeId),
          key: 'ep:${a.seriesId}');
    }
    if (split.others case final others?) {
      notify.show(otherEpisodesTitle, others, Destinations.home, key: 'ep:autres');
    }
    await found.remember();
    // VJOD 5.55 : la même vérification tourne VJOD fermé (Android).
    if (PlatformDetection.isAndroid && !PlatformDetection.isTV) {
      unawaited(const MethodChannel('vjod/matv').invokeMethod<void>('scheduleEpisodes').catchError((_) {}));
    }
  }

  /// Les nouveaux épisodes des séries suivies par [userId] depuis la dernière
  /// fois (premier passage : rien, on note juste ce qui est déjà là). Sert dans
  /// l'appli et dans la tâche de fond d'Android (VJOD fermé), avec la même
  /// mémoire : une alerte ne sonne qu'une fois. Null si le serveur n'a pas
  /// répondu.
  ///
  /// `remember` note ce passage : à appeler une fois les alertes montrées, avec
  /// les séries dont l'alerte n'a pas pu l'être (elles reviendront).
  static Future<({List<NewEpisodeAlert> alerts, Future<void> Function({Set<String> except}) remember})?>
  newEpisodesSinceLastTime(MediaServerClient client, String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final key = '$_episodesSinceKey:$userId';
      final since = DateTime.tryParse(prefs.getString(key) ?? '');
      final stamp = DateTime.now().toUtc().toIso8601String();
      final knownKey = '$_episodesKnownKey:$userId';
      final saved = prefs.getStringList(knownKey);
      final api = client.itemsApi;
      final latest = await api.getItems(
        includeItemTypes: const ['Episode'],
        recursive: true,
        sortBy: 'DateCreated',
        sortOrder: 'Descending',
        limit: 60,
        fields: 'DateCreated',
        enableTotalRecordCount: false,
      );
      final episodes = latest['Items'];
      if (episodes is! List || episodes.isEmpty) {
        return (alerts: const <NewEpisodeAlert>[], remember: ({Set<String> except = const {}}) => prefs.setString(key, stamp));
      }
      Future<void> remember({Set<String> except = const {}}) async {
        await prefs.setStringList(
          knownKey,
          rememberEpisodes(saved ?? const [], episodes.where((e) => e is Map && !except.contains(e['SeriesId']))),
        );
        await prefs.setString(key, stamp);
      }

      if (since == null) {
        return (alerts: const <NewEpisodeAlert>[], remember: remember);
      }
      final favs = await api.getItems(
        includeItemTypes: const ['Series'],
        recursive: true,
        isFavorite: true,
        limit: 300,
        enableTotalRecordCount: false,
      );
      final next = await api.getNextUp(limit: 100);
      final followed = <String>{
        for (final s in (favs['Items'] as List? ?? const [])) if (s is Map) s['Id']?.toString() ?? '',
        for (final e in (next['Items'] as List? ?? const [])) if (e is Map) e['SeriesId']?.toString() ?? '',
      }..remove('');
      // En venant de la 5.95 ou d'avant, seule l'heure était gardée : ce qui la
      // précède a déjà eu sa chance, on ne le ressort pas d'un coup.
      final known = saved?.toSet() ??
          {
            for (final e in episodes)
              if (e is Map && !(DateTime.tryParse('${e['DateCreated']}')?.isAfter(since) ?? false)) ...episodeKeys(e),
          };
      return (alerts: newEpisodeAlerts(episodes, followed, since, known: known), remember: remember);
    } catch (e) {
      // Le prochain passage réessaie.
      debugPrint('[Alertes] nouveaux épisodes : $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------
  // VJOD 5.54 : « Regarder ici » : sur le téléphone, ce que le même compte
  // regarde sur la TV. Un appui met la TV en pause et reprend ici.

  static final Set<String> _watchShown = <String>{};

  /// VJOD 5.87 : ce qu'on vient d'envoyer sur la télé ne revient pas en
  /// « Regarder ici ».
  static void sentToTv(String sessionId, String itemId) => _watchShown.add('$sessionId:$itemId');

  @visibleForTesting
  static Future<void> watchHerePass() => _checkWatchHere();

  static Future<void> _checkWatchHere() async {
    if (!PlatformDetection.isMobile) return;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<MediaServerClient>() || !getIt.isRegistered<UserRepository>()) return;
    final userId = getIt<UserRepository>().currentUser?.id ?? '';
    if (userId.isEmpty) return;
    try {
      final client = getIt<MediaServerClient>();
      final sessions = await client.sessionApi.getSessions(activeWithinSeconds: 120);
      final w = watchElsewhere(sessions, userId: userId, selfDeviceId: client.deviceInfo.id);
      if (w == null || !_watchShown.add(w.key)) return;
      final context = appRouter.routerDelegate.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      FloatingNotification.show(
        context,
        'Sur ${w.deviceName} : ${w.title}',
        'Regarder ici : la TV se met en pause et ça reprend sur ce téléphone',
        () {
          if (heldByGame()) {
            // « Refais ta demande » : le bandeau reviendra au prochain passage.
            _watchShown.remove(w.key);
            return;
          }
          unawaited(client.sessionApi.sendPlayStateCommand(w.sessionId, 'Pause').catchError((_) {}));
          // Laisse au serveur le temps de noter la position de la pause.
          Timer(const Duration(seconds: 2), () => navigateWhenReady(Destinations.item(w.itemId, autoPlay: true)));
        },
        icon: Icons.phone_android_rounded,
      );
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }
}
