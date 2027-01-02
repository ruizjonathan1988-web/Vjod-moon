import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../preference/user_preferences.dart';
import '../../util/app_distribution.dart';
import '../../util/vjod_build.dart';
import '../../util/vjod_changes.dart';

enum DesktopUpdateCheckStatus {
  updateAvailable,
  upToDate,
  checkFailed,
  unsupportedPlatform,
  managedByStore,
  disabledByPreference,
  rateLimited,
  alreadyNotified,
}

class DesktopUpdateCheckResult {
  final DesktopUpdateCheckStatus status;
  final DesktopUpdateInfo? update;

  const DesktopUpdateCheckResult({
    required this.status,
    this.update,
  });
}

class DesktopUpdateInfo {
  final String version;

  /// Direct download link for the matching release asset, or the releases page
  /// when there is no single asset to pick (e.g. Linux).
  final Uri downloadUri;
  final String releaseNotesUrl;

  /// For this fork's builds: when the new one was published, shown instead
  /// of a version number ("VJOD du 29/10 à 13h53").
  final DateTime? builtAt;

  /// For this fork's builds: VJOD's number (« 4.1 ») and what it brings, as
  /// the build wrote them on the release. Null and empty when it didn't.
  final String? vjodVersion;
  final List<String> vjodChanges;

  const DesktopUpdateInfo({
    required this.version,
    required this.downloadUri,
    required this.releaseNotesUrl,
    this.builtAt,
    this.vjodVersion,
    this.vjodChanges = const [],
  });
}

class AppUpdateService {
  AppUpdateService(this._store, this._userPreferences);

  static const _latestReleaseHost = 'api.github.com';
  static const _latestReleasePath = '/repos/Moonfin-Client/Moonfin-Core/releases/latest';

  /// This fork's Android builds look for updates on its own release, which
  /// keeps one APK per device under a fixed name, not on Moonfin's.
  static const _persoReleasePath =
      '/repos/ruizjonathan1988-web/Vjod-moon/releases/tags/perso-latest';
  static const _persoChannel = MethodChannel('org.moonfin.androidtv/perso_update');

  /// The trial channel: each new build reaches the devices set to it first
  /// (perso-beta); the others get it once the admin validates it on the Ma TV
  /// page, which copies it to perso-latest.
  static const _persoBetaReleasePath =
      '/repos/ruizjonathan1988-web/Vjod-moon/releases/tags/perso-beta';
  static const betaChannelKey = 'vjod_update_beta_channel';

  /// Whether this device takes the trial versions (set per device).
  bool get betaChannel => _store.getBool(betaChannelKey) ?? false;
  Future<void> setBetaChannel(bool on) async {
    await _store.setBool(betaChannelKey, on);
    // Look again at once on the other channel.
    await _store.setInt(_lastCheckMsKey, 0);
  }

  /// VJOD on the Mac looks on its own release (mac-latest), whose notes
  /// name the commit it was built from.
  static const _persoMacReleasePath =
      '/repos/ruizjonathan1988-web/Vjod-moon/releases/tags/mac-latest';

  static bool get _isPersoMac =>
      AppDistribution.channel == DistributionChannel.macosDmg &&
      VjodBuild.commit.isNotEmpty;

  static bool get isPersoBuild =>
      AppDistribution.channel == DistributionChannel.apk ||
      AppDistribution.channel == DistributionChannel.androidTvApk ||
      _isPersoMac;
  static const _checkCooldown = Duration(hours: 24);

  static const _lastCheckMsKey = 'app_update_last_check_ms';
  static const _lastNotifiedVersionKey = 'app_update_last_notified_version';

  /// Installers that deliver their own updates. The distribution channel only
  /// records which artifact a build came from, and stores that redistribute the
  /// sideload APK unchanged (the Amazon Appstore does) would otherwise offer a
  /// GitHub download they can never install.
  static const _storeInstallerPackages = <String>{
    'com.android.vending',
    'com.amazon.venezia',
    'com.sec.android.app.samsungapps',
    'com.huawei.appmarket',
    'com.xiaomi.mipicks',
    'org.fdroid.fdroid',
  };

  static bool isStoreInstaller(String? installer) {
    return _storeInstallerPackages.contains(
      installer?.trim().toLowerCase() ?? '',
    );
  }

  final PreferenceStore _store;
  final UserPreferences _userPreferences;

  Future<DesktopUpdateInfo?> checkForUpdateIfDue() async {
    final result = await _checkForUpdate(
      enforceCooldown: true,
      respectNotificationPreference: true,
      suppressIfAlreadyNotified: true,
    );
    return result.update;
  }

  Future<DesktopUpdateInfo?> checkForUpdateNow() async {
    final result = await checkForUpdateNowDetailed();
    return result.update;
  }

  Future<DesktopUpdateCheckResult> checkForUpdateNowDetailed() {
    return _checkForUpdate(
      enforceCooldown: false,
      respectNotificationPreference: false,
      suppressIfAlreadyNotified: false,
    );
  }

  Future<DesktopUpdateCheckResult> _checkForUpdate({
    required bool enforceCooldown,
    required bool respectNotificationPreference,
    required bool suppressIfAlreadyNotified,
  }) async {
    if (!AppDistribution.supportsInAppUpdates) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.unsupportedPlatform,
      );
    }

    if (await _isStoreInstalled()) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.managedByStore,
      );
    }

    if (respectNotificationPreference) {
      final notificationsEnabled = _userPreferences.get(UserPreferences.updateNotificationsEnabled);
      if (!notificationsEnabled) {
        return const DesktopUpdateCheckResult(
          status: DesktopUpdateCheckStatus.disabledByPreference,
        );
      }
    }

    final now = DateTime.now().toUtc();
    final lastCheckMs = _store.getInt(_lastCheckMsKey);
    if (enforceCooldown && lastCheckMs != null && lastCheckMs > 0) {
      final lastCheckAt = DateTime.fromMillisecondsSinceEpoch(lastCheckMs, isUtc: true);
      // A perso build is republished several times a day, so it looks again
      // every hour rather than once a day.
      final cooldown =
          isPersoBuild ? const Duration(hours: 1) : _checkCooldown;
      if (now.difference(lastCheckAt) < cooldown) {
        return const DesktopUpdateCheckResult(
          status: DesktopUpdateCheckStatus.rateLimited,
        );
      }
    }

    await _store.setInt(_lastCheckMsKey, now.millisecondsSinceEpoch);

    final trial = isPersoBuild && !_isPersoMac && betaChannel;
    var release = await _fetchLatestRelease(
      _isPersoMac
          ? _persoMacReleasePath
          : trial
          ? _persoBetaReleasePath
          : isPersoBuild
          ? _persoReleasePath
          : _latestReleasePath,
    );
    // No trial release yet (GitHub answers 404): the validated one. Any other
    // failure (no network, GitHub's hourly limit) says it couldn't check,
    // rather than « à jour » against the validated version.
    if (release == null && trial && trialFallsBackToValidated(_lastFetchStatus)) {
      release = await _fetchLatestRelease(_persoReleasePath);
    }
    if (release == null) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.checkFailed,
      );
    }

    if (_isPersoMac) return _persoMacResult(release, suppressIfAlreadyNotified);
    if (isPersoBuild) {
      return _persoResult(release, suppressIfAlreadyNotified);
    }

    final currentVersion = await _currentAppVersion();
    if (!_isNewerVersion(release.version, currentVersion)) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.upToDate,
      );
    }

    final lastNotified = _store.getString(_lastNotifiedVersionKey);
    if (suppressIfAlreadyNotified &&
        _normalizeVersion(lastNotified) == _normalizeVersion(release.version)) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.alreadyNotified,
      );
    }

    await _store.setString(_lastNotifiedVersionKey, release.version);

    final asset = _selectAsset(release.assets);
    return DesktopUpdateCheckResult(
      status: DesktopUpdateCheckStatus.updateAvailable,
      update: DesktopUpdateInfo(
        version: release.version,
        downloadUri: asset != null
            ? Uri.parse(asset.downloadUrl)
            : Uri.parse(release.releaseNotesUrl),
        releaseNotesUrl: release.releaseNotesUrl,
      ),
    );
  }

  /// VJOD on the Mac is out of date when the release was built from another
  /// commit than this copy (the DMG has to be opened and the app dragged in,
  /// so the update is offered, never installed on its own).
  Future<DesktopUpdateCheckResult> _persoMacResult(
    _LatestRelease release,
    bool suppressIfAlreadyNotified,
  ) async {
    final asset = _selectAsset(release.assets);
    final commit = vjodCommitFromNotes(release.notes);
    if (asset == null || commit == null || commit == VjodBuild.commit) {
      return const DesktopUpdateCheckResult(status: DesktopUpdateCheckStatus.upToDate);
    }
    // Offered once per new build, not at every opening.
    if (suppressIfAlreadyNotified && _store.getString(_lastNotifiedVersionKey) == commit) {
      return const DesktopUpdateCheckResult(status: DesktopUpdateCheckStatus.alreadyNotified);
    }
    await _store.setString(_lastNotifiedVersionKey, commit);
    final published = DateTime.tryParse(asset.updatedAt ?? '')?.toLocal();
    return DesktopUpdateCheckResult(
      status: DesktopUpdateCheckStatus.updateAvailable,
      update: DesktopUpdateInfo(
        version: commit,
        downloadUri: Uri.parse(asset.downloadUrl),
        releaseNotesUrl: release.releaseNotesUrl,
        builtAt: published,
        vjodVersion: vjodVersionFromTitle(release.title),
        vjodChanges: vjodChangesFromNotes(release.notes),
      ),
    );
  }

  /// The perso APK is newer when it was published after this copy was
  /// installed: the release keeps a single file per device, so its upload
  /// time is its version.
  Future<DesktopUpdateCheckResult> _persoResult(
    _LatestRelease release,
    bool suppressIfAlreadyNotified,
  ) async {
    await _ensureAbiKnown();
    if (_noArm) {
      // Android would refuse the file, downloaded again every hour.
      debugPrint('[Mise à jour] aucun fichier pour ce processeur de PC');
      return const DesktopUpdateCheckResult(status: DesktopUpdateCheckStatus.upToDate);
    }
    final asset = _selectAsset(release.assets);
    final published = DateTime.tryParse(asset?.updatedAt ?? '');
    DateTime? installed;
    try {
      final ms = await _persoChannel.invokeMethod<int>('lastUpdateTime');
      if (ms != null && ms > 0) {
        installed = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      }
    } catch (_) {}
    final offered = persoFileVersion(label: asset?.label, title: release.title);
    if (asset == null ||
        !persoUpdateIsNewer(
          published: published,
          installed: installed,
          releaseVersion: offered,
          currentVersion: VjodBuild.version,
        )) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.upToDate,
      );
    }

    final local = (published ?? DateTime.now().toUtc()).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    // Shown as "v2026.10.25-2241": the day and time the build was published.
    final version =
        '${local.year}.${two(local.month)}.${two(local.day)}'
        '-${two(local.hour)}${two(local.minute)}';
    // Not held back once offered: a perso build updates itself at every
    // opening (an hour apart at most) until the new one is installed.
    await _store.setString(_lastNotifiedVersionKey, version);

    return DesktopUpdateCheckResult(
      status: DesktopUpdateCheckStatus.updateAvailable,
      update: DesktopUpdateInfo(
        version: version,
        downloadUri: Uri.parse(asset.downloadUrl),
        releaseNotesUrl: release.releaseNotesUrl,
        builtAt: local,
        vjodVersion: offered,
        vjodChanges: vjodChangesFromNotes(release.notes),
      ),
    );
  }

  /// Whether a store installed this copy. Only the Android APK channels can end
  /// up store-installed while still carrying the in-app updater.
  Future<bool> _isStoreInstalled() async {
    final channel = AppDistribution.channel;
    if (channel != DistributionChannel.apk &&
        channel != DistributionChannel.androidTvApk) {
      return false;
    }

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      return isStoreInstaller(packageInfo.installerStore);
    } catch (_) {
      return false;
    }
  }

  Future<String> _currentAppVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final version = packageInfo.version.trim();
      if (version.isNotEmpty) {
        return version;
      }
    } catch (_) {}
    return '0.0.0';
  }

  /// The HTTP status of the last release fetch (null: no answer at all).
  int? _lastFetchStatus;

  Future<_LatestRelease?> _fetchLatestRelease(String path) async {
    _lastFetchStatus = null;
    final client = HttpClient()
      ..userAgent = 'MoonfinUpdateChecker/1.0'
      ..connectionTimeout = const Duration(seconds: 10);

    try {
      final request = await client.getUrl(Uri.https(_latestReleaseHost, path));
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');

      final response = await request.close().timeout(const Duration(seconds: 10));
      _lastFetchStatus = response.statusCode;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return null;
      }

      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      final tagName = decoded['tag_name']?.toString();
      if (tagName == null || tagName.trim().isEmpty) {
        return null;
      }

      final htmlUrl = decoded['html_url']?.toString() ??
          'https://github.com/Moonfin-Client/Moonfin-Core/releases/latest';

      final assetsJson = decoded['assets'];
      final assets = <_ReleaseAsset>[];
      String? notesUrl;
      if (assetsJson is List) {
        for (final asset in assetsJson) {
          if (asset is! Map) {
            continue;
          }
          final name = asset['name']?.toString();
          final downloadUrl = asset['browser_download_url']?.toString();
          if (name == null || name.isEmpty || downloadUrl == null || downloadUrl.isEmpty) {
            continue;
          }
          if (name == vjodNotesAsset) {
            notesUrl = downloadUrl;
            continue;
          }
          assets.add(
            _ReleaseAsset(
              name: name,
              downloadUrl: downloadUrl,
              updatedAt: asset['updated_at']?.toString(),
              label: asset['label']?.toString(),
            ),
          );
        }
      }

      // VJOD: what changes is in a file next to the APKs (nouveautes.txt),
      // not on the public release page; the page only says a version is out.
      var notes = decoded['body']?.toString();
      if (notesUrl != null) {
        try {
          final r = await client.getUrl(Uri.parse(notesUrl));
          final res = await r.close().timeout(const Duration(seconds: 10));
          if (res.statusCode >= 200 && res.statusCode < 300) {
            notes = '${notes ?? ''}\n${await res.transform(utf8.decoder).join()}';
          } else {
            await res.drain<void>();
          }
        } catch (_) {}
      }

      return _LatestRelease(
        version: tagName,
        assets: assets,
        releaseNotesUrl: htmlUrl,
        title: decoded['name']?.toString(),
        notes: notes,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Asset to download for this build's channel, or null when there is no
  /// single asset to pick (Linux) or none matched.
  _ReleaseAsset? _selectAsset(List<_ReleaseAsset> assets) {
    if (assets.isEmpty) return null;

    switch (AppDistribution.channel) {
      case DistributionChannel.apk:
        // A recent phone takes the small file when there is one.
        final pick = selectPhoneApkName([for (final a in assets) a.name], arm64: _arm64);
        if (pick != null) return assets.firstWhere((a) => a.name == pick);
        return _firstByExtension(assets, const ['.apk']);
      case DistributionChannel.androidTvApk:
        // Each box takes the small file made for it when there is one.
        final names = [for (final a in assets) a.name];
        final pick = selectTvApkName(names, arm32: _arm32, arm64: _arm64);
        if (pick != null) return assets.firstWhere((a) => a.name == pick);
        return _firstWhere(assets, '.apk', requireSubstring: 'tv') ??
            _firstByExtension(assets, const ['.apk']);
      case DistributionChannel.macosDmg:
        return _firstByExtension(assets, const ['.dmg']);
      case DistributionChannel.windows:
        final isArm64 = Platform.version.toLowerCase().contains('windows_arm64');
        if (isArm64) {
          return _firstWhere(assets, '.exe', requireSubstring: 'arm64') ??
              _firstByExtension(assets, const ['.exe']);
        } else {
          return _firstWhere(assets, '.exe', excludeSubstring: 'arm64') ??
              _firstByExtension(assets, const ['.exe']);
        }
      default:
        return null;
    }
  }

  /// This Android device's processor, read once before the first update check
  /// (see [_ensureAbiKnown]). Both false when unknown: the full file, which
  /// runs everywhere, is then the one to take.
  static bool _arm32 = false;
  static bool _arm64 = false;
  static bool _abiKnown = false;

  /// A PC processor without ARM translation: no file of the release runs there.
  static bool _noArm = false;

  static Future<void> _ensureAbiKnown() async {
    if (_abiKnown || !Platform.isAndroid) return;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      _arm32 = info.supported64BitAbis.isEmpty;
      _arm64 = info.supportedAbis.firstOrNull == 'arm64-v8a';
      _noArm = info.supportedAbis.isNotEmpty && !info.supportedAbis.any((a) => a.startsWith('arm'));
      _abiKnown = true;
    } catch (e) {
      debugPrint('[Mise à jour] processeur inconnu, fichier complet : $e');
    }
  }

  _ReleaseAsset? _firstWhere(
    List<_ReleaseAsset> assets,
    String extension, {
    String? requireSubstring,
    String? excludeSubstring,
  }) {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (!lower.endsWith(extension)) continue;
      if (requireSubstring != null && !lower.contains(requireSubstring)) continue;
      if (excludeSubstring != null && lower.contains(excludeSubstring)) continue;
      return asset;
    }
    return null;
  }

  _ReleaseAsset? _firstByExtension(List<_ReleaseAsset> assets, List<String> preferredExtensions) {
    for (final extension in preferredExtensions) {
      for (final asset in assets) {
        if (asset.name.toLowerCase().endsWith(extension)) {
          return asset;
        }
      }
    }
    return null;
  }

  bool _isNewerVersion(String candidate, String current) {
    final candidateParts = _parseSemverCore(candidate);
    final currentParts = _parseSemverCore(current);
    final maxLength = candidateParts.length > currentParts.length
        ? candidateParts.length
        : currentParts.length;

    for (var i = 0; i < maxLength; i++) {
      final left = i < candidateParts.length ? candidateParts[i] : 0;
      final right = i < currentParts.length ? currentParts[i] : 0;
      if (left > right) {
        return true;
      }
      if (left < right) {
        return false;
      }
    }
    return false;
  }

  List<int> _parseSemverCore(String raw) {
    final normalized = _normalizeVersion(raw);
    if (normalized.isEmpty) {
      return const [0, 0, 0];
    }

    final core = normalized.split('-').first.split('+').first;
    final pieces = core.split('.');
    final numbers = <int>[];
    for (final piece in pieces) {
      final value = int.tryParse(piece.replaceAll(RegExp(r'[^0-9]'), ''));
      numbers.add(value ?? 0);
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return numbers;
  }

  String _normalizeVersion(String? raw) {
    if (raw == null) {
      return '';
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
      return trimmed.substring(1);
    }
    return trimmed;
  }
}

class _LatestRelease {
  final String version;
  final List<_ReleaseAsset> assets;
  final String releaseNotesUrl;
  final String? title;
  final String? notes;

  const _LatestRelease({
    required this.version,
    required this.assets,
    required this.releaseNotesUrl,
    this.title,
    this.notes,
  });
}

class _ReleaseAsset {
  final String name;
  final String downloadUrl;
  final String? updatedAt;

  /// « VJOD 5.96 »: the version of this very file (perso-apk.yml).
  final String? label;

  const _ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.updatedAt,
    this.label,
  });
}

/// The small update files for recent devices (64-bit ARM). They are APKs under
/// another extension: nobody installs them by hand from the release page, and
/// the versions of VJOD that don't know them never pick them.
const phoneArm64Asset = 'moonfin-fold-arm64.maj';
const tvArm64Asset = 'moonfin-tv-arm64.maj';

/// Whether the release file [name] is an APK this app can install by itself:
/// the full ones (.apk) and the small ones above (.maj).
bool isAndroidInstallFile(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.apk') || lower.endsWith('.maj');
}

/// The phone file to install from the release's [names]: the small one on a
/// recent phone ([arm64]) when it is there, the full one otherwise. Null when
/// neither is there.
@visibleForTesting
String? selectPhoneApkName(List<String> names, {required bool arm64}) {
  if (arm64 && names.contains(phoneArm64Asset)) return phoneArm64Asset;
  return names.where((n) => n.toLowerCase().endsWith('.apk') && !n.toLowerCase().contains('tv')).firstOrNull;
}

/// The TV file to install from the release's [names]: the small one made for
/// this box ([arm32] or [arm64]) when it is there, the full one otherwise.
/// Null when neither is there.
@visibleForTesting
String? selectTvApkName(List<String> names, {required bool arm32, bool arm64 = false}) {
  if (arm64 && names.contains(tvArm64Asset)) return tvArm64Asset;
  bool tv(String n) => n.toLowerCase().endsWith('.apk') && n.toLowerCase().contains('tv');
  final light = names.where((n) => tv(n) && n.toLowerCase().contains('arm32'));
  final full = names.where((n) => tv(n) && !n.toLowerCase().contains('arm32'));
  if (arm32 && light.isNotEmpty) return light.first;
  return full.firstOrNull;
}

/// The VJOD number of the APK a device would download: the one written on the
/// file ([label]) when there is one, the release's [title] otherwise. The
/// title is shared by every device, so it can be ahead of a file whose build
/// failed: trusting it alone reinstalled the same version every hour.
@visibleForTesting
String? persoFileVersion({required String? label, required String? title}) =>
    vjodVersionFromTitle(label) ?? vjodVersionFromTitle(title);

/// Whether the perso APK of a release should replace this copy. The VJOD
/// number decides when the release title carries one that differs from this
/// copy's (5.70 replaces 5.65 even when 5.65 was reinstalled by hand after
/// 5.70 came out). Same number, or none: the upload time decides, as before.
@visibleForTesting
bool persoUpdateIsNewer({
  required DateTime? published,
  required DateTime? installed,
  required String? releaseVersion,
  required String currentVersion,
}) {
  final cmp = compareVjodVersions(releaseVersion, currentVersion);
  if (cmp != null && cmp != 0) return cmp > 0;
  if (published == null || installed == null) return false;
  return published.isAfter(installed.add(const Duration(minutes: 2)));
}

/// Compares two VJOD numbers (« 5.70 » and « 5.65 »), part by part. Null when
/// either can't be read.
@visibleForTesting
int? compareVjodVersions(String? a, String? b) {
  List<int>? parts(String? v) {
    if (v == null || !RegExp(r'^\d+(\.\d+)*$').hasMatch(v.trim())) return null;
    return v.trim().split('.').map(int.parse).toList();
  }

  final x = parts(a);
  final y = parts(b);
  if (x == null || y == null) return null;
  for (var i = 0; i < x.length || i < y.length; i++) {
    final l = i < x.length ? x[i] : 0;
    final r = i < y.length ? y[i] : 0;
    if (l != r) return l > r ? 1 : -1;
  }
  return 0;
}

/// Whether a device set to trial versions may look at the validated release
/// when the trial one can't be read: only when it doesn't exist (404).
@visibleForTesting
bool trialFallsBackToValidated(int? status) => status == 404;
