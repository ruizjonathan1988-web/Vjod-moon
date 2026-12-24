import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:crypto/crypto.dart' show sha1;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/repositories/server_repository.dart';
import '../../auth/repositories/session_repository.dart';
import '../../auth/repositories/user_repository.dart';
import '../../data/services/vjod/tv_sources.dart' show maTvServiceRelay;
import '../../playback/local_game_launch.dart' show localGameSaveFilePath;
import '../../playback/local_game_saves.dart';
import '../game_storage.dart';
import '../vjod_home_server.dart';
import 'game_lists.dart';
import 'romm.dart';

/// Une erreur de RomM, avec un message à montrer tel quel.
class RommException implements Exception {
  final String message;
  final int? status;

  RommException(this.message, [this.status]);

  @override
  String toString() => message;
}

/// Range la configuration de RomM. Le jeton va dans le coffre de l'appareil,
/// l'adresse et l'identifiant dans les préférences. Le mot de passe n'est
/// jamais gardé.
class RommStore {
  static const _key = 'vjod_romm';
  static const _tokenKey = 'vjod_romm_token';

  /// Ma TV a déjà ouvert RomM à cet appareil : s'il se tait, c'est une panne,
  /// pas « pas de RomM ici ».
  static const _knownKey = 'vjod_romm_par_ma_tv';
  static const _vault = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static RommGamesApi? _api;

  /// L'accès à RomM, ou null tant que RomM n'est pas branché (voir
  /// [preload]).
  static RommGamesApi? get api => _api;

  /// RomM est branché (adresse et jeton), d'après la dernière lecture.
  static bool get configured => _api != null;

  /// Lit la configuration une fois, pour que [api] soit prêt dès le premier
  /// affichage.
  static Future<void> preload() async {
    await load();
  }

  static Future<RommConfig>? _loading;

  /// Plusieurs écrans la demandent en même temps : une seule lecture (et un
  /// seul essai de Ma TV) pour tous. Pendant ce temps, [api] reste celle
  /// d'avant : un jeu en cours s'en sert.
  static Future<RommConfig> load() {
    final running = _loading;
    if (running != null) return running;
    final loading = _load().whenComplete(() {
      _loading = null;
    });
    _loading = loading;
    return loading;
  }

  static Future<RommConfig> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final config = RommConfig.decode(prefs.getString(_key));
      final token = config.isSet ? await _readToken() : '';
      if (config.isSet && isRommToken(token)) {
        _api = _apiFor(config.address, token);
        _viaMaTv = false;
      } else {
        await _tryMaTv(prefs);
      }
      if (RommGamesApi.savesWaiting) unawaited(_api?.sendPendingSaves());
      return config;
    } catch (_) {
      return const RommConfig();
    }
  }

  /// Garde l'accès déjà ouvert quand rien n'a changé : il connaît les jeux
  /// déjà lus (jaquettes, fiches).
  static RommGamesApi _apiFor(String address, String token) {
    final current = _api;
    if (current != null &&
        current.address == address &&
        current._token == token) {
      return current;
    }
    return RommGamesApi(address, token, owner: _jellyfinUserId);
  }

  static bool _viaMaTv = false;

  /// VJOD 5.57 : RomM branché tout seul par Ma TV (3.127), qui garde le
  /// jeton RomM sur la seedbox. Rien à taper sur l'appareil.
  static bool get viaMaTv => _viaMaTv;

  /// Le résultat du dernier essai par Ma TV, pour ne pas le refaire à chaque
  /// écran (Ma TV sans jeton RomM répond 503).
  static ({String url, bool ok, bool expected, DateTime at})? _maTvProbe;

  /// RomM est branché par Ma TV, mais n'a pas répondu à l'appel.
  static bool get silent {
    final api = _api;
    return _viaMaTv &&
        api != null &&
        _maTvProbe?.ok == false &&
        GameLists.knownSystems(api, rommLibraryId) == null;
  }

  /// RomM répond, mais refuse la clé : réessayer ne suffira pas.
  static bool get refused => rommKeyRefused(_api?.lastStatus);

  /// Pourquoi les jeux de RomM manquent, d'après sa dernière réponse.
  static String get failure =>
      rommFailureMessage(_api?.lastStatus, viaMaTv: _viaMaTv);

  @visibleForTesting
  static ({String url, String key})? Function(String service) relayOf =
      maTvServiceRelay;

  /// RomM muet reste branché : les écrans disent alors qu'il ne répond pas,
  /// au lieu de faire comme s'il n'existait pas.
  static Future<void> _tryMaTv(SharedPreferences prefs) async {
    final relay = relayOf('romm');
    if (relay == null) {
      _api = null;
      _viaMaTv = false;
      return;
    }
    final api = _apiFor(relay.url, rommMaTvToken);
    // Déjà vu ici : l'appli n'attend pas l'essai pour montrer ses jeux.
    if (_api == null && prefs.getBool(_knownKey) == true) {
      _api = api;
      _viaMaTv = true;
    }
    final known = _maTvProbe;
    // VJOD 5.62 : un échec ne reste qu'une minute (jeton collé dans Ma TV
    // entre-temps, réseau revenu) ; avant, il durait jusqu'à la fermeture.
    final kept = known != null &&
        rommProbeStillValid(known.ok, known.at, DateTime.now()) &&
        known.url == relay.url;
    var ok = kept && known.ok;
    var expected = kept && known.expected;
    if (!kept) {
      try {
        // La même lecture sert ensuite aux rangées de l'écran Jeux.
        await GameLists.systems(
          api,
          rommLibraryId,
        ).timeout(const Duration(seconds: 12));
        ok = expected = true;
        if (prefs.getBool(_knownKey) != true) {
          await prefs.setBool(_knownKey, true);
        }
      } catch (e) {
        final status = e is RommException ? e.status : null;
        // 503 : Ma TV n'a pas RomM ; 404 : elle est trop ancienne ; 502 :
        // elle l'a, et il se tait.
        final absent = status == 503 || status == 404;
        if (absent) await prefs.remove(_knownKey);
        expected = status == 502 ||
            status == 504 ||
            prefs.getBool(_knownKey) == true;
      }
      _maTvProbe = (
        url: relay.url,
        ok: ok,
        expected: expected,
        at: DateTime.now(),
      );
    }
    _api = expected ? api : null;
    _viaMaTv = expected;
  }

  /// Relire Ma TV (après un changement de réglage sur la seedbox).
  static void forgetMaTvProbe() => _maTvProbe = null;

  static Future<String> _readToken() async {
    try {
      return await _vault.read(key: _tokenKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Branche RomM : crée le jeton de VJOD avec [user] et [password], puis
  /// garde l'adresse, l'identifiant et le jeton. Lance une [RommException]
  /// au message clair en cas d'échec.
  static Future<void> connect({
    required String address,
    required String user,
    required String password,
  }) async {
    final config = RommConfig(address: address.trim(), userName: user.trim());
    if (!config.isSet) {
      throw RommException('Cette adresse n\'est pas valable.');
    }
    if (config.userName.isEmpty || password.isEmpty) {
      throw RommException('Il faut l\'identifiant et le mot de passe RomM.');
    }
    final token = await RommGamesApi.createToken(
      address: config.address,
      user: config.userName,
      password: password,
    );
    // Une lecture en cours remettrait l'accès d'avant par-dessus celui-ci.
    await _loading;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, config.encode());
    await _vault.write(key: _tokenKey, value: token);
    _api = RommGamesApi(config.address, token, owner: _jellyfinUserId);
    _viaMaTv = false;
  }

  /// Débranche RomM sur cet appareil. Le jeton reste visible dans le profil
  /// RomM, où on peut le supprimer.
  static Future<void> disconnect() async {
    await _loading;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
    try {
      await _vault.delete(key: _tokenKey);
    } catch (_) {}
    _api = null;
  }

  /// L'adresse de RomM proposée d'office : celle de la compilation, sinon
  /// celle du serveur de la maison avec /romm, sinon celle du serveur
  /// Jellyfin où l'on est connecté. '' si aucune. Aucune clé n'est jamais
  /// intégrée : les APK sont publiques.
  static String get suggestedAddress => kIsWeb
      ? ''
      : rommBuiltInAddress(
          romm: rommBuiltInAddressDefine,
          jellyfin: homeOrActiveJellyfin(_activeJellyfinAddress()),
        );

  static String _activeJellyfinAddress() {
    try {
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<SessionRepository>() ||
          !getIt.isRegistered<ServerRepository>()) {
        return '';
      }
      final serverId = getIt<SessionRepository>().activeServerId;
      if (serverId == null) return '';
      return getIt<ServerRepository>().getServer(serverId)?.address ?? '';
    } catch (_) {
      return '';
    }
  }

  static String _jellyfinUserId() {
    try {
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<UserRepository>()) return '';
      return getIt<UserRepository>().currentUser?.id ?? '';
    } catch (_) {
      return '';
    }
  }
}

/// La bibliothèque RomM vue comme une source de jeux de VJOD : les écrans de
/// jeux et le lecteur s'en servent comme du serveur Jellyfin (Moonbase).
///
/// Les états de partie vont dans RomM (une copie reste sur l'appareil au cas
/// où RomM ne répond pas) ; les réglages des émulateurs et des manettes
/// restent sur l'appareil.
class RommGamesApi extends GamesApi {
  RommGamesApi(
    this.address,
    String token, {
    Dio? dio,
    this.owner,
    this.keepsCopies = !kIsWeb,
  }) : _token = token,
       _dio = dio ?? _newDio();

  /// Les parties ont aussi une copie sur l'appareil. Pas dans un navigateur :
  /// il n'y a pas de dossier, elles ne vont que dans RomM.
  final bool keepsCopies;

  /// L'utilisateur Jellyfin qui joue : ses parties portent son nom (voir
  /// [rommOwnerTag]), pour qu'un compte RomM partagé entre amis ne mélange
  /// jamais les parties de deux personnes. Null : parties sans nom.
  final String Function()? owner;

  /// Le nom à mettre sur une partie ('' : sans nom, personne n'est
  /// connecté à Jellyfin).
  String _ownerOf() {
    final read = owner;
    return read == null ? '' : rommOwnerTag(read());
  }

  static String _deviceKey(String key, String owner) =>
      owner.isEmpty ? key : '$key--$owner';

  final String address;
  final String _token;
  final Dio _dio;

  static Dio _newDio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );

  Map<String, String> get _auth => {'Authorization': rommBearer(_token)};

  Uri _uri(String route, [Map<String, String>? query]) {
    final uri = rommApiUri(address, route, query);
    if (uri == null) throw RommException('Adresse RomM non valable.');
    return uri;
  }

  static RommException _error(Object error) {
    if (error is RommException) return error;
    if (error is DioException) {
      final status = error.response?.statusCode;
      return RommException(rommErrorMessage(status), status);
    }
    return RommException(rommErrorMessage(null));
  }

  bool get _viaMaTv => _token == rommMaTvToken;

  /// Le code de la dernière lecture ratée, null si RomM a bien répondu ou n'a
  /// rien répondu du tout.
  int? get lastStatus => _lastStatus;
  int? _lastStatus;

  /// [error] en clair, et retenue pour les écrans. Une fois branché, un 401
  /// vise la clé : personne n'a tapé de mot de passe.
  RommException _failed(Object error) {
    final e = _error(error);
    _lastStatus = e.status;
    return rommKeyRefused(e.status)
        ? RommException(
            rommFailureMessage(e.status, viaMaTv: _viaMaTv),
            e.status,
          )
        : e;
  }

  Future<String> _getText(String route, [Map<String, String>? query]) async {
    try {
      final response = await _dio.getUri<String>(
        _uri(route, query),
        options: Options(headers: _auth, responseType: ResponseType.plain),
      );
      _lastStatus = null;
      return response.data ?? '';
    } catch (e) {
      throw _failed(e);
    }
  }

  /// Crée le jeton de VJOD dans RomM et le renvoie.
  static Future<String> createToken({
    required String address,
    required String user,
    required String password,
    Dio? dio,
  }) async {
    final uri = rommApiUri(address, '/client-tokens');
    if (uri == null) throw RommException('Cette adresse n\'est pas valable.');
    final client = dio ?? _newDio();
    try {
      final response = await client.postUri<String>(
        uri,
        data: jsonEncode({'name': rommTokenName, 'scopes': rommTokenScopes}),
        options: Options(
          headers: {
            'Authorization': rommBasicAuth(user, password),
            'Content-Type': 'application/json',
          },
          responseType: ResponseType.plain,
        ),
      );
      final token = parseRommCreatedToken(response.data ?? '');
      if (token == null) {
        throw RommException(
          'RomM a répondu sans jeton. Il faut RomM 4 ou plus récent.',
        );
      }
      return token;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      // Un compte partagé entre amis : chaque appareil a sa clé, 25 au plus.
      if (status == 400 && '${e.response?.data}'.contains('Maximum')) {
        throw RommException(rommTooManyTokensMessage, status);
      }
      // La route des jetons manque : RomM répond-il quand même ? Alors il
      // est trop ancien, ce n'est pas l'adresse.
      if (status == 404 || status == 405) {
        final version = await _heartbeatVersion(address, client);
        if (version != null) {
          throw RommException(rommTooOldMessage(version), status);
        }
      }
      throw _error(e);
    } catch (e) {
      throw _error(e);
    }
  }

  /// La version annoncée par `GET /api/heartbeat` (sans connexion), '' si
  /// RomM répond sans la donner, null si ce n'est pas RomM.
  static Future<String?> _heartbeatVersion(String address, Dio client) async {
    final uri = rommApiUri(address, '/heartbeat');
    if (uri == null) return null;
    try {
      final response = await client.getUri<String>(
        uri,
        options: Options(responseType: ResponseType.plain),
      );
      return parseRommHeartbeatVersion(response.data ?? '');
    } catch (_) {
      return null;
    }
  }

  /// Vérifie que RomM répond avec le jeton : le nombre de consoles jouables.
  Future<int> check() async => (await getSystems(rommLibraryId)).length;

  @override
  Future<List<GameLibrary>> getLibraries() async => const [
    GameLibrary(id: rommLibraryId, name: 'RomM'),
  ];

  @override
  Future<List<GameSystem>> getSystems(String libraryId) async {
    final body = await _getText('/platforms');
    _needList(body);
    return rommGameSystems(parseRommPlatforms(body));
  }

  /// Une page d'erreur rendue en 200 n'est pas une liste vide.
  static void _needList(String body) {
    if (!body.trimLeft().startsWith('[')) throw RommException(_notRomm);
  }

  static const _notRomm = 'RomM a répondu, mais pas ce qu\'on lui demandait.';

  /// Tous les jeux d'une plateforme.
  @override
  Future<List<GameSummary>> getGames(String libraryId, {String? system}) =>
      _allPages(system);

  /// Les jeux d'une plateforme qui peuvent porter un de ces titres, sans lire
  /// toute la console.
  Future<List<GameSummary>> findGames(
    String system,
    Iterable<String> titles,
  ) async {
    final search = rommSearchOf(titles);
    return search.isEmpty ? const [] : _allPages(system, search: search);
  }

  Future<List<GameSummary>> _allPages(
    String? system, {
    String search = '',
  }) async {
    final games = <GameSummary>[];
    var offset = 0;
    while (true) {
      final page = await _romPage(
        system,
        limit: 250,
        offset: offset,
        search: search,
      );
      games.addAll(_playable(page));
      offset += page.items.length;
      if (page.items.isEmpty || offset >= page.total || offset > 100000) {
        break;
      }
    }
    return games;
  }

  /// Les premiers jeux d'une plateforme, par ordre alphabétique.
  Future<List<GameSummary>> getFirstGames(
    String system, {
    required int limit,
  }) async => _playable(await _romPage(system, limit: limit));

  static List<GameSummary> _playable(RommRomPage page) => [
    for (final rom in page.items)
      if (rom.system != null) rom.toSummary(),
  ];

  Future<RommRomPage> _romPage(
    String? system, {
    required int limit,
    int offset = 0,
    String search = '',
  }) async {
    final Uint8List body;
    try {
      final response = await _dio.getUri<List<int>>(
        _uri('/roms', {
          if (system != null && system.isNotEmpty) 'platform_ids': system,
          if (search.isNotEmpty) 'search_term': search,
          'limit': '$limit',
          'offset': '$offset',
          'order_by': 'name',
          'order_dir': 'asc',
          // Ce que RomM calcule en plus pour son propre site (un RomM plus
          // ancien ne connaît pas ces mots et les ignore).
          'with_char_index': 'false',
          'with_rom_id_index': 'false',
          'with_filter_values': 'false',
        }),
        options: Options(
          headers: _auth,
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 25),
        ),
      );
      _lastStatus = null;
      final data = response.data ?? const [];
      body = data is Uint8List ? data : Uint8List.fromList(data);
    } catch (e) {
      throw _failed(e);
    }
    // Plusieurs Mo : lus ici, l'image se figerait sur une petite box.
    final page = body.length < 64 * 1024
        ? readRommRomPage(body)
        : await compute(readRommRomPage, body);
    if (page == null) throw RommException(_notRomm);
    remember(page.items);
    return page;
  }

  final Map<String, RommRom> _roms = {};

  Future<RommRom?> _rom(String gameId) async {
    final cached = _roms[gameId];
    // Seul dans son dossier : la liste ne donne pas le nom du fichier.
    if (cached != null && (!cached.inFolder || cached.files.isNotEmpty)) {
      return cached;
    }
    if (int.tryParse(gameId) == null) return null;
    final rom = parseRommRom(await _getText('/roms/$gameId'));
    if (rom != null) _roms[gameId] = rom;
    return rom;
  }

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) async =>
      (await _rom(gameId))?.toDetail();

  @override
  Future<GameDetail?> setGameCoreOverride(
    String libraryId,
    String gameId, {
    String? core,
  }) => getGame(libraryId, gameId);

  @override
  Future<GameDetail?> setGameBackendOverride(
    String libraryId,
    String gameId, {
    String? backend,
  }) => getGame(libraryId, gameId);

  /// La jaquette vient de RomM : elle n'est connue qu'une fois le jeu lu
  /// (fiche ou liste). Sinon, rien (la carte garde sa couleur).
  @override
  String thumbUrl({
    required String libraryId,
    required String gameId,
    String kind = 'boxart',
  }) {
    final rom = _roms[gameId];
    if (rom == null || kind != 'boxart') return '';
    return rommCoverUrl(address, rom.coverPath);
  }

  /// RomM ne sert pas le lecteur web de Moonbase : seul le lecteur intégré
  /// de VJOD joue ses jeux.
  @override
  String playerUrl({
    required String libraryId,
    required String gameId,
    required String core,
    String? romFileName,
    String? biosId,
    String? gameName,
    bool includeSaveUrl = false,
    String? saveId,
  }) => throw UnsupportedError('RomM se joue avec le lecteur de VJOD.');

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) async {
    final cancel = _romDownloads[destPath] = CancelToken();
    try {
      final rom = await _rom(gameId);
      if (rom == null) throw RommException('Jeu introuvable dans RomM.');
      await _dio.downloadUri(
        _uri('/roms/${rom.id}/content/${Uri.encodeComponent(rom.contentName)}'),
        destPath,
        options: Options(
          headers: _auth,
          // Entre deux morceaux, pas pour tout le jeu : une coupure muette se
          // voit vite, un gros jeu a tout son temps.
          receiveTimeout: const Duration(seconds: 45),
        ),
        onReceiveProgress: onProgress,
        cancelToken: cancel,
      );
    } catch (e) {
      throw _failed(e);
    } finally {
      _romDownloads.remove(destPath);
    }
  }

  /// Les téléchargements en cours, par fichier, pour pouvoir les arrêter.
  final Map<String, CancelToken> _romDownloads = {};

  @override
  void cancelRomDownload(String destPath) => _romDownloads[destPath]?.cancel();

  /// VJOD 5.62 : l'adresse du fichier du jeu pour le lecteur du navigateur
  /// (version web), ou null si RomM ne passe pas par Ma TV.
  Future<String?> webRomUrl(String gameId) async {
    final rom = await _rom(gameId);
    if (rom == null) return null;
    return rommWebRomUrl(address, rom.id, rom.contentName);
  }

  /// Les BIOS ne passent pas par RomM : ceux de l'appareil servent.
  @override
  Future<void> downloadBios(
    String libraryId,
    String biosId,
    String destPath,
  ) async {}

  /// La copie des parties sur l'appareil, null sans [keepsCopies].
  Future<LocalDeviceGamesApi?> _device() async =>
      keepsCopies ? await deviceSaves() : null;

  /// Là où l'appareil garde les parties RomM et les réglages de leurs moteurs,
  /// que RomM soit branché ou non.
  static Future<LocalDeviceGamesApi?> deviceSaves() async {
    if (kIsWeb) return null;
    final dir = await GameStorage.saveDir();
    return LocalDeviceGamesApi('${dir.path}/romm');
  }

  @override
  Future<List<int>?> getSave(String gameId, {String kind = 'state'}) async {
    final device = await _device();
    if (kind != 'state') return device?.getSave(gameId, kind: kind);
    final owner = _ownerOf();
    final local = _deviceKey(gameId, owner);
    final romId = rommRomIdFromSaveKey(gameId);
    _lastReads.remove(local);
    // D'un seul tenant : une sauvegarde passée entre les deux ferait prendre
    // la vieille copie pour la neuve.
    final (kept, read, sending) = await _inTurn(
      local,
      () async => (
        await device?.getSave(local),
        romId == null ? null : await _noteOrNull(device, local),
        _uncopied[local],
      ),
    );
    final copy = kept == null || kept.isEmpty ? null : kept;
    if (romId == null) return copy;
    // Le jeu rouvert avant la fin de l'envoi : RomM n'a encore que la partie
    // d'avant.
    if (sending != null) {
      _tell(romId, '');
      return sending;
    }
    final note = read ?? const RommSaveNote();
    // Faux quand on a sauvegardé pendant la lecture (« Charger », puis
    // « Reprendre » sans attendre) : la partie d'ici est la plus neuve. Ou
    // quand un renvoi vient de finir.
    bool same(RommSaveNote? now) =>
        now?.seen == note.seen && now?.pendingSince == note.pendingSince;
    Future<bool> untouched() async => same(await _noteOrNull(device, local));

    try {
      // Sans elle, on remplacerait peut-être une partie qui attend de partir.
      if (read == null) {
        throw RommException('Partie illisible sur l\'appareil.');
      }
      final state = rommStateFor(
        await _states(romId),
        gameId,
        owner: owner,
      );
      var aside = note.aside;
      List<int>? theirs;
      if (copy != null && note.pending && !note.copyBehind) {
        if (state != null && note.isOutrunBy(state)) {
          theirs = await _stateContent(state);
          if (theirs == null) return copy;
        }
        final arrived = theirs != null && listEquals(theirs, copy);
        if (theirs == null || !arrived && await _isUnanswered(note, theirs)) {
          // RomM était coupé en quittant le jeu, ou n'a que la partie d'avant,
          // arrivée d'ici en retard : la bonne est ici.
          unawaited(
            _deliver(gameId, owner, copy, note.pendingSince).catchError((
              Object e,
            ) {
              debugPrint('[RomM] Partie toujours en attente : $e');
            }),
          );
          return copy;
        }
        // La même : elle était bien arrivée, seule la réponse s'est perdue.
        if (!arrived && await untouched()) {
          // Rejoué depuis sur un autre appareil : sa partie passe devant, la
          // nôtre reste dans RomM, à côté.
          await _upload(
            romId,
            rommStateFileName(gameId, owner: owner, other: true),
            copy,
          );
          aside = RommSaveNote.asideOurs;
        }
      }
      if (state == null) return copy;
      // La copie est déjà cette version : rien à retélécharger.
      if (copy != null &&
          !note.pending &&
          !note.copyBehind &&
          !note.isNews(state)) {
        if (aside.isNotEmpty) {
          await _inTurn(local, () async {
            if (await untouched()) {
              await _keepNote(device, local, note.copyWith(aside: ''));
            }
          });
        }
        _tell(romId, aside);
        return copy;
      }
      final bytes = theirs ?? await _stateContent(state);
      if (bytes == null) return copy;
      // Rendue sans être notée, elle passerait pour jamais lue ici, et
      // prendrait plus tard la place de celle qu'on a mise de côté.
      var moved = false;
      await _inTurn(local, () async {
        final now = await _noteOrNull(device, local);
        final sent = _uncopied.containsKey(local);
        if (sent || !same(now)) {
          moved = sent || now != null;
          return;
        }
        final opened = RommSaveNote(
          key: gameId,
          owner: owner,
          seen: state.updatedAt,
        );
        _lastReads[local] = (before: note, seen: opened.seen);
        try {
          await device?.putSave(local, bytes);
          await _writeNote(device, local, opened);
        } catch (e) {
          // Appareil plein : la copie d'ici reste l'ancienne.
          debugPrint('[RomM] Copie sur l\'appareil impossible : $e');
          await _keepNote(device, local, opened.copyWith(copyBehind: true));
        }
      });
      if (moved) return getSave(gameId);
      _tell(romId, aside);
      return bytes;
    } catch (e) {
      // RomM ne la donne pas : la copie de l'appareil, si elle existe.
      debugPrint('[RomM] Lecture de la partie impossible : $e');
      if (copy != null) {
        // Pas encore envoyée, c'est bien la dernière d'ici : c'est déjà dit.
        if (!note.pending || note.copyBehind) {
          _resumeNotices.putIfAbsent(
            romId,
            () => rommOldCopyMessageFor(_error(e).status, viaMaTv: _viaMaTv),
          );
        }
        if (note.copyBehind) {
          // On repart de plus vieux que RomM : la prochaine sauvegarde mettra
          // la sienne à côté, au lieu de l'écraser.
          await _inTurn(local, () async {
            if (!await untouched()) return;
            _lastReads[local] = (before: note, seen: '');
            await _keepNote(
              device,
              local,
              note.copyWith(seen: '', unanswered: const []),
            );
          });
        }
        return copy;
      }
      // « Pas de partie » ferait jouer de zéro, puis remplacer la vraie en
      // quittant.
      throw _error(e);
    }
  }

  /// La note d'avant la dernière lecture qui l'a changée, et la version que
  /// cette lecture dit vue : voir [notTaken].
  static final Map<String, ({RommSaveNote before, String seen})> _lastReads =
      {};

  /// Le jeu n'a pas pris la partie que RomM garde : elle ne compte plus comme
  /// vue ici, sinon la prochaine sauvegarde l'écraserait au lieu de la mettre de
  /// côté. [unread] : RomM ne l'a pas rendue au lancement, même si la fiche
  /// l'avait lue. Sinon « Charger » vient de la lire pour rien, et la dernière
  /// vue redevient celle d'avant : la nôtre, peut-être.
  Future<void> notTaken(String gameId, {bool unread = false}) async {
    try {
      final device = await _device();
      final local = _deviceKey(gameId, _ownerOf());
      await _inTurn(local, () async {
        final now = await _readNote(device, local);
        final read = _lastReads.remove(local);
        final RommSaveNote left;
        if (unread) {
          left = now.copyWith(seen: '', unanswered: const []);
        } else if (read != null && read.seen == now.seen) {
          left = now.copyWith(
            seen: read.before.seen,
            unanswered: read.before.unanswered,
            // Vrai seulement si cette lecture n'a pas rafraîchi la copie.
            copyBehind: now.copyBehind && read.before.copyBehind,
          );
        } else {
          return;
        }
        await _keepNote(device, local, left);
      });
    } catch (e) {
      debugPrint('[RomM] Partie non prise, note inchangée : $e');
    }
  }

  /// Ce qu'il faut dire à la reprise d'un jeu, par numéro de jeu.
  static final Map<int, String> _resumeNotices = {};

  static void _tell(int romId, String aside) {
    if (isRommOldCopyMessage(_resumeNotices[romId])) {
      _resumeNotices.remove(romId);
    }
    if (aside.isEmpty) return;
    _resumeNotices[romId] = aside == RommSaveNote.asideOurs
        ? rommAsideOursMessage
        : rommAsideTheirsMessage;
  }

  /// La phrase à montrer en reprenant [gameId], une seule fois, ou null : une
  /// autre partie que celle attendue s'ouvre.
  static String? takeResumeNotice(String gameId) =>
      _resumeNotices.remove(int.tryParse(gameId));

  @visibleForTesting
  static void setResumeNotice(int romId, String message) =>
      _resumeNotices[romId] = message;

  /// Range la partie sur l'appareil, puis dans RomM. Quand RomM ne l'a pas
  /// eue, elle est enregistrée quand même : elle attend ici et partira toute
  /// seule (voir [sendPendingSaves], [lastSaveKeptHere]). Sans copie ici non
  /// plus, lance une [RommException].
  @override
  Future<void> putSave(
    String gameId,
    List<int> data, {
    String kind = 'state',
  }) async {
    final device = await _device();
    if (kind != 'state') return device?.putSave(gameId, data, kind: kind);
    final owner = _ownerOf();
    final local = _deviceKey(gameId, owner);
    if (rommRomIdFromSaveKey(gameId) == null) {
      return device?.putSave(local, data);
    }
    final since = DateTime.now().toUtc().toIso8601String();
    var kept = false;
    var before = const RommSaveNote();
    await _inTurn(local, () async {
      var noted = false;
      try {
        final read = await _readNote(device, local);
        before = read.copyWith(key: gameId, owner: owner);
        final waiting = before.copyWith(pendingSince: since);
        // La note d'abord : appli tuée juste après, la copie part quand même.
        await _writeNote(device, local, waiting);
        noted = true;
        if (device == null) return;
        await device.putSave(local, data);
        if (before.copyBehind) {
          await _writeNote(device, local, waiting.copyWith(copyBehind: false));
        }
        kept = true;
      } catch (e) {
        debugPrint('[RomM] Copie sur l\'appareil impossible : $e');
        // La copie d'avant est toujours là : sa note aussi.
        if (noted) await _keepNote(device, local, before);
      } finally {
        if (kept) {
          _uncopied.remove(local);
        } else {
          _uncopied[local] = data;
        }
      }
    });
    try {
      final sending = _deliver(
        gameId,
        owner,
        data,
        since,
        replaces: kept ? '' : before.pendingSince,
        kept: kept,
      );
      // L'envoi continue après ce délai : on ne retient pas la personne. Sans
      // copie ici, il faut l'attendre : elle n'est encore nulle part.
      await (kept ? sending.timeout(sendPatience) : sending);
    } catch (e) {
      debugPrint('[RomM] Partie pas encore envoyée : $e');
      if (!kept) throw _error(e);
      savesWaiting = true;
      _keptMessage = rommKeptMessageFor(_error(e).status, viaMaTv: _viaMaTv);
      lastSaveKeptHere = true;
      _keptHereTold = false;
    } finally {
      if (identical(_uncopied[local], data)) _uncopied.remove(local);
    }
  }

  /// Les parties en route sans copie ici (navigateur, appareil plein) : tant
  /// que RomM ne les a pas, elles ne sont nulle part ailleurs.
  static final Map<String, List<int>> _uncopied = {};

  /// Ce qu'on attend l'envoi avant de rendre la main, la copie faite ici.
  @visibleForTesting
  static Duration sendPatience = const Duration(seconds: 20);

  /// La dernière partie n'a pas pu partir dans RomM : elle attend ici.
  static bool lastSaveKeptHere = false;
  static bool _keptHereTold = false;
  static String _keptMessage = rommSaveKeptMessage;

  /// La phrase à montrer au retour du jeu, une fois par partie, ou null.
  static String? takeKeptNotice() {
    if (!lastSaveKeptHere || _keptHereTold) return null;
    _keptHereTold = true;
    return _keptMessage;
  }

  /// Une partie attend peut-être encore de partir (on ne sait pas au
  /// démarrage).
  static bool savesWaiting = !kIsWeb;
  static bool _sendingPending = false;

  /// Renvoie à RomM les parties qu'il n'a pas reçues, sans attendre que le
  /// jeu soit rouvert ici : le téléphone doit pouvoir reprendre la dernière.
  Future<void> sendPendingSaves() async {
    if (_sendingPending) return;
    _sendingPending = true;
    try {
      final device = await _device();
      if (device == null) return;
      savesWaiting = false;
      final folder = Directory(
        p.dirname(
          localGameSaveFilePath(device.saveDirPath, 'x', kind: _noteKind),
        ),
      );
      if (!await folder.exists()) return;
      for (final file in await folder.list().toList()) {
        if (file is! File || !file.path.endsWith('.bin')) continue;
        final found = RommSaveNote.decode(
          utf8.decode(await file.readAsBytes(), allowMalformed: true),
        );
        if (found.key.isEmpty) continue;
        final local = _deviceKey(found.key, found.owner);
        final (copy, note) = await _inTurn(local, () async {
          final note = await _readNote(device, local);
          // Cette note-là a pu ne pas s'écrire : elle dit que la partie est partie.
          if (_unwrittenNotes.containsKey(local)) {
            await _keepNote(device, local, note);
          }
          final waits = note.pending && !note.copyBehind;
          return (waits ? await device.getSave(local) : null, note);
        });
        if (copy == null || copy.isEmpty) continue;
        try {
          await _deliver(found.key, found.owner, copy, note.pendingSince);
        } catch (e) {
          final status = _error(e).status;
          if (rommRefusesForGood(status)) {
            // Jeu retiré de RomM : les autres partent quand même.
            debugPrint('[RomM] Partie refusée : $e');
          } else if (status == 500) {
            // RomM répond, mais bute sur celle-ci : elle réessaiera.
            savesWaiting = true;
            debugPrint('[RomM] Partie remise à plus tard : $e');
          } else {
            // Muet, ou clé refusée : inutile d'essayer les autres.
            rethrow;
          }
        }
      }
    } catch (e) {
      // Pas encore : à la prochaine lecture de RomM, ou en rouvrant le jeu.
      savesWaiting = true;
      debugPrint('[RomM] Parties en attente : $e');
    } finally {
      _sendingPending = false;
    }
  }

  /// Les envois en cours, un à la fois par partie : croisés, le plus vieux
  /// pourrait arriver en dernier et rester.
  static final Map<String, Future<void>> _deliveries = {};

  static final Map<String, Future<void>> _turns = {};

  /// La copie d'une partie et sa note vont ensemble : [action], qui les lit ou
  /// les écrit, attend celles d'avant pour cette même partie. Jamais le réseau
  /// dedans, ni un autre tour : le jeu attendrait.
  static Future<T> _inTurn<T>(
    String local,
    Future<T> Function() action,
  ) async {
    final before = _turns[local];
    final done = Completer<void>();
    final turn = _turns[local] = done.future;
    try {
      await before;
      return await action();
    } finally {
      done.complete();
      if (identical(_turns[local], turn)) _turns.remove(local);
    }
  }

  /// Ce qui désigne une partie sans la garder. Une de Nintendo 64 pèse 16 Mo :
  /// pas sur le fil de l'écran.
  static Future<String> _fingerprint(List<int> data) async =>
      data.length > 512 * 1024 ? compute(_sha1, data) : _sha1(data);

  static String _sha1(List<int> data) => sha1.convert(data).toString();

  static Future<bool> _isUnanswered(RommSaveNote note, List<int> data) async =>
      note.unanswered.isNotEmpty &&
      note.unanswered.contains(await _fingerprint(data));

  /// Envoie [data], la copie gardée depuis [since], sauf si une plus neuve l'a
  /// remplacée : son propre envoi suit. [kept] faux : elle n'est que dans la
  /// mémoire de l'appli, et remplace la copie plus vieille qui attendait depuis
  /// [replaces].
  Future<void> _deliver(
    String gameId,
    String owner,
    List<int> data,
    String since, {
    bool kept = true,
    String replaces = '',
  }) {
    final local = _deviceKey(gameId, owner);
    final before = _deliveries[local] ?? Future<void>.value();
    final delivery = before
        .then<void>((_) {}, onError: (Object _) {})
        .then<void>(
          (_) => _deliverNow(gameId, owner, data, since, kept, replaces),
        );
    _deliveries[local] = delivery;
    return delivery.whenComplete(() {
      if (identical(_deliveries[local], delivery)) _deliveries.remove(local);
    });
  }

  Future<void> _deliverNow(
    String gameId,
    String owner,
    List<int> data,
    String since,
    bool kept,
    String replaces,
  ) async {
    final romId = rommRomIdFromSaveKey(gameId);
    if (romId == null) return;
    final device = await _device();
    final local = _deviceKey(gameId, owner);
    final before = await _inTurn(local, () => _readNote(device, local));
    if (kept && before.pendingSince != since) return;
    final note = before.copyWith(pendingSince: since);
    final other = rommStateFileName(gameId, owner: owner, other: true);
    final state = rommStateFor(await _states(romId), gameId, owner: owner);
    // Une version jamais lue ici : d'un autre appareil, ou la nôtre dont la
    // réponse s'est perdue (appli fermée pendant l'envoi).
    final theirs = state != null && note.isNews(state)
        ? await _stateContent(state)
        : null;
    var seen = '';
    var aside = '';
    if (state != null && theirs != null && listEquals(theirs, data)) {
      seen = state.updatedAt;
    } else {
      final foreign = theirs != null && !await _isUnanswered(note, theirs);
      if (state != null && foreign && note.isOutrunBy(state)) {
        // Renvoi tardif : un autre appareil a joué depuis, sa partie reste.
        await _upload(romId, other, data);
        aside = RommSaveNote.asideOurs;
      } else {
        if (foreign) {
          // RomM était coupé au lancement : cette partie d'un autre appareil
          // n'a jamais été lue ici. On la met de côté au lieu de l'écraser.
          await _upload(romId, other, theirs);
          aside = RommSaveNote.asideTheirs;
        }
        final fingerprint = await _fingerprint(data);
        await _inTurn(local, () async {
          final now = await _noteOrNull(device, local);
          if (now == null || now.unanswered.contains(fingerprint)) return;
          await _keepNote(
            device,
            local,
            now.copyWith(
              key: gameId,
              owner: owner,
              unanswered: [fingerprint, ...now.unanswered.take(4)],
            ),
          );
        });
        seen = await _upload(
          romId,
          rommStateFileName(gameId, owner: owner),
          data,
        );
      }
    }
    lastSaveKeptHere = false;
    // RomM a la partie : à partir d'ici, plus rien ne doit faire croire le
    // contraire.
    await _inTurn(local, () async {
      final now = await _noteOrNull(device, local);
      if (now == null) {
        // Au prochain renvoi, RomM montrera qu'il a déjà cette partie.
        savesWaiting = true;
        return;
      }
      // Une sauvegarde faite pendant l'envoi attend toujours son tour. Celle
      // que [data] remplace a pu partir avant : plus rien n'attend.
      final done =
          !now.pending ||
          now.pendingSince == since ||
          now.pendingSince == replaces;
      // La nôtre est à côté : la dernière lue ici ne change pas. C'est peut-être
      // déjà la leur, ouverte pendant ce temps, et tout est dit.
      final ours = aside == RommSaveNote.asideOurs;
      final opened = ours && state != null && !now.isNews(state);
      await _keepNote(
        device,
        local,
        RommSaveNote(
          key: gameId,
          owner: owner,
          seen: ours ? now.seen : seen,
          pendingSince: done ? '' : now.pendingSince,
          copyBehind: done && !kept || ours && now.copyBehind,
          aside: aside.isEmpty || opened ? now.aside : aside,
          // RomM n'a pas donné sa date : on ne la reconnaîtra qu'à ça.
          unanswered: seen.isEmpty && !ours ? now.unanswered : const [],
        ),
      );
    });
  }

  /// Le genre sous lequel l'appareil range ses [RommSaveNote].
  static const _noteKind = 'romm';

  /// Sans dossier (web), les notes ne durent que la session.
  static final Map<String, RommSaveNote> _sessionNotes = {};

  /// Les notes que l'appareil, plein, n'a pas pu écrire : plus à jour que
  /// celles du disque, elles y vont dès qu'il y a de la place.
  static final Map<String, RommSaveNote> _unwrittenNotes = {};

  Future<RommSaveNote> _readNote(
    LocalDeviceGamesApi? device,
    String local,
  ) async {
    if (device == null) return _sessionNotes[local] ?? const RommSaveNote();
    final unwritten = _unwrittenNotes[local];
    if (unwritten != null) return unwritten;
    final raw = await device.getSave(local, kind: _noteKind);
    return raw == null
        ? const RommSaveNote()
        : RommSaveNote.decode(utf8.decode(raw, allowMalformed: true));
  }

  /// Comme [_readNote], null si l'appareil ne sait plus la lire.
  Future<RommSaveNote?> _noteOrNull(
    LocalDeviceGamesApi? device,
    String local,
  ) async {
    try {
      return await _readNote(device, local);
    } catch (e) {
      debugPrint('[RomM] Note illisible : $e');
      return null;
    }
  }

  Future<void> _writeNote(
    LocalDeviceGamesApi? device,
    String local,
    RommSaveNote note,
  ) async {
    if (device == null) {
      _sessionNotes[local] = note;
      return;
    }
    await device.putSave(local, utf8.encode(note.encode()), kind: _noteKind);
    _unwrittenNotes.remove(local);
  }

  /// Comme [_writeNote], mais un appareil plein n'est pas une erreur : la note
  /// est retenue ici, et [sendPendingSaves] l'écrira.
  Future<void> _keepNote(
    LocalDeviceGamesApi? device,
    String local,
    RommSaveNote note,
  ) async {
    try {
      await _writeNote(device, local, note);
    } catch (e) {
      _unwrittenNotes[local] = note;
      savesWaiting = true;
      debugPrint('[RomM] Note pas encore écrite : $e');
    }
  }

  Future<List<RommState>> _states(int romId) async {
    final body = await _getText('/states', {'rom_id': '$romId'});
    _needList(body);
    try {
      jsonDecode(body);
    } on FormatException {
      // Coupée en route : « aucune partie » ferait écraser la vraie.
      throw RommException(_notRomm);
    }
    return parseRommStates(body);
  }

  /// Dans un navigateur, ce délai compte toute la lecture, pas l'attente de la
  /// réponse : une partie de 16 Mo sur une connexion lente ne passait pas.
  static const Duration? _bigFile = kIsWeb ? Duration(minutes: 5) : null;

  /// Le contenu d'un état, ou null si RomM n'en a plus le fichier.
  Future<List<int>?> _stateContent(RommState state) async {
    try {
      final response = await _dio.getUri<List<int>>(
        _uri('/states/${state.id}/content'),
        options: Options(
          headers: _auth,
          responseType: ResponseType.bytes,
          receiveTimeout: _bigFile,
        ),
      );
      final bytes = response.data;
      return bytes == null || bytes.isEmpty ? null : bytes;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Range [data] dans RomM sous [fileName] et rend la date qu'il lui donne.
  Future<String> _upload(int romId, String fileName, List<int> data) async {
    final response = await uploadWhileMoving(
      data,
      (upload) => _dio.postUri<String>(
        _uri('/states', {'rom_id': '$romId', 'emulator': rommEmulatorFolder}),
        data: FormData.fromMap({
          'stateFile': MultipartFile.fromStream(
            () => upload.body,
            data.length,
            filename: fileName,
          ),
        }),
        cancelToken: upload.cancelToken,
        onSendProgress: upload.onSendProgress,
        options: Options(
          headers: _auth,
          responseType: ResponseType.plain,
          sendTimeout: upload.sendTimeout,
          // Là aussi, un navigateur y compte tout l'envoi.
          receiveTimeout: kIsWeb ? upload.sendTimeout : null,
        ),
      ),
    );
    return parseRommStateDate(response.data ?? '');
  }

  /// Garde les jeux lus dans une liste, pour leurs jaquettes.
  void remember(Iterable<RommRom> roms) {
    for (final rom in roms) {
      _roms['${rom.id}'] = rom;
    }
  }
}
