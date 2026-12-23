import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/repositories/server_repository.dart';
import '../../auth/repositories/session_repository.dart';
import '../../auth/repositories/user_repository.dart';
import '../../data/services/vjod/tv_sources.dart' show maTvServiceRelay;
import '../../playback/local_game_saves.dart';
import '../game_storage.dart';
import '../vjod_home_server.dart';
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

  static Future<RommConfig> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final config = RommConfig.decode(prefs.getString(_key));
      final token = config.isSet ? await _readToken() : '';
      _api = config.isSet && isRommToken(token)
          ? RommGamesApi(config.address, token, owner: _jellyfinUserId)
          : null;
      _viaMaTv = false;
      if (_api == null) await _tryMaTv();
      return config;
    } catch (_) {
      return const RommConfig();
    }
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
    if (relay == null) return;
    final api = RommGamesApi(relay.url, rommMaTvToken, owner: _jellyfinUserId);
    final known = _maTvProbe;
    // VJOD 5.62 : un échec ne reste qu'une minute (jeton collé dans Ma TV
    // entre-temps, réseau revenu) ; avant, il durait jusqu'à la fermeture.
    var ok = known != null && rommProbeStillValid(known.ok, known.at, DateTime.now()) &&
            known.url == relay.url
        ? known.ok
        : null;
    if (ok == null) {
      try {
        await api.getSystems(rommLibraryId).timeout(const Duration(seconds: 12));
        ok = true;
      } catch (_) {
        ok = false;
      }
      _maTvProbe = (url: relay.url, ok: ok, at: DateTime.now());
    }
    if (ok) {
      _api = api;
      _viaMaTv = true;
    }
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, config.encode());
    await _vault.write(key: _tokenKey, value: token);
    _api = RommGamesApi(config.address, token, owner: _jellyfinUserId);
  }

  /// Débranche RomM sur cet appareil. Le jeton reste visible dans le profil
  /// RomM, où on peut le supprimer.
  static Future<void> disconnect() async {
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
  Future<List<GameSystem>> getSystems(String libraryId) async =>
      rommGameSystems(parseRommPlatforms(await _getText('/platforms')));

  /// Tous les jeux d'une plateforme, page après page.
  @override
  Future<List<GameSummary>> getGames(String libraryId, {String? system}) async {
    final games = <GameSummary>[];
    const pageSize = 500;
    var offset = 0;
    while (true) {
      final page = parseRommRomPage(
        await _getText('/roms', {
          if (system != null && system.isNotEmpty) 'platform_ids': system,
          'limit': '$pageSize',
          'offset': '$offset',
          'order_by': 'name',
          'order_dir': 'asc',
        }),
      );
      remember(page.items);
      for (final rom in page.items) {
        if (rom.system != null) games.add(rom.toSummary());
      }
      offset += page.items.length;
      if (page.items.isEmpty || offset >= page.total || offset > 100000) {
        break;
      }
    }
    return games;
  }

  final Map<String, RommRom> _roms = {};

  Future<RommRom?> _rom(String gameId) async {
    final cached = _roms[gameId];
    if (cached != null) return cached;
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
  Future<LocalDeviceGamesApi?> _device() async {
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
    if (romId == null) {
      return device?.getSave(local, kind: kind);
    }
    try {
      final states = parseRommStates(
        await _getText('/states', {'rom_id': '$romId'}),
      );
      final state = rommStateFor(states, gameId, owner: owner);
      if (state == null) return await device?.getSave(local, kind: kind);
      final response = await _dio.getUri<List<int>>(
        _uri('/states/${state.id}/content'),
        options: Options(headers: _auth, responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        return await device?.getSave(local, kind: kind);
      }
      return bytes;
    } catch (e) {
      // RomM ne répond pas : la copie de l'appareil, si elle existe.
      debugPrint('[RomM] Lecture de la partie impossible : $e');
      return device?.getSave(local, kind: kind);
    }
  }

  @override
  Future<void> putSave(
    String gameId,
    List<int> data, {
    String kind = 'state',
  }) async {
    final device = await _device();
    if (kind != 'state') return device?.putSave(gameId, data, kind: kind);
    final owner = _ownerOf();
    await device?.putSave(_deviceKey(gameId, owner), data, kind: kind);
    final romId = rommRomIdFromSaveKey(gameId);
    if (romId == null) return;
    try {
      await _dio.postUri<String>(
        _uri('/states', {'rom_id': '$romId', 'emulator': rommEmulatorFolder}),
        data: FormData.fromMap({
          'stateFile': MultipartFile.fromBytes(
            data,
            filename: rommStateFileName(gameId, owner: owner),
          ),
        }),
        options: Options(headers: _auth, responseType: ResponseType.plain),
      );
    } catch (e) {
      throw _error(e);
    }
  }

  /// Garde les jeux lus dans une liste, pour leurs jaquettes.
  void remember(Iterable<RommRom> roms) {
    for (final rom in roms) {
      _roms['${rom.id}'] = rom;
    }
  }
}
