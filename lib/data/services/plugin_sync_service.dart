import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:server_core/server_core.dart';

import '../../data/repositories/seerr_repository.dart';
import 'seerr/seerr_discover_sliders.dart';
import 'server_messages_service.dart';
import 'settings_stream_transport.dart';
import 'storage_path_service.dart';
import 'synced_fields.dart';
import 'vjod/ma_tv_health.dart';
import 'vjod/ma_tv_reports.dart';
import '../../ui/widgets/navigation_layout.dart';
import '../../preference/home_section_config.dart';
import '../../preference/preference_constants.dart' as prefs;
import '../../preference/seerr_preferences.dart';
import '../../preference/seerr_row_config.dart';
import '../../preference/user_preferences.dart';
import '../../util/platform_detection.dart';

enum _PluginAvailabilityStatus { available, unavailable, unknown }

/// Bounds for the plugin's own requests.
///
/// Without them the socket falls back to whatever the system allows, which is
/// minutes on a link that drops connection attempts. Sign-in waits on the
/// themes call before it reads the profile that decides which home rows exist,
/// so a request left hanging there holds the whole profile back.
@visibleForTesting
BaseOptions pluginRequestOptions() => BaseOptions(
  connectTimeout: const Duration(seconds: 8),
  receiveTimeout: const Duration(seconds: 30),
);

class PluginSyncService extends ChangeNotifier {
  static const List<String> supportedProfiles = <String>[
    'global',
    'desktop',
    'mobile',
    'tv',
  ];

  final UserPreferences _prefs;
  final PreferenceStore _store;
  final Dio _dio;

  SeerrPreferences get _seerrPrefs => GetIt.instance<SeerrPreferences>();

  /// Null when the app has not registered it yet, which is the case in tests
  /// that only exercise settings sync.
  ServerMessagesService? get _messages =>
      GetIt.instance.isRegistered<ServerMessagesService>()
      ? GetIt.instance<ServerMessagesService>()
      : null;

  bool _pluginAvailable = false;
  bool get pluginAvailable => _pluginAvailable;

  /// When the server last said what it has. Null until it does: right after
  /// a sign-in, [pluginAvailable] and [seerrAvailable] are false only for want
  /// of an answer.
  DateTime? _answeredAt;
  DateTime? get answeredAt => _answeredAt;

  String? _pluginVersion;
  String? get pluginVersion => _pluginVersion;

  int _syncRetryCount = 0;
  Timer? _syncRetryTimer;

  String? _seerrUrl;
  String? get seerrUrl => _seerrUrl;
  bool _seerrEnabled = false;
  bool get seerrEnabled => _seerrEnabled;
  bool get seerrAvailable =>
      _pluginAvailable && _seerrEnabled && _prefs.get(UserPreferences.seerrEnabled);
  bool _seerrInfoAvailable = false;
  bool get seerrInfoAvailable => _seerrInfoAvailable;

  bool _mdblistAvailable = false;
  bool get mdblistAvailable => _mdblistAvailable;
  bool _tmdbAvailable = false;
  bool get tmdbAvailable => _tmdbAvailable;

  /// Whether the plugin can hand out the titled TMDB thumb for a title the
  /// server doesn't have. An older plugin, or one without a TMDB key, can't.
  bool _tmdbThumbsSupported = false;
  bool get tmdbThumbsAvailable =>
      _pluginAvailable && _tmdbAvailable && _tmdbThumbsSupported;
  bool _recommendationsSupported = false;
  bool get recommendationsSupported =>
      _pluginAvailable && _recommendationsSupported;

  /// Whether the server will take an uploaded diagnostic report. An older
  /// plugin, or none at all, leaves it false.
  bool _clientLogSupported = false;
  bool get clientLogSupported => _pluginAvailable && _clientLogSupported;
  String? _activeThemeCacheServerId;

  final _seerrNotifications =
      StreamController<SeerrNotificationEvent>.broadcast();

  /// Seerr notifications the plugin pushed. Each listener holds its own
  /// subscription, so one going away never silences another.
  Stream<SeerrNotificationEvent> get seerrNotifications =>
      _seerrNotifications.stream;

  /// The server writes a heartbeat after 30 seconds without events, so a
  /// stream quiet for this long has missed more than one and counts as dead.
  static const Duration _settingsStreamIdleTimeout = Duration(seconds: 75);
  CancelToken? _settingsStreamCancelToken;
  StreamSubscription<String>? _settingsStreamSubscription;
  bool _settingsStreamReconnectPending = false;
  int _settingsStreamReconnectAttempt = 0;

  bool _isSyncingFromServer = false;
  Timer? _pushDebounceTimer;
  static const _pushDebounce = Duration(milliseconds: 1000);

  /// Profile JSON as last pushed to, or applied from, each server and profile.
  /// A push whose payload matches its entry is skipped, which is what stops an
  /// applied profile from echoing back up to the server.
  final Map<String, String> _lastSyncedProfileJson = {};

  /// Set while sign-in is still working out what the server holds.
  bool _readingProfileOnSignIn = false;

  /// Whether the profile the server holds has yet to be read since sign-in.
  /// Another device may have changed it: until it is read, nothing goes over
  /// it.
  bool _profileUnread = false;

  /// What this device shared when it last agreed with the server, for whom,
  /// and in which person's settings it was read. Whatever differs once the
  /// profile is read again was changed here in the meantime, and stays.
  Map<String, dynamic>? _sharedBefore;
  String? _sharedBeforeFor;
  String? _sharedScope;

  /// The settings changed here since [_sharedBefore], with the value each one
  /// took and when; and those already waiting to be sent before it, an earlier
  /// launch included. Their names are kept on the device until they are sent:
  /// the app may well close before the server answers again.
  Map<String, ({int at, String value})> _changes = {};
  Map<String, int> _leftOver = {};
  Timer? _unsentTimer;

  /// Past this, a change that was never sent gives way to the server's.
  static const _unsentLifetime = Duration(days: 30);

  /// Whether the last push failed. Another device may have changed the profile
  /// since: the next one reads it again first.
  bool _sendFailed = false;

  /// What the last sign-in was given, for [askAgain].
  String? _signInServerId;
  String? _seerrUsername;

  /// The sign-in under way, so that two tries at once make one.
  Future<void>? _signingIn;
  String? _signingInFor;

  /// Why the last ping brought nothing, and whether the server said that it
  /// has no such address.
  String _pingFailure = '';
  bool _pingNotFound = false;

  /// How many [askAgain] in a row brought nothing, for whom, and whether that
  /// was enough to go on as if the server had no plugin.
  int _silentAsks = 0;
  String? _silentFor;
  bool _presumedAbsent = false;

  /// Why the profile couldn't be read, and how many [askAgain] in a row found
  /// the plugin there but not the profile.
  String _profileFailure = '';
  int _unreadAsks = 0;

  PluginSyncService(this._prefs, this._store, {@visibleForTesting Dio? dio})
    : _dio = dio ?? Dio(pluginRequestOptions()) {
    // An injected Dio brings its own adapter, so only the one built here needs
    // the server interceptors.
    if (dio == null) {
      configureServerDio(_dio);
      _dio.interceptors.add(redirectInterceptor(_dio));
      _dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            ServerLog.network('→ ${options.method} ${options.uri}');
            handler.next(options);
          },
          onResponse: (response, handler) {
            ServerLog.network(
              '← ${response.statusCode} ${response.requestOptions.method} '
              '${response.requestOptions.uri}',
            );
            handler.next(response);
          },
          onError: (error, handler) {
            ServerLog.network(
              '✗ ${error.requestOptions.method} ${error.requestOptions.uri} '
              '(${error.response?.statusCode ?? error.type.name})',
              level: ServerLogLevel.error,
              error: error.message ?? error.toString(),
            );
            handler.next(error);
          },
        ),
      );
    }
    _prefs.addListener(_onPrefsChanged);
  }

  String _serverSyncKey(MediaServerClient client, {String? serverId}) {
    if (serverId != null && serverId.trim().isNotEmpty) {
      return serverId.trim();
    }
    final normalized = client.baseUrl.toLowerCase().trim();
    return normalized.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  }

  String _snapshotKey(MediaServerClient client, String profile) =>
      '${_serverSyncKey(client)}/$profile';

  Map<String, String>? _authHeaders(MediaServerClient client) {
    final token = client.accessToken;
    if (token == null || token.isEmpty) return null;

    return {
      'Authorization': buildServerAuthorizationHeader(
        scheme: 'MediaBrowser',
        deviceInfo: client.deviceInfo,
        accessToken: token,
      ),
    };
  }

  dynamic _readValue(Map<String, dynamic> data, String key) {
    if (data.containsKey(key)) {
      return data[key];
    }

    if (key.isNotEmpty) {
      final pascal = '${key[0].toUpperCase()}${key.substring(1)}';
      if (data.containsKey(pascal)) {
        return data[pascal];
      }
    }

    return null;
  }

  bool? _readBool(Map<String, dynamic> data, String key) {
    final value = _readValue(data, key);
    return value is bool ? value : null;
  }

  String? _readString(Map<String, dynamic> data, String key) {
    final value = _readValue(data, key);
    return value is String ? value : null;
  }

  void resetState({bool notify = true, bool stopStream = true}) {
    _syncRetryTimer?.cancel();
    // Before another person's settings come in.
    if (notify && (_unsentTimer?.isActive ?? false)) _noteUnsent();
    if (stopStream) {
      _stopSettingsStream();
    }
    // A snapshot describes the server state of the session being torn down, so
    // keeping it could wrongly suppress the next user's first push.
    _lastSyncedProfileJson.clear();
    _answeredAt = null;
    _pluginAvailable = false;
    _pluginVersion = null;
    _seerrUrl = null;
    _seerrEnabled = false;
    _seerrInfoAvailable = false;
    _mdblistAvailable = false;
    _tmdbAvailable = false;
    _tmdbThumbsSupported = false;
    _recommendationsSupported = false;
    _clientLogSupported = false;
    _activeThemeCacheServerId = null;
    if (notify) {
      _signingIn = null;
      _presumedAbsent = false;
      _setLocalSeerrEnabled(false);
    }
    if (notify) {
      notifyListeners();
    }
  }

  void _setLocalSeerrEnabled(bool enabled) {
    _seerrPrefs.setEnabled(enabled);
    if (_prefs.get(UserPreferences.seerrEnabled) == enabled) {
      return;
    }
    _store.set(
      _prefs.getEffectivePreference(UserPreferences.seerrEnabled),
      enabled,
    );
    _prefs.notifyPreferenceChanged();
  }

  Future<_PluginAvailabilityStatus> _refreshAvailabilityStatus(
    MediaServerClient client,
  ) async {
    resetState(notify: false, stopStream: false);

    try {
      final pingResult = await _ping(client);
      if (pingResult == null) {
        _stopSettingsStream();
        if (_presumedAbsent) _answeredAt = DateTime.now();
        notifyListeners();
        return _PluginAvailabilityStatus.unknown;
      }

      _presumedAbsent = false;
      _silentAsks = 0;
      final installed = _readBool(pingResult, 'installed');
      if (installed != null && !installed) {
        _stopSettingsStream();
        _setLocalSeerrEnabled(false);
        _answeredAt = DateTime.now();
        notifyListeners();
        return _PluginAvailabilityStatus.unavailable;
      }

      final syncEnabled = _readBool(pingResult, 'settingsSyncEnabled');
      if (syncEnabled != null && !syncEnabled) {
        _stopSettingsStream();
        _setLocalSeerrEnabled(false);
        _answeredAt = DateTime.now();
        notifyListeners();
        return _PluginAvailabilityStatus.unavailable;
      }

      _pluginAvailable = true;
      _pluginVersion = _readString(pingResult, 'version');
      _seerrUrl = _readString(pingResult, 'seerrUrl');
      _seerrEnabled = _readBool(pingResult, 'seerrEnabled') ?? false;
      _mdblistAvailable = _readBool(pingResult, 'mdblistAvailable') ?? false;
      _tmdbAvailable = _readBool(pingResult, 'tmdbAvailable') ?? false;
      _tmdbThumbsSupported =
          _readBool(pingResult, 'tmdbThumbsSupported') ?? false;
      _recommendationsSupported =
          _readBool(pingResult, 'recommendationsSupported') ?? false;
      // Older plugins leave this out, which reads as false and hides the button.
      _messages?.setSupported(
        _readBool(pingResult, 'messagesSupported') ?? false,
      );
      _clientLogSupported = _readBool(pingResult, 'clientLogSupported') ?? false;

      final seerrConfig = await _fetchSeerrConfig(client);
      if (seerrConfig != null) {
        _seerrInfoAvailable = true;
        _seerrUrl = _readString(seerrConfig, 'url') ?? _seerrUrl;

        final enabled = _readBool(seerrConfig, 'enabled');
        final userEnabled = _readBool(seerrConfig, 'userEnabled');
        _seerrEnabled = enabled ?? _seerrEnabled;

        if (userEnabled != null) {
          _setLocalSeerrEnabled(userEnabled);
        }

        final variant = _readString(seerrConfig, 'variant');
        if (variant != null && variant.trim().isNotEmpty) {
          await _seerrPrefs.setMoonfinVariant(variant);
        }

        final displayName = _readString(seerrConfig, 'displayName');
        if (displayName != null && displayName.trim().isNotEmpty) {
          await _seerrPrefs.setMoonfinDisplayName(displayName);
        }
      } else {
        _setLocalSeerrEnabled(_seerrEnabled);
      }

      _answeredAt = DateTime.now();
      notifyListeners();
      return _PluginAvailabilityStatus.available;
    } catch (_) {
      resetState(notify: false);
      return _PluginAvailabilityStatus.unknown;
    }
  }

  Future<bool> refreshAvailability(MediaServerClient client) async {
    final status = await _refreshAvailabilityStatus(client);
    return status == _PluginAvailabilityStatus.available;
  }

  String get _profileName {
    if (PlatformDetection.isTV) return 'tv';
    if (PlatformDetection.useMobileUi) return 'mobile';
    return 'desktop';
  }

  String get currentDeviceProfile => _profileName;

  /// The profile this device pulls from and pushes to. A picked profile stays
  /// until the user picks again.
  String get syncProfile {
    final saved = _prefs.get(UserPreferences.pluginSyncProfile);
    return supportedProfiles.contains(saved) ? saved : _profileName;
  }

  bool isSyncInitializedForServer(
    MediaServerClient client, {
    String? serverId,
  }) {
    final syncInitializedPref = UserPreferences.pluginSyncInitializedForServer(
      _serverSyncKey(client, serverId: serverId),
    );
    return _prefs.get(syncInitializedPref);
  }

  /// Picking the device's own profile goes back to following it.
  Future<void> setSyncProfile(String profile) async {
    if (!supportedProfiles.contains(profile)) return;
    if (profile == syncProfile) return;
    // Picking only changes where sync points. Without a snapshot the next
    // preference write of any kind would push this device's settings over the
    // picked profile, so only a real settings edit sends anything.
    if (GetIt.instance.isRegistered<MediaServerClient>()) {
      final client = GetIt.instance<MediaServerClient>();
      _lastSyncedProfileJson[_snapshotKey(client, profile)] = jsonEncode(
        _buildProfileFromLocal(),
      );
    }
    if (profile == _profileName) {
      await _prefs.removePreference(UserPreferences.pluginSyncProfile);
    } else {
      await _prefs.set(UserPreferences.pluginSyncProfile, profile);
    }
    notifyListeners();
  }

  // Retries the plugin check a few times after login so a slow cellular link has
  // time to come up.
  void _scheduleSyncRetry(MediaServerClient client, {String? serverId}) {
    if (_syncRetryCount >= 3) return;
    _syncRetryCount++;
    _syncRetryTimer?.cancel();
    _syncRetryTimer = Timer(const Duration(seconds: 5), () {
      syncOnLogin(client, serverId: serverId);
    });
  }

  Future<void> syncOnLogin(MediaServerClient client, {String? serverId}) {
    final who = '${client.baseUrl}|${client.accessToken}|$serverId';
    final running = _signingIn;
    if (running != null && _signingInFor == who) return running;
    _signingInFor = who;
    late final Future<void> mine;
    mine = _syncOnLogin(client, serverId: serverId).whenComplete(() {
      if (identical(_signingIn, mine)) _signingIn = null;
    });
    return _signingIn = mine;
  }

  /// Asks again a server that hasn't said what it has, or whose profile
  /// couldn't be read: Home does, every two minutes while it is on screen and
  /// as soon as the server can be reached again. The few tries made at sign-in
  /// all miss when the plugin takes a minute to start.
  ///
  /// Returns whether that brought Seerr up, as [configureSeerr] does.
  Future<bool> askAgain(MediaServerClient client) async {
    if (_answeredAt != null && !_presumedAbsent && !_profileUnread) {
      return false;
    }
    final token = client.accessToken;
    if (token == null || token.isEmpty) return false;
    if (_silentFor != token) {
      _silentFor = token;
      _silentAsks = 0;
      _unreadAsks = 0;
    }
    try {
      await syncOnLogin(client, serverId: _signInServerId);
      if (client.accessToken != token) return false;
      if (_pluginAvailable) {
        _noteUnreadProfile();
        return await configureSeerr(client, username: _seerrUsername);
      }
      if (_answeredAt != null) return false;
    } catch (_) {
      // Asked again two minutes later.
      return false;
    }

    // One missing address can be a server that is starting. About ten minutes
    // of silence can't, nor two tries in a row that say there is no plugin:
    // what it drew last time leaves Home, instead of staying there for good.
    _silentAsks++;
    if (_silentAsks < (_pingNotFound ? 2 : 5)) return false;
    _presumedAbsent = true;
    _answeredAt = DateTime.now();
    // A server that never had the plugin isn't one that broke down.
    if (isSyncInitializedForServer(client, serverId: _signInServerId)) {
      MaTvReports.instance.report(
        MaTvReport(
          kind: 'error',
          where: 'accueil',
          message: 'Moonbase ne répond pas : $_pingFailure',
        ),
      );
    }
    notifyListeners();
    return false;
  }

  /// Until the profile is read, nothing changed here is sent. Nobody can tell
  /// from the app, so about ten minutes of that go into the reports.
  void _noteUnreadProfile() {
    if (!_profileUnread) {
      _unreadAsks = 0;
      return;
    }
    if (++_unreadAsks != 5) return;
    MaTvReports.instance.report(
      MaTvReport(
        kind: 'error',
        where: 'réglages',
        message: 'Réglages du serveur illisibles : $_profileFailure',
      ),
    );
  }

  Future<void> _syncOnLogin(
    MediaServerClient client, {
    String? serverId,
  }) async {
    _readingProfileOnSignIn = true;
    _rememberShared(client);
    _profileUnread = true;
    _signInServerId = serverId;
    try {
      _activeThemeCacheServerId = serverId;
      await _hydrateCachedThemes(client, serverId: serverId);

      final availability = await _refreshAvailabilityStatus(client);
      if (availability == _PluginAvailabilityStatus.available) {
        _syncRetryCount = 0;
      }

      // Reads the cache first, so messages are there even with no connection.
      await _messages?.refresh(client, serverId: serverId);

      // Someone else signed in meanwhile: nothing here is for them.
      if (!_tracks(client)) return;

      final syncInitializedPref =
          UserPreferences.pluginSyncInitializedForServer(
            _serverSyncKey(client, serverId: serverId),
          );
      if (_prefs.get(syncInitializedPref)) {
        if (_prefs.get(UserPreferences.pluginSyncEnabled) &&
            availability == _PluginAvailabilityStatus.available) {
          await _refreshCustomThemes(client, serverId: serverId);

          final profile = syncProfile;
          final resolved = await _fetchResolvedProfile(client, profile);
          if (!_tracks(client)) return;
          if (resolved != null) {
            await _applyServerSettings(
              client,
              profile,
              resolved,
              keepChanges: true,
            );
          }

          unawaited(_startSettingsStream(client));
        }

        if (availability == _PluginAvailabilityStatus.unknown) {
          _scheduleSyncRetry(client, serverId: serverId);
        } else if (availability == _PluginAvailabilityStatus.unavailable ||
            !_prefs.get(UserPreferences.pluginSyncEnabled)) {
          _profileUnread = false;
        }
        return;
      }

      if (availability == _PluginAvailabilityStatus.unknown) {
        _scheduleSyncRetry(client, serverId: serverId);
        return;
      }

      if (availability != _PluginAvailabilityStatus.available) {
        _profileUnread = false;
        await _prefs.set(syncInitializedPref, true);
        await _applyFallbackHomeRows();
        // The app chose these rows, the viewer didn't.
        _forgetChanges(client);
        return;
      }

      await _refreshCustomThemes(client, serverId: serverId);

      final profile = syncProfile;
      final resolved = await _fetchResolvedProfile(client, profile);
      if (resolved == null || !_tracks(client)) {
        return;
      }

      await _prefs.set(UserPreferences.pluginSyncEnabled, true);

      await _applyServerSettings(client, profile, resolved);
      await _prefs.set(syncInitializedPref, true);
      unawaited(_startSettingsStream(client));
    } catch (e) {
      if (_pluginAvailable) {
        // The server answered. What it holds is what doesn't go through, and
        // the profile stays unread. Another error than a type one could quote
        // the settings themselves.
        _profileFailure =
            'ils ne s’appliquent pas (${e is TypeError ? e : e.runtimeType})';
      } else {
        resetState();
      }
    } finally {
      _readingProfileOnSignIn = false;
    }
  }

  void _stopSettingsStream() {
    _settingsStreamReconnectPending = false;
    _settingsStreamReconnectAttempt = 0;

    final cancelToken = _settingsStreamCancelToken;
    _settingsStreamCancelToken = null;
    cancelToken?.cancel('settings stream stopped');

    final subscription = _settingsStreamSubscription;
    _settingsStreamSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
  }

  void _scheduleSettingsStreamReconnect(MediaServerClient client) {
    if (_settingsStreamReconnectPending) {
      return;
    }

    final exponent = _settingsStreamReconnectAttempt < 6
        ? _settingsStreamReconnectAttempt
        : 6;
    var delayMs = 1000 * (1 << exponent);
    if (delayMs > 30000) {
      delayMs = 30000;
    }
    if (_settingsStreamReconnectAttempt < 6) {
      _settingsStreamReconnectAttempt += 1;
    }

    _settingsStreamReconnectPending = true;
    unawaited(
      Future<void>.delayed(Duration(milliseconds: delayMs), () async {
        _settingsStreamReconnectPending = false;

        final cancelToken = _settingsStreamCancelToken;
        if (cancelToken == null || cancelToken.isCancelled) {
          return;
        }

        if (!_pluginAvailable ||
            !_prefs.get(UserPreferences.pluginSyncEnabled)) {
          return;
        }

        await _startSettingsStream(client);
      }),
    );
  }

  Future<void> _handleSettingsStreamEvent(
    MediaServerClient client,
    String payload,
  ) async {
    try {
      final parsed = jsonDecode(payload);
      if (parsed is! Map<String, dynamic>) {
        return;
      }
      await _dispatchServerEvent(client, parsed);
    } catch (_) {}
  }

  // Entry point for plugin events delivered over the session websocket
  // (Emby servers, where the SSE stream is unavailable).
  Future<void> handleServerEvent(
    MediaServerClient client,
    Map<String, dynamic> payload,
  ) async {
    try {
      await _dispatchServerEvent(client, payload);
    } catch (_) {}
  }

  // Reads a key tolerating PascalCase, since the websocket path may
  // re-serialize the payload with capitalized keys.
  static dynamic _eventValue(Map<String, dynamic> map, String key) =>
      map[key] ?? map[key[0].toUpperCase() + key.substring(1)];

  Future<void> _dispatchServerEvent(
    MediaServerClient client,
    Map<String, dynamic> parsed,
  ) async {
    final type = _eventValue(parsed, 'type');

    if (type == 'adminMessage') {
      // Broadcasts are saved as messages now, so refreshing is enough: the
      // stored copy is set to open the window, which the messages service does.
      await _messages?.refresh(client);
      return;
    }

    if (type == 'messagesChanged') {
      await _messages?.refresh(client);
      return;
    }

    if (type == 'seerrNotification') {
      final title = _eventValue(parsed, 'title');
      final body = _eventValue(parsed, 'body');
      final route = _eventValue(parsed, 'route');
      final kind = _eventValue(parsed, 'kind');
      final requestIdRaw = _eventValue(parsed, 'requestId');
      // A summary of several library additions has no single page to open,
      // so an empty route still comes through.
      _seerrNotifications.add(
        SeerrNotificationEvent(
          title: title is String ? title : '',
          body: body is String ? body : '',
          route: route is String ? route.trim() : '',
          requestId: requestIdRaw is String ? requestIdRaw : null,
          isRequest: kind == 'request',
        ),
      );
      return;
    }

    if (type == 'themesChanged') {
      await _refreshCustomThemes(client);
      notifyListeners();
      return;
    }

    if (type != 'settingsUpdated') {
      return;
    }

    final profile = syncProfile;
    final resolved = await _fetchResolvedProfile(client, profile);
    if (resolved == null) {
      return;
    }

    await _applyServerSettings(
      client,
      profile,
      resolved,
      keepChanges: true,
      // A push that lands but whose answer gets lost brings this event back:
      // sending again from here would never end.
      send: !_sendFailed,
    );
    notifyListeners();
  }

  /// Sign-in leaves this running rather than waiting on it. The server can
  /// hold the first reply back until its heartbeat, and the stream reconnects
  /// on its own.
  Future<void> _startSettingsStream(MediaServerClient client) async {
    // Emby servers have no SSE endpoint, so plugin events arrive over the
    // session websocket instead. Don't loop on 501 reconnects here.
    if (client.serverType == ServerType.emby) {
      return;
    }

    if (!_pluginAvailable || !_prefs.get(UserPreferences.pluginSyncEnabled)) {
      return;
    }

    final headers = _authHeaders(client);
    if (headers == null) {
      return;
    }

    _stopSettingsStream();

    final cancelToken = CancelToken();
    _settingsStreamCancelToken = cancelToken;

    try {
      final body = await openSettingsStream(
        _dio,
        '${client.baseUrl}/Moonfin/Settings/Stream',
        headers: headers,
        cancelToken: cancelToken,
      ).timeout(_settingsStreamIdleTimeout);
      if (body == null) {
        if (!cancelToken.isCancelled) {
          _scheduleSettingsStreamReconnect(client);
        }
        return;
      }

      _settingsStreamReconnectAttempt = 0;

      // A timeout arrives as an error, which reconnects straight away rather
      // than waiting on a dead connection to finish closing.
      _settingsStreamSubscription = body
          .timeout(_settingsStreamIdleTimeout)
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (!line.startsWith('data:')) {
                return;
              }

              final payload = line.substring(5).trim();
              if (payload.isEmpty) {
                return;
              }

              unawaited(_handleSettingsStreamEvent(client, payload));
            },
            onError: (_) {
              if (!cancelToken.isCancelled) {
                _scheduleSettingsStreamReconnect(client);
              }
            },
            onDone: () {
              if (!cancelToken.isCancelled) {
                _scheduleSettingsStreamReconnect(client);
              }
            },
            cancelOnError: false,
          );
    } catch (_) {
      if (!cancelToken.isCancelled) {
        _scheduleSettingsStreamReconnect(client);
      }
    }
  }

  /// Signs this user in to Seerr through the plugin, and returns whether that
  /// brought Seerr up, which is when the home has to load its rows again.
  Future<bool> configureSeerr(
    MediaServerClient client, {
    String? username,
    String? password,
  }) async {
    final token = client.accessToken;
    if (token == null || token.isEmpty) return false;
    _seerrUsername = username;

    final seerrRepo = await GetIt.instance.getAsync<SeerrRepository>();

    // A session the plugin kept from an earlier sign in is already live, and
    // the home loads its rows with it. Signing in again would swap the Seerr
    // client under those loads and reload the home for nothing.
    if (_pluginAvailable) {
      await seerrRepo.ensureInitialized();
      if (seerrRepo.isAvailable) {
        await _enableSeerrOnceSignedIn(client);
        return false;
      }
    }

    // A cold start can reach this before the server answers the plugin ping, or
    // before the plugin's Seerr session comes up after the restored token is
    // applied. Retry across that window so Seerr recovers on its own instead of
    // staying unavailable until the user opens its settings screen.
    const attemptDelays = [
      Duration.zero,
      Duration(seconds: 3),
      Duration(seconds: 6),
      Duration(seconds: 10),
    ];
    for (final delay in attemptDelays) {
      if (delay > Duration.zero) await Future<void>.delayed(delay);

      if (!_pluginAvailable) {
        // The ping alone would let this device send its settings without
        // having read the server's.
        if (_profileUnread) {
          await syncOnLogin(client, serverId: _signInServerId);
        } else {
          await _refreshAvailabilityStatus(client);
        }
        if (_answeredAt != null && !_pluginAvailable) return false;
        if (!_pluginAvailable) continue;
      }

      try {
        await seerrRepo.bootstrapMoonfinSso(
          jellyfinBaseUrl: client.baseUrl,
          jellyfinToken: token,
          username: username,
          password: password,
        );
        if (seerrRepo.isAvailable) await _enableSeerrOnceSignedIn(client);
        await _refreshAvailabilityStatus(client);
      } catch (_) {
        continue;
      }

      if (seerrRepo.isAvailable) return true;
    }

    return seerrRepo.isAvailable;
  }

  Future<void> _enableSeerrOnceSignedIn(MediaServerClient client) async {
    if (_prefs.get(UserPreferences.seerrEnabled)) return;
    _setLocalSeerrEnabled(true);
    await pushSettings(client);
  }

  Future<void> pushSettings(
    MediaServerClient client, {
    bool force = false,
  }) async {
    await pushSettingsForProfile(
      client,
      profile: syncProfile,
      force: force,
    );
  }

  /// Null unless the settings couldn't go: then what the server answered, or 0
  /// when it said nothing, its nginx answering for it included.
  ///
  /// [force] skips the identity check, since an explicit push means overwrite
  /// whatever the server holds. The snapshot only proves what this device sent
  /// last, not what another device has written since.
  Future<int?> pushSettingsForProfile(
    MediaServerClient client, {
    required String profile,
    bool force = false,
  }) async {
    if (!_prefs.get(UserPreferences.pluginSyncEnabled)) return null;
    if (!_pluginAvailable || (_profileUnread && !force)) {
      _noteUnsentSoon();
      return 0;
    }

    if (!supportedProfiles.contains(profile)) return null;

    final tracked = profile == syncProfile && _tracks(client);
    try {
      if (tracked && _sendFailed && !force) {
        _noteUnsent();
        final resolved = await _fetchResolvedProfile(client, profile);
        if (resolved == null || !_tracks(client)) return 0;
        // Sends what was changed here once the rest is in.
        await _applyServerSettings(
          client,
          profile,
          resolved,
          keepChanges: true,
        );
        return null;
      }

      final payloadProfile = _buildProfileFromLocal();
      final headers = _authHeaders(client);
      if (headers == null) return 0;

      // Pushing a payload the server already has makes the plugin broadcast a
      // settingsUpdated event straight back at this device, and the resulting
      // apply and push echo never converges on its own.
      final snapshotKey = _snapshotKey(client, profile);
      final payloadJson = jsonEncode(payloadProfile);
      if (!force && _lastSyncedProfileJson[snapshotKey] == payloadJson) {
        return null;
      }

      // The app can close before the answer.
      if (tracked) _noteUnsent();
      await _dio.post(
        '${client.baseUrl}/Moonfin/Settings/Profile/$profile',
        data: {'profile': payloadProfile, 'clientId': 'moonfin-flutter'},
        options: Options(
          headers: {...headers, 'Content-Type': 'application/json'},
        ),
      );
      // Only after the POST lands, so a failed push retries on the next change.
      _lastSyncedProfileJson[snapshotKey] = payloadJson;
      // Sent on purpose, it is now what the server holds.
      if (profile == syncProfile) _profileUnread = false;
      if (tracked && _tracks(client)) {
        _sendFailed = false;
        _leftOver = {};
        _changes = {};
        _sharedBefore = jsonDecode(payloadJson) as Map<String, dynamic>;
        // What changed while it was on its way still has to go.
        _noteUnsent();
      }
      return null;
    } catch (error) {
      // Kept on the device, for the next change or the next launch.
      if (tracked && _tracks(client)) {
        _noteUnsent();
        _sendFailed = _unsent().isNotEmpty;
      }
      final status = error is DioException ? error.response?.statusCode : null;
      if (status == null || !MaTvHealth.isAnswer(status)) return 0;
      // A full disk, or an account that may not write: the settings work here
      // and never reach the other devices, which nobody can tell from the app.
      MaTvReports.instance.report(
        MaTvReport(
          kind: 'error',
          where: 'réglages',
          message: 'Réglages refusés par le serveur ($status)',
        ),
      );
      return status;
    }
  }

  Future<void> pushNotificationPrefs(MediaServerClient client) async {
    if (!_pluginAvailable) {
      debugPrint('PluginSync: skip pushNotificationPrefs, plugin unavailable');
      return;
    }

    try {
      final headers = _authHeaders(client);
      if (headers == null) {
        debugPrint('PluginSync: skip pushNotificationPrefs, no auth headers');
        return;
      }

      await _dio.post(
        '${client.baseUrl}/Moonfin/Notifications/Prefs',
        data: {
          'notifyOnNewRequests': _seerrPrefs.notifyOnNewRequests,
          'notifyOnLibraryAdded': _seerrPrefs.notifyOnLibraryAdded,
          'notifyOnIssues': _seerrPrefs.notifyOnIssues,
          'notifyOnNewMedia': _seerrPrefs.notifyOnNewMedia,
        },
        options: Options(
          headers: {...headers, 'Content-Type': 'application/json'},
        ),
      );
    } catch (_) {}
  }

  /// Returns true when the registration POST succeeded and false when it was
  /// skipped or failed, so the caller can queue a retry instead of assuming
  /// the device is enrolled.
  Future<bool> registerPushDevice(
    MediaServerClient client, {
    required String token,
    required String platform,
    required String deviceId,
  }) async {
    if (!_pluginAvailable) {
      debugPrint('PluginSync: skip registerPushDevice, plugin unavailable');
      return false;
    }

    try {
      final headers = _authHeaders(client);
      if (headers == null) {
        debugPrint('PluginSync: skip registerPushDevice, no auth headers');
        return false;
      }

      await _dio.post(
        '${client.baseUrl}/Moonfin/Notifications/Register',
        data: {
          'token': token,
          'platform': platform,
          'deviceId': deviceId,
        },
        options: Options(
          headers: {...headers, 'Content-Type': 'application/json'},
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> unregisterPushDevice(
    MediaServerClient client, {
    required String deviceId,
  }) async {
    if (!_pluginAvailable) return;

    try {
      final headers = _authHeaders(client);
      if (headers == null) return;

      await _dio.delete(
        '${client.baseUrl}/Moonfin/Notifications/Register',
        data: {'deviceId': deviceId},
        options: Options(
          headers: {...headers, 'Content-Type': 'application/json'},
        ),
      );
    } catch (_) {}
  }

  /// Pass `requireAvailable: false` from callers that run before the plugin
  /// ping has resolved, such as the home rows. The request is then attempted
  /// regardless and a missing plugin simply comes back null.
  Future<List<String>?> fetchCustomCollectionOrder(
    MediaServerClient client,
    String collectionId, {
    bool requireAvailable = true,
  }) async {
    if (requireAvailable && !_pluginAvailable) return null;
    final headers = _authHeaders(client);
    if (headers == null) return null;

    try {
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Collections/$collectionId/Order',
        options: Options(headers: headers),
      );
      if (response.statusCode == 200 && response.data is List) {
        return List<String>.from(response.data as List);
      }
    } catch (_) {}
    return null;
  }

  Future<bool> saveCustomCollectionOrder(
    MediaServerClient client,
    String collectionId,
    List<String> itemIds,
  ) async {
    if (!_pluginAvailable) return false;
    final headers = _authHeaders(client);
    if (headers == null) return false;

    try {
      final response = await _dio.post(
        '${client.baseUrl}/Moonfin/Collections/$collectionId/Order',
        data: itemIds,
        options: Options(
          headers: {...headers, 'Content-Type': 'application/json'},
        ),
      );
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {}
    return false;
  }

  Future<bool> pullSettingsForProfile(
    MediaServerClient client, {
    required String profile,
  }) async {
    try {
      if (!supportedProfiles.contains(profile)) return false;
      if (!_pluginAvailable) return false;

      await _refreshCustomThemes(client);

      final resolved = await _fetchResolvedProfile(client, profile);
      if (resolved == null) {
        return false;
      }
      await _applyServerSettings(client, profile, resolved);

      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes the stored copy of [profile] on the server and puts every synced
  /// setting on this device back to its default.
  ///
  /// Global takes the whole settings file with it, because the plugin has no
  /// way to clear the base layer while device profiles still sit on top of it.
  Future<bool> resetProfileToDefaults(
    MediaServerClient client, {
    required String profile,
  }) async {
    if (!_pluginAvailable) return false;
    if (!_prefs.get(UserPreferences.pluginSyncEnabled)) return false;
    if (!supportedProfiles.contains(profile)) return false;

    final headers = _authHeaders(client);
    if (headers == null) return false;

    // A push queued by an earlier edit would put the old settings back moments
    // after the delete, so drop it before anything is removed.
    _pushDebounceTimer?.cancel();

    try {
      await _dio.delete(
        profile == 'global'
            ? '${client.baseUrl}/Moonfin/Settings'
            : '${client.baseUrl}/Moonfin/Settings/Profile/$profile',
        options: Options(headers: headers),
      );
    } catch (_) {
      return false;
    }

    // Nothing this device sent still stands, so a later push must not be
    // skipped for matching a snapshot the server no longer holds.
    if (profile == 'global') {
      _lastSyncedProfileJson.clear();
    } else {
      _lastSyncedProfileJson.remove(_snapshotKey(client, profile));
    }

    await _restoreLocalDefaults();
    _forgetChanges(client);

    // Admin defaults, plus the global profile when this was a device one, are
    // what the profile resolves to from here on.
    await pullSettingsForProfile(client, profile: profile);

    return true;
  }

  /// Drops the stored value of every setting a profile carries so each one
  /// reads its built-in default again.
  ///
  /// Guarded and batched the way the apply path is, because these writes must
  /// not read back as a local edit and push themselves straight to the server
  /// that was just cleared.
  Future<void> _restoreLocalDefaults() async {
    _isSyncingFromServer = true;
    try {
      await _prefs.batchNotifications(_restoreLocalDefaultsUnbatched);
    } finally {
      _isSyncingFromServer = false;
    }
  }

  Future<void> _restoreLocalDefaultsUnbatched() async {
    // removePreference rather than a plain store delete, because reads fall
    // back to the unscoped key when the scoped one is gone, and a value from
    // before per-server scoping would resurface instead of the default.
    for (final field in syncedFields) {
      // The API keys come from the server rather than from anything the user
      // typed here, so wiping them would stop ratings loading with nothing the
      // user could do about it.
      if (field.receiveOnly) continue;
      await _prefs.removePreference(field.pref);
    }

    // The settings the field table can't describe, cleared by hand.
    for (final pref in <Preference<dynamic>>[
      UserPreferences.sinceYouWatchedNumRows,
      UserPreferences.mediaBarMode,
      UserPreferences.mediaBarEnabled,
      UserPreferences.mediaBarContentType,
      UserPreferences.enabledRatings,
      UserPreferences.homeSectionsJson,
    ]) {
      await _prefs.removePreference(pref);
    }

    await _seerrPrefs.setRowsConfig(SeerrRowConfig.defaults());

    // The nav chrome takes its position from this notifier rather than from
    // the store, so it would sit in the old spot until the next launch.
    final navbarPos = _prefs.get(UserPreferences.navbarPosition);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      NavigationLayout.positionNotifier.value = navbarPos;
    });
  }

  Future<Map<String, dynamic>?> _ping(MediaServerClient client) async {
    final headers = _authHeaders(client);
    if (headers == null) return null;

    _pingNotFound = false;
    _pingFailure = 'réponse illisible';
    try {
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Ping',
        options: Options(headers: headers),
      );
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      _pingNotFound = status == 404;
      _pingFailure = '${status ?? e.type.name}';
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> _fetchSeerrConfig(
    MediaServerClient client,
  ) async {
    final headers = _authHeaders(client);
    if (headers == null) return null;

    try {
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Seerr/Config',
        options: Options(headers: headers),
      );
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> _fetchResolvedProfile(
    MediaServerClient client,
    String profile,
  ) async {
    final headers = _authHeaders(client);
    if (headers == null) return null;

    _profileFailure = 'réponse illisible';
    try {
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Settings/Resolved/$profile',
        options: Options(headers: headers),
      );
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
    } on DioException catch (e) {
      _profileFailure = '${e.response?.statusCode ?? e.type.name}';
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> fetchSimilarItems(
    MediaServerClient client,
    String itemId, {
    int limit = 100,
  }) async {
    final headers = _authHeaders(client);
    if (headers == null) return null;

    try {
      // Moonbase needs the user to work out which libraries the caller may see, and it
      // answers with nothing at all when it can't resolve one.
      final userId = client.userId;
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Items/$itemId/Similar',
        queryParameters: {
          'limit': limit,
          if (userId != null && userId.isNotEmpty) 'userId': userId,
        },
        options: Options(headers: headers),
      );
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[PluginSyncService] fetchSimilarItems failed: $e');
    }
    return null;
  }

  /// The seasonal Home row Moonbase built for this user. [country] is the
  /// viewer's two letter code, ZZ for "other", or null to let the server fall
  /// back to its own.
  Future<Map<String, dynamic>?> fetchSeasonalRow(
    MediaServerClient client, {
    String? country,
  }) async {
    final headers = _authHeaders(client);
    if (headers == null) return null;

    try {
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Seasonal/Row',
        queryParameters: {'country': ?country},
        options: Options(headers: headers),
      );
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[PluginSyncService] fetchSeasonalRow failed: $e');
    }
    return null;
  }

  Future<dynamic> _fetchThemesPayload(MediaServerClient client) async {
    final headers = _authHeaders(client);
    if (headers == null) return null;

    try {
      final response = await _dio.get(
        '${client.baseUrl}/Moonfin/Themes',
        options: Options(headers: headers),
      );
      return response.data;
    } catch (_) {
      return null;
    }
  }

  Iterable<dynamic> _extractThemeObjects(dynamic payload) {
    if (payload is List) {
      return payload;
    }
    if (payload is Map) {
      final map = payload.cast<String, dynamic>();
      final themes = map['themes'];
      if (themes is List) {
        return themes;
      }
      final items = map['items'];
      if (items is List) {
        return items;
      }
      final values = map.values.whereType<Map>().toList();
      if (values.isNotEmpty) {
        return values;
      }
    }
    return const [];
  }

  String _sanitizeThemeCacheFileNameStem(String id) {
    final trimmed = id.trim().toLowerCase();
    final sanitized = trimmed.replaceAll(RegExp(r'[^a-z0-9_-]+'), '_');
    return sanitized.isEmpty ? 'theme' : sanitized;
  }

  Future<Directory?> _getThemeCacheDirectory(
    MediaServerClient client, {
    String? serverId,
  }) async {
    try {
      final baseDirectory = await GetIt.instance<StoragePathService>()
          .getThemeCacheDir();
      final effectiveServerId = serverId ?? _activeThemeCacheServerId;
      final scopedDirectory = Directory(
        '${baseDirectory.path}/${_serverSyncKey(client, serverId: effectiveServerId)}',
      );
      if (!await scopedDirectory.exists()) {
        await scopedDirectory.create(recursive: true);
      }
      return scopedDirectory;
    } catch (_) {
      return null;
    }
  }

  Future<List<ThemeSpec>> _loadCachedCustomThemes(
    Directory cacheDirectory,
  ) async {
    final specs = <ThemeSpec>[];
    if (!await cacheDirectory.exists()) {
      return specs;
    }

    final files =
        cacheDirectory
            .listSync()
            .whereType<File>()
            .where((file) => file.path.toLowerCase().endsWith('.json'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final file in files) {
      try {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          continue;
        }

        specs.add(ThemeSpec.fromJson(Map<String, dynamic>.from(decoded)));
      } catch (_) {}
    }

    return specs;
  }

  Future<void> _writeCachedCustomThemes(
    Directory cacheDirectory,
    List<ThemeSpec> specs,
  ) async {
    if (!await cacheDirectory.exists()) {
      await cacheDirectory.create(recursive: true);
    }

    final desiredFileNames = <String>{};
    const encoder = JsonEncoder.withIndent('  ');

    for (final spec in specs) {
      final fileName = '${_sanitizeThemeCacheFileNameStem(spec.id)}.json';
      desiredFileNames.add(fileName);

      final file = File('${cacheDirectory.path}/$fileName');
      final json = encoder.convert(spec.toJson());
      await file.writeAsString(json);
    }

    final existingFiles = cacheDirectory.listSync().whereType<File>().where(
      (file) => file.path.toLowerCase().endsWith('.json'),
    );

    for (final file in existingFiles) {
      final fileName = file.uri.pathSegments.isNotEmpty
          ? file.uri.pathSegments.last
          : '';
      if (!desiredFileNames.contains(fileName)) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
  }

  void _clearMissingCustomThemeSelection() {
    final customThemeId = _prefs.get(UserPreferences.customThemeId);
    if (customThemeId.isNotEmpty &&
        !ThemeRegistry.availableThemes.containsKey(customThemeId)) {
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.customThemeId),
        '',
      );
      _prefs.notifyPreferenceChanged();
    }
  }

  Future<Directory?> _hydrateCachedThemes(
    MediaServerClient client, {
    String? serverId,
  }) async {
    final cacheDirectory = await _getThemeCacheDirectory(
      client,
      serverId: serverId,
    );

    if (cacheDirectory == null) {
      return null;
    }

    final cachedSpecs = await _loadCachedCustomThemes(cacheDirectory);
    ThemeRegistry.replaceCustomThemes(cachedSpecs);
    return cacheDirectory;
  }

  Future<void> _refreshCustomThemes(
    MediaServerClient client, {
    String? serverId,
  }) async {
    final cacheDirectory = await _hydrateCachedThemes(
      client,
      serverId: serverId,
    );

    final payload = await _fetchThemesPayload(client);
    if (payload == null) {
      _clearMissingCustomThemeSelection();
      return;
    }

    final objects = _extractThemeObjects(payload);
    final specs = <ThemeSpec>[];

    for (final entry in objects) {
      if (entry is! Map) continue;
      try {
        specs.add(ThemeSpec.fromJson(Map<String, dynamic>.from(entry)));
      } catch (_) {}
    }

    ThemeRegistry.replaceCustomThemes(specs);

    if (cacheDirectory != null) {
      try {
        await _writeCachedCustomThemes(cacheDirectory, specs);
      } catch (_) {}
    }

    _clearMissingCustomThemeSelection();
  }

  void _preserveLocalKeyWhenServerEmpty(
    Map<String, dynamic> resolved,
    String serverKey,
    Preference<String> pref,
  ) {
    final serverVal = resolved[serverKey] as String?;
    if (serverVal == null || serverVal.isEmpty || serverVal == 'null') {
      final localVal = _store.get(_prefs.getEffectivePreference(pref));
      if (localVal.isNotEmpty && localVal != 'null') {
        resolved[serverKey] = localVal;
      }
    }
  }

  String _who(MediaServerClient client) =>
      '${client.baseUrl}|${client.accessToken}';

  /// Whether what is known of the changes made here is about the person
  /// [client] is signed in as.
  bool _tracks(MediaServerClient client) =>
      _sharedBeforeFor == _who(client) && _sharedScope == _settingsScope();

  /// The server and the person the settings read right now belong to. Null
  /// before anyone signed in.
  String? _settingsScope() {
    final server = (_store.getString('pref_last_server_id') ?? '').trim();
    final user = (_store.getString('pref_last_user_id') ?? '').trim();
    return server.isEmpty || user.isEmpty ? null : '${server}_$user';
  }

  static String _unsentKey(String scope) => 'vjod_settings_unsent_$scope';

  Map<String, dynamic> _sharedNow() =>
      jsonDecode(jsonEncode(_buildProfileFromLocal())) as Map<String, dynamic>;

  /// Before the first sign-in of a launch, or someone else's: what is on the
  /// device is what was last agreed on, but for the changes that never went.
  /// The tries that follow keep the first copy.
  void _rememberShared(MediaServerClient client) {
    final scope = _settingsScope();
    if (_sharedBeforeFor == _who(client) && _sharedScope == scope) return;
    _unsentTimer?.cancel();
    _sharedBeforeFor = _who(client);
    _sharedScope = scope;
    _sendFailed = false;
    _leftOver = {};
    try {
      final kept = scope == null ? null : _store.getString(_unsentKey(scope));
      if (kept != null) {
        _leftOver = Map<String, int>.from(jsonDecode(kept) as Map);
      }
    } catch (_) {}
    _agreeOnLocal();
  }

  void _agreeOnLocal() {
    _changes = {};
    _sharedBefore = null;
    try {
      _sharedBefore = _sharedNow();
    } catch (_) {}
  }

  /// What is on the device wasn't chosen by the viewer: none of it is theirs
  /// to keep over the server's.
  void _forgetChanges(MediaServerClient client) {
    if (!_tracks(client)) return;
    _leftOver = {};
    _agreeOnLocal();
    _keepUnsent();
  }

  /// The settings waiting to be sent, and since when.
  Map<String, int> _unsent() {
    final oldest = clock.now().subtract(_unsentLifetime).millisecondsSinceEpoch;
    return {
      for (final entry in _leftOver.entries)
        if (entry.value >= oldest) entry.key: entry.value,
      for (final entry in _changes.entries)
        if (entry.value.at >= oldest) entry.key: entry.value.at,
    };
  }

  /// Not at every write: a page of settings makes several in a row.
  void _noteUnsentSoon() {
    if (_sharedBefore == null) return;
    _unsentTimer?.cancel();
    _unsentTimer = Timer(_pushDebounce, _noteUnsent);
  }

  /// Finds what was changed here since [_sharedBefore], and keeps it on the
  /// device.
  void _noteUnsent() {
    _unsentTimer?.cancel();
    final before = _sharedBefore;
    if (before == null || _sharedScope != _settingsScope()) return;
    try {
      final at = clock.now().millisecondsSinceEpoch;
      final changes = <String, ({int at, String value})>{};
      for (final entry in _sharedNow().entries) {
        // The app turns Seerr on and off by itself with each answer.
        if (entry.key == 'seerrEnabled' ||
            _localAmbianceKeys.contains(entry.key)) {
          continue;
        }
        final value = jsonEncode(entry.value);
        if (value == jsonEncode(before[entry.key])) continue;
        final known = _changes[entry.key];
        changes[entry.key] = known != null && known.value == value
            ? known
            : (at: at, value: value);
      }
      _changes = changes;
      _keepUnsent();
    } catch (_) {}
  }

  /// Only the names: the values are the device's own settings, which nothing
  /// replaces until the server's profile is read.
  void _keepUnsent() {
    final scope = _sharedScope;
    if (scope == null) return;
    final key = _unsentKey(scope);
    final unsent = _unsent();
    if (unsent.isEmpty) {
      if (_store.containsKey(key)) unawaited(_store.remove(key));
      return;
    }
    final json = jsonEncode(unsent);
    if (_store.getString(key) != json) unawaited(_store.setString(key, json));
  }

  /// The shared settings changed on this device that the server doesn't have
  /// yet.
  Map<String, dynamic> _changedHere(Map<String, dynamic> resolved) {
    if (_sharedBefore == null || _sharedScope != _settingsScope()) {
      return const {};
    }
    _noteUnsent();
    try {
      final now = _sharedNow();
      return {
        for (final key in _unsent().keys)
          if (now.containsKey(key) &&
              jsonEncode(now[key]) != jsonEncode(resolved[key]))
            key: now[key],
      };
    } catch (_) {
      return const {};
    }
  }

  /// [keepChanges] leaves what was changed here while the server's profile
  /// couldn't be read, or since a push failed, takes the rest from it, then
  /// sends the whole unless told not to.
  Future<void> _applyServerSettings(
    MediaServerClient client,
    String profile,
    Map<String, dynamic> resolved, {
    bool keepChanges = false,
    bool send = true,
  }) async {
    final mine = keepChanges && (_profileUnread || _sendFailed)
        ? _changedHere(resolved)
        : const <String, dynamic>{};
    final since = _unsent();
    if (mine.isNotEmpty) resolved = {...resolved, ...mine};

    // Batched so the dozens of pref writes below collapse into one listener
    // notification instead of one per key. Every notification makes the nav
    // chrome reload its libraries from the server.
    //
    // The guard has to span the whole batch call, because batchNotifications
    // flushes its one deferred notification in its own finally. A guard
    // cleared inside the action would already be down when that flush lands,
    // and the sync listener would read the apply as a local edit.
    _isSyncingFromServer = true;
    try {
      await _prefs.batchNotifications(
        () => _applyServerSettingsUnbatched(resolved),
      );
    } finally {
      _isSyncingFromServer = false;
      // Even when a setting didn't apply: the ones before it came from the
      // server, nobody changed them here.
      if (_tracks(client)) {
        _leftOver = {for (final key in mine.keys) key: ?since[key]};
        _agreeOnLocal();
        _keepUnsent();
      }
    }

    _profileUnread = false;
    _sendFailed = !send && mine.isNotEmpty;

    // Local now matches the server for every synced field, so a later push of
    // this same payload is the echo of this apply and gets skipped.
    try {
      _lastSyncedProfileJson[_snapshotKey(client, profile)] = jsonEncode(
        _buildProfileFromLocal(),
      );
    } catch (_) {}

    if (mine.isNotEmpty) {
      _lastSyncedProfileJson.remove(_snapshotKey(client, profile));
      if (send) unawaited(pushSettingsForProfile(client, profile: profile));
    }
  }

  /// Reglages choisis par l'ambiance : jamais repris du serveur.
  static const _localAmbianceKeys = {
    'visualTheme',
    'customThemeId',
    'mediaBarSourceType',
    'mediaBarTrailerPreview',
    'mediaBarTrailerAudio',
    'previewAudioEnabled',
    'episodePreviewEnabled',
    'detailShowTechnicalDetails',
    'use24HourClock',
    'playbackTimeAboveLeft',
    'playbackTimeAboveCenter',
    'playbackTimeAboveRight',
    'playbackTimeBelowLeft',
    'playbackTimeBelowCenter',
    'playbackTimeBelowRight',
  };

  Future<void> _applyServerSettingsUnbatched(
    Map<String, dynamic> resolved,
  ) async {
    final serverId = (_store.getString('pref_last_server_id') ?? '').trim();
    if (serverId.isNotEmpty) {
      // When the server profile carries no API key, keep the locally stored
      // one. Both fallbacks must run before the field table is applied,
      // otherwise _applySyncedField has already wiped the local value.
      _preserveLocalKeyWhenServerEmpty(resolved, 'tmdbApiKey', UserPreferences.tmdbApiKey);
      _preserveLocalKeyWhenServerEmpty(resolved, 'mdblistApiKey', UserPreferences.mdblistApiKey);

      // Everything describable as a key, preference and codec comes from one table, so
      // the send and receive directions can't drift apart. The settings that need
      // real logic follow below.
      for (final field in syncedFields) {
        // L'ambiance reste propre a cet appareil : un Moonfin officiel ou le
        // web Moonbase ne connait pas VJOD ni Ecrin et renvoie le theme Moonfin.
        if (_localAmbianceKeys.contains(field.serverKey)) continue;
        _applySyncedField(resolved, field);
      }
    }

    _applySinceYouWatchedNumRows(resolved);
    _applyMediaBarContentType(resolved);
    _applyHomeRowImageTypes(resolved);
    if (resolved['mdblistRatingSources'] is List) {
      final sources = (resolved['mdblistRatingSources'] as List)
          .cast<String>()
          .map((s) => _serverToClientRatingSource[s] ?? s)
          .join(',');
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.enabledRatings),
        sources,
      );
    }

    // Prefer the full homeSections layout when present which unlike homeRowOrder it
    // carries dynamic and disabled rows. home_sections_config is per-server
    // scoped, so the payload is applied as-is.
    final homeSectionsRaw = resolved['homeSections'];
    var appliedHomeSections = false;

    if (homeSectionsRaw is List) {
      final parsed = <HomeSectionConfig>[
        for (final e in homeSectionsRaw)
          if (e is Map && HomeSectionConfig.isSupportedJson(Map<String, dynamic>.from(e)))
            HomeSectionConfig.fromJson(Map<String, dynamic>.from(e)),
      ];
      if (parsed.isNotEmpty) {
        parsed.sort((a, b) => a.order.compareTo(b.order));
        final sections = <HomeSectionConfig>[];
        var order = 0;
        for (final c in parsed) {
          sections.add(c.copyWith(order: order++));
          // External list and calendar rows are also gated by their own toggle, so
          // flip it to match the layout moonbase pushed or the row stays hidden.
          // Awaited so its notification lands inside the batch rather than
          // after the sync guard has dropped.
          final toggle = _rowEnabledPreference(c.type);
          if (toggle != null) {
            await _prefs.set(toggle, c.enabled);
          }
        }
        // Custom rows the profile doesn't mention haven't been pushed from here yet, so
        // keep them instead of letting the incoming layout drop them. Matching is on
        // pluginSection because an edit changes stableId and would leave a stale copy.
        final incomingCustom = sections
            .where((s) => s.isPluginDynamic && s.pluginSource == HomeSectionPluginSource.custom)
            .map((s) => s.pluginSection)
            .toSet();
        final existingCustom = _prefs.homeSectionsConfig.where(
          (c) =>
              c.isPluginDynamic &&
              c.pluginSource == HomeSectionPluginSource.custom &&
              !incomingCustom.contains(c.pluginSection),
        );
        for (final custom in existingCustom) {
          sections.add(custom.copyWith(order: order++));
        }
        // Seerr slider rows go missing when a client from before them saves
        // the layout, since it drops sections it can't read. They can't be
        // removed by hand, so a missing one was lost rather than deleted.
        final incomingSliders = sections
            .where(isSeerrSliderSection)
            .map((s) => s.stableId)
            .toSet();
        for (final slider in _prefs.homeSectionsConfig.where(
          (c) => isSeerrSliderSection(c) && !incomingSliders.contains(c.stableId),
        )) {
          sections.add(slider.copyWith(order: order++));
        }
        _appendDisabledBuiltinSections(sections, order);
        await _raiseSinceYouWatchedRowCount(sections);
        await _prefs.setHomeSectionsConfig(sections);
        await _syncSeerrHomeRowsWithSections(sections);
        appliedHomeSections = true;
      }
    }

    if (!appliedHomeSections && resolved['homeRowOrder'] is List) {
      final serverOrder = (resolved['homeRowOrder'] as List).cast<String>();
      // Preserve any plugin-discovered dynamic sections so they survive a
      // server-driven preference sync.
      final pluginEntries = _prefs.homeSectionsConfig
          .where((c) => c.isPluginDynamic)
          .toList(growable: false);
      if (serverOrder.isEmpty) {
        await _applyFallbackHomeRows(preserve: pluginEntries);
      } else {
        final sections = <HomeSectionConfig>[];
        var order = 0;
        for (final name in serverOrder) {
          final type = prefs.HomeSectionType.fromSerialized(name);
          if (type == prefs.HomeSectionType.none) continue;
          sections.add(
            HomeSectionConfig(type: type, enabled: true, order: order++),
          );
        }
        if (sections.isEmpty) {
          await _applyFallbackHomeRows(preserve: pluginEntries);
        } else {
          final enabledTypes = sections.map((s) => s.type).toSet();
          for (final type in prefs.HomeSectionType.values) {
            if (type == prefs.HomeSectionType.none) continue;
            if (_isTmdbSectionType(type)) {
              final localEnabled = _prefs.get(_tmdbPrefForType(type));
              final idx = sections.indexWhere((s) => s.type == type);
              if (idx >= 0) {
                sections[idx] = sections[idx].copyWith(enabled: localEnabled);
              } else {
                sections.add(
                  HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
                );
              }
              continue;
            }
            if (type == prefs.HomeSectionType.radarrCalendar) {
              final localEnabled = _prefs.get(UserPreferences.enableRadarrCalendar);
              final idx = sections.indexWhere((s) => s.type == type);
              if (idx >= 0) {
                sections[idx] = sections[idx].copyWith(enabled: localEnabled);
              } else {
                sections.add(
                  HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
                );
              }
              continue;
            }
            if (type == prefs.HomeSectionType.sonarrCalendar) {
              final localEnabled = _prefs.get(UserPreferences.enableSonarrCalendar);
              final idx = sections.indexWhere((s) => s.type == type);
              if (idx >= 0) {
                sections[idx] = sections[idx].copyWith(enabled: localEnabled);
              } else {
                sections.add(
                  HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
                );
              }
              continue;
            }
            if (!enabledTypes.contains(type)) {
              sections.add(
                HomeSectionConfig(
                  type: type,
                  enabled: _isOnByDefaultWhenMissing(type),
                  order: order++,
                ),
              );
            }
          }
          for (final entry in pluginEntries) {
            sections.add(entry.copyWith(order: order++));
          }
          await _prefs.setHomeSectionsConfig(sections);
          await _syncSeerrHomeRowsWithSections(sections);
        }
      }
    }

    if (resolved['seerrRows'] is Map<String, dynamic>) {
      final rowsData = resolved['seerrRows'] as Map<String, dynamic>;
      if (rowsData['rowOrder'] is List) {
        final serverOrder = (rowsData['rowOrder'] as List).cast<String>();
        if (serverOrder.isNotEmpty) {
          final configs = <SeerrRowConfig>[];
          var order = 0;
          for (final name in serverOrder) {
            final type = prefs.SeerrRowType.fromSerialized(name);
            configs.add(
              SeerrRowConfig(type: type, enabled: true, order: order++),
            );
          }
          final enabledTypes = configs.map((c) => c.type).toSet();
          for (final type in prefs.SeerrRowType.values) {
            if (!enabledTypes.contains(type)) {
              configs.add(
                SeerrRowConfig(type: type, enabled: false, order: order++),
              );
            }
          }
          await _seerrPrefs.setRowsConfig(configs);
        }
      }
    }

    _prefs.notifyPreferenceChanged();

    final currentNavbarPos = _prefs.get(UserPreferences.navbarPosition);
    final navbarPos = NavigationLayout.sanitizeNavbarPosition(
      currentNavbarPos,
    );
    if (currentNavbarPos != navbarPos) {
      await _prefs.set(UserPreferences.navbarPosition, navbarPos);
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      NavigationLayout.positionNotifier.value = navbarPos;
    });
  }

  Future<void> _applyFallbackHomeRows({
    List<HomeSectionConfig> preserve = const [],
  }) async {
    const fallbackEnabled = <prefs.HomeSectionType>[
      prefs.HomeSectionType.resume,
      prefs.HomeSectionType.nextUp,
      prefs.HomeSectionType.latestMedia,
    ];

    final sections = <HomeSectionConfig>[];
    var order = 0;

    for (final type in fallbackEnabled) {
      sections.add(
        HomeSectionConfig(type: type, enabled: true, order: order++),
      );
    }

    for (final type in prefs.HomeSectionType.values) {
      if (type == prefs.HomeSectionType.none ||
          fallbackEnabled.contains(type)) {
        continue;
      }
      if (_isTmdbSectionType(type)) {
        final localEnabled = _prefs.get(_tmdbPrefForType(type));
        sections.add(
          HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
        );
        continue;
      }
      if (type == prefs.HomeSectionType.radarrCalendar) {
        final localEnabled = _prefs.get(UserPreferences.enableRadarrCalendar);
        sections.add(
          HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
        );
        continue;
      }
      if (type == prefs.HomeSectionType.sonarrCalendar) {
        final localEnabled = _prefs.get(UserPreferences.enableSonarrCalendar);
        sections.add(
          HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
        );
        continue;
      }
      if (type == prefs.HomeSectionType.seasonal) {
        final localEnabled = _prefs.get(UserPreferences.seasonalRowEnabled);
        sections.add(
          HomeSectionConfig(type: type, enabled: localEnabled, order: order++),
        );
        continue;
      }
      sections.add(
        HomeSectionConfig(type: type, enabled: false, order: order++),
      );
    }

    for (final entry in preserve) {
      sections.add(entry.copyWith(order: order++));
    }

    await _prefs.setHomeSectionsConfig(sections);
    await _syncSeerrHomeRowsWithSections(sections);
  }

  /// Appends a disabled entry for every built-in HomeSectionType not already in
  /// [sections] so the settings UI shows every toggle. Returns the next order.
  ///
  /// A section the profile doesn't mention carries no opinion, so it lands
  /// disabled rather than being re-derived from a toggle preference that
  /// defaults to on. The preferences stay untouched because the profile's own
  /// synced fields already set them, and writing false would push that back.
  /// The seasonal row is the exception: a layout that leaves it out still
  /// travels with its synced toggle, so the toggle decides.
  int _appendDisabledBuiltinSections(
    List<HomeSectionConfig> sections,
    int order,
  ) {
    final present = sections.map((s) => s.type).toSet();
    for (final type in prefs.HomeSectionType.values) {
      if (type == prefs.HomeSectionType.none || present.contains(type)) {
        continue;
      }
      final enabled =
          _isOnByDefaultWhenMissing(type) ||
          (type == prefs.HomeSectionType.seasonal &&
              _prefs.get(UserPreferences.seasonalRowEnabled));
      sections.add(
        HomeSectionConfig(type: type, enabled: enabled, order: order++),
      );
    }
    return order;
  }

  /// Sections a layout pushed by an older client can't mention, since they
  /// didn't exist then. They show up on their own like on a fresh install,
  /// and a viewer who switches one off keeps it off because the layout then
  /// lists it.
  static bool _isOnByDefaultWhenMissing(prefs.HomeSectionType type) =>
      type == prefs.HomeSectionType.seerrForYou ||
      type == prefs.HomeSectionType.seerrMyRequests ||
      type == prefs.HomeSectionType.seerrBecause ||
      type == prefs.HomeSectionType.seerrSagas ||
      type == prefs.HomeSectionType.seerrGems ||
      type == prefs.HomeSectionType.seerrUpcoming ||
      type == prefs.HomeSectionType.familyNight ||
      type == prefs.HomeSectionType.top10Movies ||
      type == prefs.HomeSectionType.top10Series ||
      type == prefs.HomeSectionType.frenchMovies ||
      type == prefs.HomeSectionType.frenchSeries ||
      type == prefs.HomeSectionType.frenchClassics ||
      type == prefs.HomeSectionType.surprise ||
      type.isVjodRow;

  /// Seerr home rows keep their own copy of the enabled state that the settings
  /// screens write alongside the section layout, so mirror it here too. Without
  /// this the home view gates Seerr rows on stale values after a sync.
  Future<void> _syncSeerrHomeRowsWithSections(
    List<HomeSectionConfig> sections,
  ) async {
    final enabledByType = {
      for (final section in sections) section.type: section.enabled,
    };
    final updated = _seerrPrefs.homeRowsConfig
        .map(
          (row) => row.copyWith(
            enabled: enabledByType[row.type.homeSectionType] ?? false,
          ),
        )
        .toList();
    await _seerrPrefs.setHomeRowsConfig(updated);
  }

  /// Applies one table-driven field from an incoming profile.
  void _applySyncedField(Map<String, dynamic> data, SyncedField field) {
    switch (field.codec) {
      case SyncCodec.boolean:
        _applyBool(data, field.serverKey, field.pref as Preference<bool>);
      case SyncCodec.integer:
      case SyncCodec.textAsInt:
        _applyInt(data, field.serverKey, field.pref);
      case SyncCodec.text:
        _applyString(data, field.serverKey, field.pref,
            normalize: field.normalize);
      case SyncCodec.enumName:
        _applyString(data, field.serverKey, field.pref,
            enumValues: field.enumValues);
      case SyncCodec.intAsText:
        _applyString(data, field.serverKey, field.pref, intFromString: true);
      case SyncCodec.decimal:
        _applyDouble(data, field.serverKey, field.pref as Preference<double>);
      case SyncCodec.colorAsText:
        _applyColor(data, field.serverKey, field.pref as Preference<int>);
      case SyncCodec.csvList:
        _applyStringList(
            data, field.serverKey, field.pref as Preference<String>);
    }
  }

  /// Serializes one table-driven field for the outgoing profile.
  dynamic _encodeSyncedField(SyncedField field) {
    switch (field.codec) {
      case SyncCodec.boolean:
      case SyncCodec.integer:
      case SyncCodec.text:
      case SyncCodec.decimal:
        return _prefs.get(field.pref);
      case SyncCodec.enumName:
        return (_prefs.get(field.pref) as Enum).name;
      case SyncCodec.intAsText:
        return _prefs.get(field.pref).toString();
      case SyncCodec.textAsInt:
        return int.tryParse(_prefs.get(field.pref) as String) ??
            field.fallbackInt ??
            0;
      case SyncCodec.colorAsText:
        return _formatArgb(_prefs.get(field.pref) as int);
      case SyncCodec.csvList:
        return _csvToList(field.pref as Preference<String>);
    }
  }

  void _applyDouble(
    Map<String, dynamic> data,
    String serverKey,
    Preference<double> pref,
  ) {
    // JSON hands back an int when the value has no fractional part.
    final value = data[serverKey];
    if (value is num) {
      _store.set(_prefs.getEffectivePreference(pref), value.toDouble());
    }
  }

  void _applyColor(
    Map<String, dynamic> data,
    String serverKey,
    Preference<int> pref,
  ) {
    final value = data[serverKey];
    if (value is! String) return;

    final parsed = _parseArgb(value);
    if (parsed == null) return;
    _store.set(_prefs.getEffectivePreference(pref), parsed);
  }

  /// Reads a #AARRGGBB or #RRGGBB colour, returning null for anything else.
  static int? _parseArgb(String value) {
    var hex = value.trim();
    if (hex.startsWith('#')) hex = hex.substring(1);
    if (hex.length == 6) hex = 'FF$hex';
    if (hex.length != 8) return null;
    return int.tryParse(hex, radix: 16);
  }

  static String _formatArgb(int value) =>
      '#${value.toRadixString(16).padLeft(8, '0').toUpperCase()}';

  // Reads the media bar item types, ignoring anything outside the known set.
  //
  // This used to arrive under mediaBarSourceType, which the other clients use to say where
  // the media bar draws from rather than which item types it shows. Their "library" landed
  // here as an item type and stuck, leaving the picker displaying a value it never offered.
  void _applyMediaBarContentType(Map<String, dynamic> data) {
    final value = _readString(data, 'mediaBarContentType');
    if (value == null) return;

    _store.set(
      _prefs.getEffectivePreference(UserPreferences.mediaBarContentType),
      UserPreferences.normalizeMediaBarContentType(value),
    );
  }

  // Rows the list leaves out keep their local value, since it only names rows someone
  // picked a type for.
  void _applyHomeRowImageTypes(Map<String, dynamic> data) {
    final value = _readString(data, 'homeRowImageTypes');
    if (value == null) return;

    decodeHomeRowImageTypes(value).forEach((type, imageType) {
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.homeRowImageType(type)),
        imageType,
      );
    });
  }

  void _applyBool(
    Map<String, dynamic> data,
    String serverKey,
    Preference<bool> pref,
  ) {
    final value = data[serverKey];
    if (value is bool) {
      _store.set(_prefs.getEffectivePreference(pref), value);
      if (pref == UserPreferences.seerrEnabled) {
        _seerrPrefs.setEnabled(value);
      }
    }
  }

  void _applyInt(
    Map<String, dynamic> data,
    String serverKey,
    Preference<dynamic> pref,
  ) {
    final value = data[serverKey];
    if (value is int) {
      final effective = _prefs.getEffectivePreference(pref);
      if (effective.defaultValue is String) {
        _store.set(effective as Preference<String>, value.toString());
      } else {
        _store.set(effective as Preference<int>, value);
      }
    }
  }

  /// A layout carries which Since You Watched rows are on but not how many of
  /// them render, which is a separate count, so three of those rows arrive
  /// against a count of one and only the first appears.
  ///
  /// Raised, never lowered. A row the layout left off is already hidden by its
  /// own toggle, so lowering would gain nothing and would undo a count set
  /// higher on purpose.
  Future<void> _raiseSinceYouWatchedRowCount(
    List<HomeSectionConfig> sections,
  ) async {
    var highest = 0;
    for (final section in sections) {
      if (!section.enabled) continue;
      final row = section.type.sinceYouWatchedRow;
      if (row > highest) highest = row;
    }
    if (highest <= _prefs.get(UserPreferences.sinceYouWatchedNumRows).value) {
      return;
    }
    for (final option in prefs.SinceYouWatchedNumRows.values) {
      if (option.value != highest) continue;
      await _prefs.set(UserPreferences.sinceYouWatchedNumRows, option);
      return;
    }
  }

  // The server stores this as an int row count, so map it back onto the enum by value.
  void _applySinceYouWatchedNumRows(Map<String, dynamic> data) {
    final value = data['sinceYouWatchedNumRows'];
    if (value is! int) return;

    final match = prefs.SinceYouWatchedNumRows.values.where(
      (e) => e.value == value,
    );
    if (match.isEmpty) return;

    final effective = _prefs.getEffectivePreference(
      UserPreferences.sinceYouWatchedNumRows,
    );
    _store.set(effective, match.first);
  }

  void _applyString<T>(
    Map<String, dynamic> data,
    String serverKey,
    Preference<T> pref, {
    List<Enum>? enumValues,
    bool intFromString = false,
    String? Function(String value)? normalize,
  }) {
    var value = data[serverKey];
    if (value == null) return;
    if (normalize != null && value is String) {
      value = normalize(value);
      if (value == null) return;
    }

    final effective = _prefs.getEffectivePreference(pref);

    if (intFromString && value is String) {
      final parsed = int.tryParse(value);
      if (parsed != null) {
        _store.set(effective as Preference<int>, parsed);
      }
      return;
    }

    if (enumValues != null && effective is EnumPreference) {
      if (value is String) {
        final match = enumValues.cast<Enum>().where(
          (e) => e.name.toLowerCase() == value.toLowerCase(),
        );
        if (match.isNotEmpty) {
          _store.set(effective, match.first as T);
        }
      }
      return;
    }

    if (value is String) {
      _store.set(effective as Preference<String>, value);
    }
  }

  void _applyStringList(
    Map<String, dynamic> data,
    String serverKey,
    Preference<String> pref,
  ) {
    final value = data[serverKey];
    if (value is List) {
      _store.set(
        _prefs.getEffectivePreference(pref),
        value.cast<String>().join(','),
      );
    }
  }

  // ignore: unused_element
  void _applyMediaBarMode(Map<String, dynamic> data) {
    final modeFromServer = _readString(data, 'mediaBarMode');
    if (modeFromServer != null && modeFromServer.trim().isNotEmpty) {
      final normalized = UserPreferences.normalizeMediaBarMode(modeFromServer);
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.mediaBarMode),
        normalized,
      );
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.mediaBarEnabled),
        UserPreferences.isMediaBarModeEnabled(normalized),
      );
      return;
    }

    final legacyEnabled = _readBool(data, 'mediaBarEnabled');
    if (legacyEnabled != null) {
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.mediaBarEnabled),
        legacyEnabled,
      );
      _store.set(
        _prefs.getEffectivePreference(UserPreferences.mediaBarMode),
        legacyEnabled
            ? UserPreferences.mediaBarModeMoonfin
            : UserPreferences.mediaBarModeOff,
      );
    }
  }

  // The Moonbase dashboard stores a few rating source keys in camelCase while
  // the client uses lowercase. Keep one canonical map and derive its inverse so
  // the two directions can never drift.
  static const Map<String, String> _serverToClientRatingSource = {
    'metacriticUser': 'metacriticuser',
    'myAnimeList': 'myanimelist',
    'rogerEbert': 'rogerebert',
    // AniList is no longer a selectable source, but old profiles may still
    // carry it, so keep decoding it so it round-trips harmlessly.
    'aniList': 'anilist',
  };
  static final Map<String, String> _clientToServerRatingSource = {
    for (final entry in _serverToClientRatingSource.entries)
      entry.value: entry.key,
  };

  List<String> _csvToList(Preference<String> pref) {
    return _prefs.get(pref).split(',').where((s) => s.isNotEmpty).toList();
  }

  Map<String, dynamic> _buildProfileFromLocal() {
    final mediaBarMode = UserPreferences.normalizeMediaBarMode(
      _prefs.get(UserPreferences.mediaBarMode),
    );
    final mediaBarEnabled = UserPreferences.isMediaBarModeEnabled(mediaBarMode);
    final payload = <String, dynamic>{
      // Everything the field table describes. The bespoke entries below cover the
      // settings that need real logic rather than a straight codec.
      for (final field in syncedFields)
        if (!field.receiveOnly) field.serverKey: _encodeSyncedField(field),
      'sinceYouWatchedNumRows': _prefs.get(UserPreferences.sinceYouWatchedNumRows).value,
      'mediaBarEnabled': mediaBarEnabled,
      'mediaBarMode': mediaBarMode,
      'mediaBarContentType': UserPreferences.normalizeMediaBarContentType(
        _prefs.get(UserPreferences.mediaBarContentType),
      ),
      'mdblistRatingSources': _csvToList(UserPreferences.enabledRatings)
          .map((s) => _clientToServerRatingSource[s] ?? s)
          .toList(),
      'homeRowOrder': _prefs.homeSectionsConfig
          .where((c) => c.enabled)
          .map((c) => c.type.serializedName)
          .toList(),
      'homeSections':
          _prefs.homeSectionsConfig.map((c) => c.toJson()).toList(),
      'seerrRows': {
        'rowOrder': _seerrPrefs.activeRows
            .map((t) => t.serializedName)
            .toList(),
      },};

    // Only include keys when set. Pushing an explicit null would clear the
    // server-side profile value that other devices rely on.
    final mdblistKey = _prefs.get(UserPreferences.mdblistApiKey);
    if (mdblistKey.isNotEmpty && mdblistKey != 'null') {
      payload['mdblistApiKey'] = mdblistKey;
    }

    final tmdbKey = _prefs.get(UserPreferences.tmdbApiKey);
    if (tmdbKey.isNotEmpty && tmdbKey != 'null') {
      payload['tmdbApiKey'] = tmdbKey;
    }

    // Only the rows the user picked a type for, so someone who never picked one keeps
    // getting the admin defaults.
    final homeRowImageTypes = encodeHomeRowImageTypes({
      for (final type in prefs.HomeSectionType.values)
        if (_prefs.containsPreference(UserPreferences.homeRowImageType(type)))
          type: _prefs.get(UserPreferences.homeRowImageType(type)),
    });
    if (homeRowImageTypes != null) {
      payload['homeRowImageTypes'] = homeRowImageTypes;
    }

    return payload;
  }

  void _onPrefsChanged() {
    if (_isSyncingFromServer) return;
    if (!_prefs.get(UserPreferences.pluginSyncEnabled)) return;
    if (!_pluginAvailable || _profileUnread) _noteUnsentSoon();
    if (!_pluginAvailable) return;
    _pushDebounceTimer?.cancel();
    _pushDebounceTimer = Timer(_pushDebounce, _pushWhenProfileRead);
  }

  /// Sends the pending change once sign-in knows what the server holds.
  ///
  /// Sign-in reads the server profile behind the calls ahead of it, so a change
  /// made in that window would write local state over the stored profile and
  /// take the rows it defines with it. Waiting keeps the change.
  void _pushWhenProfileRead() {
    if (_readingProfileOnSignIn) {
      _pushDebounceTimer = Timer(_pushDebounce, _pushWhenProfileRead);
      return;
    }
    final client = GetIt.instance.isRegistered<MediaServerClient>()
        ? GetIt.instance<MediaServerClient>()
        : null;
    if (client != null &&
        client.accessToken != null &&
        client.accessToken!.isNotEmpty) {
      pushSettings(client);
    }
  }



  bool _isTmdbSectionType(prefs.HomeSectionType type) =>
      UserPreferences.isTmdbSectionType(type);

  Preference<bool> _tmdbPrefForType(prefs.HomeSectionType type) =>
      UserPreferences.tmdbSectionEnabled[type] ??
      (throw ArgumentError('Not a TMDB section type: $type'));

  Preference<bool>? _rowEnabledPreference(prefs.HomeSectionType type) {
    if (_isTmdbSectionType(type)) return _tmdbPrefForType(type);
    return switch (type) {
      prefs.HomeSectionType.imdbTop250Movies =>
        UserPreferences.imdbTop250MoviesEnabled,
      prefs.HomeSectionType.imdbTop250TvShows =>
        UserPreferences.imdbTop250TvShowsEnabled,
      prefs.HomeSectionType.imdbMostPopularMovies =>
        UserPreferences.imdbMostPopularMoviesEnabled,
      prefs.HomeSectionType.imdbMostPopularTvShows =>
        UserPreferences.imdbMostPopularTvShowsEnabled,
      prefs.HomeSectionType.imdbLowestRatedMovies =>
        UserPreferences.imdbLowestRatedMoviesEnabled,
      prefs.HomeSectionType.imdbTopEnglishMovies =>
        UserPreferences.imdbTopEnglishMoviesEnabled,
      prefs.HomeSectionType.radarrCalendar =>
        UserPreferences.enableRadarrCalendar,
      prefs.HomeSectionType.sonarrCalendar =>
        UserPreferences.enableSonarrCalendar,
      prefs.HomeSectionType.rewatch => UserPreferences.displayRewatchRow,
      prefs.HomeSectionType.seasonal => UserPreferences.seasonalRowEnabled,
      prefs.HomeSectionType.sinceYouWatched1 =>
        UserPreferences.sinceYouWatched1Enabled,
      prefs.HomeSectionType.sinceYouWatched2 =>
        UserPreferences.sinceYouWatched2Enabled,
      prefs.HomeSectionType.sinceYouWatched3 =>
        UserPreferences.sinceYouWatched3Enabled,
      prefs.HomeSectionType.sinceYouWatched4 =>
        UserPreferences.sinceYouWatched4Enabled,
      prefs.HomeSectionType.sinceYouWatched5 =>
        UserPreferences.sinceYouWatched5Enabled,
      _ => null,
    };
  }

  @override
  void dispose() {
    _prefs.removeListener(_onPrefsChanged);
    _pushDebounceTimer?.cancel();
    _unsentTimer?.cancel();
    _syncRetryTimer?.cancel();
    _stopSettingsStream();
    unawaited(_seerrNotifications.close());
    super.dispose();
  }
}

/// A Seerr notification the plugin pushed to this user.
class SeerrNotificationEvent {
  const SeerrNotificationEvent({
    required this.title,
    required this.body,
    required this.route,
    this.requestId,
    this.isRequest = false,
  });

  final String title;
  final String body;

  /// Where a tap goes, or empty when there's nowhere to go.
  final String route;
  final String? requestId;
  final bool isRequest;
}
