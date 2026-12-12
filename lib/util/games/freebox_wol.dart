import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Allumer le PC de jeu à distance par la Freebox de l'ami : VJOD demande à
/// la Freebox d'envoyer le signal de réveil (Wake on LAN) sur son réseau.
///
/// D'après la documentation officielle (dev.freebox.fr/sdk/os) :
/// - l'association (login/authorize) ne se fait que depuis le réseau local,
///   et l'ami la valide sur l'écran de la Freebox ;
/// - ensuite VJOD ouvre une session (challenge + HMAC-SHA1 du jeton) et
///   appelle `POST lan/wol/pub/` avec l'adresse MAC du PC, à distance par
///   l'accès HTTPS de la Freebox (api_domain + https_port).
///
/// Ce fichier ne contient que de la logique pure, testée dans
/// `test/util/games/freebox_wol_test.dart`.

/// L'adresse de la Freebox depuis son réseau local.
final freeboxLocalRoot = Uri.parse('http://mafreebox.freebox.fr');

const freeboxAppId = 'fr.vjod.pcdejeu';
const freeboxAppName = 'VJOD – PC de jeu';

/// Comment joindre l'interface de la Freebox (réponse de `/api_version`).
class FreeboxAccess {
  final String apiDomain;
  final int httpsPort;
  final bool httpsAvailable;
  final String apiBaseUrl;
  final int major;

  const FreeboxAccess({
    required this.apiDomain,
    required this.httpsPort,
    required this.httpsAvailable,
    required this.apiBaseUrl,
    required this.major,
  });

  /// L'adresse de l'interface depuis le réseau de l'ami, en HTTPS comme la
  /// Freebox l'exige désormais.
  Uri get localBase => freeboxLocalRoot.replace(
        scheme: 'https',
        port: 443,
        path: '${apiBaseUrl}v$major/',
      );

  /// L'adresse de l'interface depuis Internet (accès à distance activé dans
  /// Freebox OS). Null si l'accès HTTPS n'est pas disponible.
  Uri? get remoteBase => httpsAvailable && apiDomain.isNotEmpty && httpsPort > 0
      ? Uri(
          scheme: 'https',
          host: apiDomain,
          port: httpsPort,
          path: '${apiBaseUrl}v$major/',
        )
      : null;

  Map<String, Object> toJson() => {
        'api_domain': apiDomain,
        'https_port': httpsPort,
        'https_available': httpsAvailable,
        'api_base_url': apiBaseUrl,
        'api_version': '$major.0',
      };

  /// Lit `/api_version`. Null si la réponse n'est pas celle d'une Freebox.
  static FreeboxAccess? parse(Object? json) {
    if (json is! Map) return null;
    final version = json['api_version'];
    final base = json['api_base_url'];
    if (version is! String || base is! String || base.isEmpty) return null;
    final major = int.tryParse(version.split('.').first);
    if (major == null || major <= 0) return null;
    final port = json['https_port'];
    final domain = json['api_domain'];
    return FreeboxAccess(
      apiDomain: domain is String ? domain : '',
      httpsPort: port is int ? port : 0,
      httpsAvailable: json['https_available'] == true,
      apiBaseUrl: base.endsWith('/') ? base : '$base/',
      major: major,
    );
  }
}

/// Le mot de passe de session : HMAC-SHA1 du défi, avec le jeton comme clé.
String freeboxSessionPassword(String appToken, String challenge) =>
    Hmac(sha1, utf8.encode(appToken)).convert(utf8.encode(challenge)).toString();

/// Le corps de la demande d'association.
Map<String, String> freeboxAuthorizeBody(String deviceName) => {
      'app_id': freeboxAppId,
      'app_name': freeboxAppName,
      'app_version': '1.0',
      'device_name': deviceName.trim().isEmpty ? 'VJOD' : deviceName.trim(),
    };

/// La réponse type de la Freebox : `{success, result, error_code, msg}`.
class FreeboxReply {
  final bool success;
  final Object? result;
  final String errorCode;
  final String message;

  const FreeboxReply(this.success, this.result, this.errorCode, this.message);

  static FreeboxReply parse(Object? json) {
    if (json is! Map) return const FreeboxReply(false, null, 'bad_reply', '');
    return FreeboxReply(
      json['success'] == true,
      json['result'],
      json['error_code'] is String ? json['error_code'] as String : '',
      json['msg'] is String ? json['msg'] as String : '',
    );
  }

  String? field(String key) {
    final r = result;
    if (r is! Map) return null;
    final v = r[key];
    return v is String ? v : (v is int ? '$v' : null);
  }
}

/// L'état de l'association attendue sur l'écran de la Freebox.
enum FreeboxGrant { pending, granted, denied, timeout, unknown }

FreeboxGrant parseFreeboxGrant(String? status) => switch (status) {
      'pending' => FreeboxGrant.pending,
      'granted' => FreeboxGrant.granted,
      'denied' => FreeboxGrant.denied,
      'timeout' => FreeboxGrant.timeout,
      _ => FreeboxGrant.unknown,
    };

/// Un appareil connu de la Freebox (pour choisir le PC sans recopier son
/// adresse MAC).
class FreeboxHost {
  final String name;
  final String mac;
  final bool reachable;

  const FreeboxHost(this.name, this.mac, {this.reachable = false});

  @override
  bool operator ==(Object other) =>
      other is FreeboxHost && other.name == name && other.mac == mac;

  @override
  int get hashCode => Object.hash(name, mac);

  @override
  String toString() => 'FreeboxHost($name, $mac)';
}

final _macPattern = RegExp(r'^([0-9a-f]{2}:){5}[0-9a-f]{2}$');

/// Met une adresse MAC au format `aa:bb:cc:dd:ee:ff`, ou null si elle n'en
/// est pas une. Accepte les tirets et les majuscules.
String? normalizeMac(String raw) {
  final mac = raw.trim().toLowerCase().replaceAll('-', ':');
  return _macPattern.hasMatch(mac) ? mac : null;
}

/// Lit `lan/browser/pub/` : les appareils avec une adresse MAC, sans
/// doublon, ceux allumés d'abord puis par nom.
List<FreeboxHost> parseFreeboxHosts(Object? result) {
  if (result is! List) return const [];
  final byMac = <String, FreeboxHost>{};
  for (final h in result) {
    if (h is! Map) continue;
    final ident = h['l2ident'];
    if (ident is! Map || ident['id'] is! String) continue;
    final mac = normalizeMac(ident['id'] as String);
    if (mac == null) continue;
    final name = h['primary_name'] is String &&
            (h['primary_name'] as String).trim().isNotEmpty
        ? (h['primary_name'] as String).trim()
        : mac;
    final host = FreeboxHost(name, mac, reachable: h['reachable'] == true);
    final previous = byMac[mac];
    if (previous == null || (!previous.reachable && host.reachable)) {
      byMac[mac] = host;
    }
  }
  final hosts = byMac.values.toList()
    ..sort((a, b) {
      if (a.reachable != b.reachable) return a.reachable ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return hosts;
}

/// Le corps de la demande de réveil.
Map<String, String> freeboxWolBody(String mac) => {'mac': mac, 'password': ''};

/// Le lien gardé avec la Freebox : comment la joindre et quel PC réveiller.
/// Le jeton d'association est rangé à part, dans le coffre de l'appareil.
class FreeboxLink {
  final FreeboxAccess? access;
  final String mac;
  final String hostName;

  const FreeboxLink({this.access, this.mac = '', this.hostName = ''});

  bool get paired => access != null;
  bool get ready => paired && normalizeMac(mac) != null;

  FreeboxLink copyWith({FreeboxAccess? access, String? mac, String? hostName}) =>
      FreeboxLink(
        access: access ?? this.access,
        mac: mac ?? this.mac,
        hostName: hostName ?? this.hostName,
      );

  String encode() => jsonEncode({
        if (access != null) 'access': access!.toJson(),
        'mac': mac,
        'hostName': hostName,
      });

  static FreeboxLink decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const FreeboxLink();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const FreeboxLink();
      return FreeboxLink(
        access: FreeboxAccess.parse(map['access']),
        mac: map['mac'] is String ? map['mac'] as String : '',
        hostName: map['hostName'] is String ? map['hostName'] as String : '',
      );
    } catch (_) {
      return const FreeboxLink();
    }
  }
}

/// Un message clair pour Jon à partir d'un code d'erreur de la Freebox.
String freeboxErrorText(String code) => switch (code) {
      'insufficient_rights' =>
        'La Freebox refuse : dans Freebox OS, Paramètres > Gestion des accès > '
            'Applications, donne à « VJOD – PC de jeu » le droit de modifier '
            'les réglages.',
      'invalid_token' || 'pending_token' =>
        'L\'association avec la Freebox n\'est plus valable : refais-la depuis '
            'chez ton ami.',
      'unreachable' =>
        'Freebox injoignable : vérifie que l\'accès à distance est activé dans '
            'Freebox OS.',
      'not_local' =>
        'L\'association ne marche que depuis la Wi-Fi de ton ami.',
      _ => 'La Freebox n\'a pas pu envoyer le signal ($code).',
    };
