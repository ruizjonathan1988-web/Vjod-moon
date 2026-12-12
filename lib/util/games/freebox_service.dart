import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'freebox_wol.dart';
import 'game_pc_http_stub.dart'
    if (dart.library.io) 'game_pc_http_io.dart';

/// Range le lien avec la Freebox de l'ami. Le jeton d'association va dans
/// le coffre de l'appareil, le reste dans les préférences.
class FreeboxStore {
  static const _key = 'vjod_game_pc_freebox';
  static const _tokenKey = 'vjod_game_pc_freebox_token';
  static const _vault = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static Future<FreeboxLink> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return FreeboxLink.decode(prefs.getString(_key));
    } catch (_) {
      return const FreeboxLink();
    }
  }

  static Future<void> save(FreeboxLink link) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, link.encode());
  }

  static Future<String> token() async {
    try {
      return await _vault.read(key: _tokenKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> setToken(String value) async {
    try {
      if (value.isEmpty) {
        await _vault.delete(key: _tokenKey);
      } else {
        await _vault.write(key: _tokenKey, value: value);
      }
    } catch (_) {}
  }

  /// Oublie la Freebox (jeton compris).
  static Future<void> forget() async {
    await setToken('');
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

/// Le résultat d'une démarche auprès de la Freebox : réussie, ou le code
/// d'erreur à montrer avec [freeboxErrorText].
class FreeboxOutcome<T> {
  final T? value;
  final String error;

  const FreeboxOutcome.ok(T this.value) : error = '';
  const FreeboxOutcome.fail(this.error) : value = null;

  bool get ok => error.isEmpty;
}

/// Parle à la Freebox (association, liste des appareils, réveil).
class FreeboxClient {
  static Future<FreeboxReply?> _call(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final text = await gamePcSendJson(method, uri, headers: headers, body: body);
    if (text == null) return null;
    try {
      return FreeboxReply.parse(jsonDecode(text));
    } catch (_) {
      return const FreeboxReply(false, null, 'bad_reply', '');
    }
  }

  /// Trouve la Freebox sur le réseau local. Échoue hors de chez l'ami.
  static Future<FreeboxAccess?> discoverLocal() async {
    final text = await gamePcSendJson(
      'GET',
      freeboxLocalRoot.replace(path: '/api_version'),
    );
    if (text == null) return null;
    try {
      return FreeboxAccess.parse(jsonDecode(text));
    } catch (_) {
      return null;
    }
  }

  /// Demande l'association. Rend le jeton et le numéro de suivi.
  static Future<FreeboxOutcome<({String token, String trackId})>> authorize(
    FreeboxAccess access,
    String deviceName,
  ) async {
    final reply = await _call(
      'POST',
      access.localBase.resolve('login/authorize/'),
      body: freeboxAuthorizeBody(deviceName),
    );
    if (reply == null) return const FreeboxOutcome.fail('not_local');
    final token = reply.field('app_token');
    final track = reply.field('track_id');
    if (!reply.success || token == null || track == null) {
      return FreeboxOutcome.fail(
          reply.errorCode.isEmpty ? 'bad_reply' : reply.errorCode);
    }
    return FreeboxOutcome.ok((token: token, trackId: track));
  }

  /// Où en est la validation sur l'écran de la Freebox.
  static Future<FreeboxGrant> grantStatus(
    FreeboxAccess access,
    String trackId,
  ) async {
    final reply = await _call(
      'GET',
      access.localBase.resolve('login/authorize/$trackId'),
    );
    return parseFreeboxGrant(reply?.field('status'));
  }

  /// Ouvre une session et rend son jeton.
  static Future<FreeboxOutcome<String>> _session(Uri base, String appToken) async {
    final login = await _call('GET', base.resolve('login/'));
    if (login == null) return const FreeboxOutcome.fail('unreachable');
    final challenge = login.field('challenge');
    if (challenge == null) return const FreeboxOutcome.fail('bad_reply');
    final session = await _call(
      'POST',
      base.resolve('login/session/'),
      body: {
        'app_id': freeboxAppId,
        'password': freeboxSessionPassword(appToken, challenge),
      },
    );
    if (session == null) return const FreeboxOutcome.fail('unreachable');
    final token = session.field('session_token');
    if (!session.success || token == null) {
      return FreeboxOutcome.fail(
          session.errorCode.isEmpty ? 'invalid_token' : session.errorCode);
    }
    return FreeboxOutcome.ok(token);
  }

  /// La liste des appareils (depuis chez l'ami, juste après l'association).
  static Future<FreeboxOutcome<List<FreeboxHost>>> hosts(
    FreeboxAccess access,
    String appToken,
  ) async {
    final base = access.localBase;
    final session = await _session(base, appToken);
    if (!session.ok) return FreeboxOutcome.fail(session.error);
    final reply = await _call(
      'GET',
      base.resolve('lan/browser/pub/'),
      headers: {'X-Fbx-App-Auth': session.value!},
    );
    if (reply == null) return const FreeboxOutcome.fail('unreachable');
    if (!reply.success) return FreeboxOutcome.fail(reply.errorCode);
    return FreeboxOutcome.ok(parseFreeboxHosts(reply.result));
  }

  /// Envoie le signal de réveil. Essaie l'accès à distance, puis le réseau
  /// local (utile quand Jon est chez son ami).
  static Future<FreeboxOutcome<bool>> wake(FreeboxLink link, String appToken) async {
    final access = link.access;
    final mac = normalizeMac(link.mac);
    if (access == null || mac == null || appToken.isEmpty) {
      return const FreeboxOutcome.fail('invalid_token');
    }
    var lastError = 'unreachable';
    for (final base in [access.remoteBase, access.localBase]) {
      if (base == null) continue;
      final session = await _session(base, appToken);
      if (!session.ok) {
        lastError = session.error;
        if (lastError != 'unreachable') break;
        continue;
      }
      final reply = await _call(
        'POST',
        base.resolve('lan/wol/pub/'),
        headers: {'X-Fbx-App-Auth': session.value!},
        body: freeboxWolBody(mac),
      );
      if (reply == null) continue;
      if (reply.success) return const FreeboxOutcome.ok(true);
      return FreeboxOutcome.fail(reply.errorCode);
    }
    return FreeboxOutcome.fail(lastError);
  }
}
