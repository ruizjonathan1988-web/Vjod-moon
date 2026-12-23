import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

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
        await _tryMaTv();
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
  static ({String url, bool ok, DateTime at})? _maTvProbe;

  static Future<void> _tryMaTv() async {
    final relay = maTvServiceRelay('romm');
    if (relay == null) {
      _api = null;
      _viaMaTv = false;
      return;
    }
    final api = _apiFor(relay.url, rommMaTvToken);
    final known = _maTvProbe;
    // VJOD 5.62 : un échec ne reste qu'une minute (jeton collé dans Ma TV
    // entre-temps, réseau revenu) ; avant, il durait jusqu'à la fermeture.
    var ok = known != null && rommProbeStillValid(known.ok, known.at, DateTime.now()) &&
            known.url == relay.url
        ? known.ok
        : null;
    if (ok == null) {
      try {
        // La même lecture sert ensuite aux rangées de l'écran Jeux.
        await GameLists.systems(
          api,
          rommLibraryId,
        ).timeout(const Duration(seconds: 12));
        ok = true;
      } catch (_) {
        ok = false;
      }
      _maTvProbe = (url: relay.url, ok: ok, at: DateTime.now());
    }
    _api = ok ? api : null;
    _viaMaTv = ok;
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
  RommGamesApi(this.address, String token, {Dio? dio, this.owner})
    : _token = token,
      _dio = dio ?? _newDio();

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

  Future<String> _getText(String route, [Map<String, String>? query]) async {
    try {
      final response = await _dio.getUri<String>(
        _uri(route, query),
        options: Options(headers: _auth, responseType: ResponseType.plain),
      );
      return response.data ?? '';
    } catch (e) {
      throw _error(e);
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
      final data = response.data ?? const [];
      body = data is Uint8List ? data : Uint8List.fromList(data);
    } catch (e) {
      throw _error(e);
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
      throw _error(e);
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

  /// La copie des parties sur l'appareil. Null sur le web : pas de dossier,
  /// les parties ne vont que dans RomM.
  Future<LocalDeviceGamesApi?> _device() => deviceSaves();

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
    final kept = await device?.getSave(local);
    final copy = kept == null || kept.isEmpty ? null : kept;
    final romId = rommRomIdFromSaveKey(gameId);
    if (romId == null) return copy;
    try {
      final note = await _readNote(device, local);
      final state = rommStateFor(
        await _states(romId),
        gameId,
        owner: owner,
      );
      if (copy != null && note.pending) {
        if (state == null || !note.isOutrunBy(state)) {
          // RomM était coupé en quittant le jeu : la bonne partie est ici.
          unawaited(
            _deliver(gameId, owner, copy, note.pendingSince).catchError((
              Object e,
            ) {
              debugPrint('[RomM] Partie toujours en attente : $e');
            }),
          );
          return copy;
        }
        // Rejoué depuis sur un autre appareil : sa partie passe devant, la
        // nôtre reste dans RomM, à côté.
        await _upload(
          romId,
          rommStateFileName(gameId, owner: owner, other: true),
          copy,
        );
      }
      if (state == null) return copy;
      // La copie est déjà cette version : rien à retélécharger.
      if (copy != null && !note.pending && !note.isNews(state)) return copy;
      final bytes = await _stateContent(state);
      if (bytes == null) return copy;
      try {
        await device?.putSave(local, bytes);
        await _writeNote(
          device,
          local,
          RommSaveNote(key: gameId, owner: owner, seen: state.updatedAt),
        );
      } catch (e) {
        debugPrint('[RomM] Copie sur l\'appareil impossible : $e');
      }
      return bytes;
    } catch (e) {
      // RomM ne répond pas : la copie de l'appareil, si elle existe.
      debugPrint('[RomM] Lecture de la partie impossible : $e');
      if (copy != null) return copy;
      // « Pas de partie » ferait jouer de zéro, puis remplacer la vraie en
      // quittant.
      throw _error(e);
    }
  }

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
    try {
      final note = await _readNote(device, local);
      // La note d'abord : appli tuée juste après, la copie part quand même.
      await _writeNote(
        device,
        local,
        RommSaveNote(
          key: gameId,
          owner: owner,
          seen: note.seen,
          pendingSince: since,
        ),
      );
      if (device != null) {
        await device.putSave(local, data);
        kept = true;
      }
    } catch (e) {
      debugPrint('[RomM] Copie sur l\'appareil impossible : $e');
    }
    try {
      // L'envoi continue après ce délai : on ne retient pas la personne.
      await _deliver(
        gameId,
        owner,
        data,
        since,
      ).timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('[RomM] Partie pas encore envoyée : $e');
      if (!kept) throw _error(e);
      savesWaiting = true;
      lastSaveKeptHere = true;
      _keptHereTold = false;
    }
  }

  /// La dernière partie n'a pas pu partir dans RomM : elle attend ici.
  static bool lastSaveKeptHere = false;
  static bool _keptHereTold = false;

  /// La phrase à montrer au retour du jeu, une fois par partie, ou null.
  static String? takeKeptNotice() {
    if (!lastSaveKeptHere || _keptHereTold) return null;
    _keptHereTold = true;
    return rommSaveKeptMessage;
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
        final note = RommSaveNote.decode(
          utf8.decode(await file.readAsBytes(), allowMalformed: true),
        );
        if (!note.pending) continue;
        final copy = await device.getSave(_deviceKey(note.key, note.owner));
        if (copy == null || copy.isEmpty) continue;
        try {
          await _deliver(note.key, note.owner, copy, note.pendingSince);
        } catch (e) {
          // Une partie refusée (jeu retiré de RomM) ne retient pas les
          // autres ; RomM muet, si.
          if (_error(e).status == null) rethrow;
          debugPrint('[RomM] Partie refusée : $e');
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

  /// Envoie [data], la copie gardée depuis [since].
  Future<void> _deliver(
    String gameId,
    String owner,
    List<int> data,
    String since,
  ) {
    final local = _deviceKey(gameId, owner);
    final before = _deliveries[local] ?? Future<void>.value();
    final delivery = before
        .then<void>((_) {}, onError: (Object _) {})
        .then<void>((_) => _deliverNow(gameId, owner, data, since));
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
  ) async {
    final romId = rommRomIdFromSaveKey(gameId);
    if (romId == null) return;
    final device = await _device();
    final local = _deviceKey(gameId, owner);
    final note = RommSaveNote(
      seen: (await _readNote(device, local)).seen,
      pendingSince: since,
    );
    final other = rommStateFileName(gameId, owner: owner, other: true);
    final state = rommStateFor(await _states(romId), gameId, owner: owner);
    var seen = '';
    if (state != null && note.isOutrunBy(state)) {
      // Renvoi tardif : un autre appareil a joué depuis, sa partie reste.
      await _upload(romId, other, data);
    } else {
      if (state != null && note.isNews(state)) {
        // RomM était coupé au lancement : cette partie d'un autre appareil
        // n'a jamais été lue ici. On la met de côté au lieu de l'écraser.
        final theirs = await _stateContent(state);
        if (theirs != null) await _upload(romId, other, theirs);
      }
      seen = await _upload(
        romId,
        rommStateFileName(gameId, owner: owner),
        data,
      );
    }
    lastSaveKeptHere = false;
    // Une sauvegarde faite pendant l'envoi attend toujours son tour.
    final now = await _readNote(device, local);
    await _writeNote(
      device,
      local,
      RommSaveNote(
        key: gameId,
        owner: owner,
        seen: seen,
        pendingSince: now.pendingSince == since ? '' : now.pendingSince,
      ),
    );
  }

  /// Le genre sous lequel l'appareil range ses [RommSaveNote].
  static const _noteKind = 'romm';

  /// Sans dossier (web), les notes ne durent que la session.
  static final Map<String, RommSaveNote> _sessionNotes = {};

  Future<RommSaveNote> _readNote(
    LocalDeviceGamesApi? device,
    String local,
  ) async {
    if (device == null) return _sessionNotes[local] ?? const RommSaveNote();
    final raw = await device.getSave(local, kind: _noteKind);
    return raw == null
        ? const RommSaveNote()
        : RommSaveNote.decode(utf8.decode(raw, allowMalformed: true));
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
  }

  Future<List<RommState>> _states(int romId) async {
    final body = await _getText('/states', {'rom_id': '$romId'});
    _needList(body);
    return parseRommStates(body);
  }

  /// Le contenu d'un état, ou null si RomM n'en a plus le fichier.
  Future<List<int>?> _stateContent(RommState state) async {
    try {
      final response = await _dio.getUri<List<int>>(
        _uri('/states/${state.id}/content'),
        options: Options(headers: _auth, responseType: ResponseType.bytes),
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
    final response = await _dio.postUri<String>(
      _uri('/states', {'rom_id': '$romId', 'emulator': rommEmulatorFolder}),
      data: FormData.fromMap({
        'stateFile': MultipartFile.fromBytes(data, filename: fileName),
      }),
      options: Options(headers: _auth, responseType: ResponseType.plain),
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
