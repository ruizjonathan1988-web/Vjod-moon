import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/app_update_service.dart';
import '../../l10n/app_localizations.dart';
import '../../util/platform_detection.dart';
import '../../util/vjod_text.dart';
import 'track_selector_dialog.dart';

/// Checks for an update and shows the dialog or an appropriate snackbar.
Future<void> checkAndShowUpdateResult(BuildContext context) async {
  final result =
      await GetIt.instance<AppUpdateService>().checkForUpdateNowDetailed();
  if (!context.mounted) return;

  final update = result.update;
  if (update != null) {
    await showAppUpdateDialog(context, update);
    return;
  }

  final l10n = AppLocalizations.of(context);
  final message = switch (result.status) {
    DesktopUpdateCheckStatus.upToDate => l10n.youAreUpToDate,
    DesktopUpdateCheckStatus.checkFailed => l10n.couldNotCheckForUpdates,
    DesktopUpdateCheckStatus.unsupportedPlatform => l10n.updateChecksNotSupported,
    DesktopUpdateCheckStatus.managedByStore => l10n.updateChecksNotSupported,
    DesktopUpdateCheckStatus.disabledByPreference => l10n.updateNotificationsDisabled,
    DesktopUpdateCheckStatus.rateLimited => l10n.pleaseWaitBeforeChecking,
    DesktopUpdateCheckStatus.alreadyNotified => l10n.latestUpdateAlreadyShown,
    DesktopUpdateCheckStatus.updateAvailable => l10n.updateAvailable,
  };
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
  );
}

Future<void> showAppUpdateDialog(
  BuildContext context,
  DesktopUpdateInfo update,
) async {
  final l10n = AppLocalizations.of(context);

  final builtAt = update.builtAt;
  final vjod = update.vjodVersion;
  final choice = await showStyledPlayerDialog<String>(
    context,
    title: vjod != null
        ? vjodText(
            context,
            fr: 'VJOD $vjod est disponible',
            en: 'VJOD $vjod is available',
            ru: 'Доступна VJOD $vjod',
            zh: 'VJOD $vjod 已发布',
          )
        : builtAt != null
        ? vjodText(
            context,
            fr: 'Nouvelle version de VJOD (${vjodBuildDate(context, builtAt)})',
            en: 'New VJOD version (${vjodBuildDate(context, builtAt)})',
            ru: 'Новая версия VJOD (${vjodBuildDate(context, builtAt)})',
            zh: 'VJOD 新版本（${vjodBuildDate(context, builtAt)}）',
          )
        : l10n.updateAvailableTitle(update.version),
    showCancel: true,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // What the new version brings, as the build wrote it on the release.
        // The list scrolls in the room left by the buttons, which stay on
        // screen however long it is (a Fold folded is tall and narrow).
        if (update.vjodChanges.isNotEmpty)
          Flexible(
            child: Scrollbar(
              child: SingleChildScrollView(
                key: appUpdateChangesKey,
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final change in update.vjodChanges.take(8))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '• $change',
                          style: Theme.of(ctx).textTheme.bodyMedium,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (update.vjodChanges.isNotEmpty)
          Container(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        if (!PlatformDetection.isTV || _installsApkInApp(update))
          _UpdateOption(
            key: appUpdateDownloadKey,
            icon: Icons.download_rounded,
            label: l10n.download,
            value: 'download',
            // The remote lands on the install, not on the text above it.
            autofocus: true,
          ),
        _UpdateOption(
          icon: Icons.article_outlined,
          label: l10n.readReleaseNotes,
          value: 'notes',
        ),
      ],
    ),
  );

  if (choice == null || !context.mounted) return;

  if (choice == 'download' && _installsApkInApp(update)) {
    if (!await apkInstallAllowed()) {
      if (context.mounted) await showInstallRightDialog(context);
      return;
    }
    if (!context.mounted) return;
    await _downloadAndInstallWindowsUpdate(context, update);
    return;
  }

  if (choice == 'download' &&
      Platform.isWindows &&
      update.downloadUri.isScheme('https')) {
    await _downloadAndInstallWindowsUpdate(context, update);
    return;
  }

  final uri =
      choice == 'notes' ? Uri.parse(update.releaseNotesUrl) : update.downloadUri;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Installs [update] straight away when this app can do it itself (this
/// fork's Android APK): download with progress, then the system installer,
/// which on Android 12+ needs no tap once VJOD has updated itself once.
/// Elsewhere it offers the update as usual.
Future<void> installAppUpdateNow(BuildContext context, DesktopUpdateInfo update) async {
  if (_installsApkInApp(update)) {
    // Without the right to install, Android (Fire OS above all) answers with
    // its own blocking « Pour votre sécurité » screen, at every opening: VJOD
    // says what to do instead, once per version and per launch.
    if (!await apkInstallAllowed()) {
      final key = update.builtAt?.millisecondsSinceEpoch ?? update.version.hashCode;
      if (!_installRightAsked.add(key) || !context.mounted) return;
      await showInstallRightDialog(context);
      return;
    }
    if (!context.mounted) return;
    await _downloadAndInstallWindowsUpdate(context, update);
  } else {
    await showAppUpdateDialog(context, update);
  }
}

/// Versions for which the missing install right was already explained in
/// this launch: the update check runs again at each return to the app.
final Set<int> _installRightAsked = <int>{};

/// Whether this app may hand an APK to the system installer (true where the
/// question does not apply).
Future<bool> apkInstallAllowed() async {
  if (kIsWeb || !Platform.isAndroid) return true;
  try {
    return await _apkChannel.invokeMethod<bool>('canInstall') ?? true;
  } catch (_) {
    return true;
  }
}

/// Explains why the update can't install by itself and opens the setting.
Future<void> showInstallRightDialog(BuildContext context) async {
  final choice = await showStyledPlayerDialog<String>(
    context,
    title: vjodText(
      context,
      fr: 'Une mise à jour de VJOD attend',
      en: 'A VJOD update is waiting',
      ru: 'Ждёт обновление VJOD',
      zh: 'VJOD 有更新待安装',
    ),
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Text(
          vjodText(
            ctx,
            fr: 'Pour se mettre à jour toute seule, VJOD doit avoir le droit d\u2019installer des applis. '
                'C\u2019est à faire une seule fois.\n\n'
                'Sur Fire TV : Paramètres → Ma Fire TV → Options pour les développeurs → '
                'Installer des applications inconnues → VJOD : Activé.',
            en: 'To update by itself, VJOD needs the right to install apps. It is needed only once.\n\n'
                'On Fire TV: Settings → My Fire TV → Developer options → Install unknown apps → VJOD: On.',
            ru: 'Чтобы обновляться самой, VJOD нужно разрешение на установку приложений. Это делается один раз.\n\n'
                'Fire TV: Настройки → Мой Fire TV → Для разработчиков → Установка неизвестных приложений → VJOD: Вкл.',
            zh: '要自动更新，VJOD 需要安装应用的权限，只需设置一次。\n\n'
                'Fire TV：设置 → 我的 Fire TV → 开发者选项 → 安装未知应用 → VJOD：开启。',
          ),
          style: Theme.of(ctx).textTheme.bodyMedium,
            ),
          ),
        ),
        const SizedBox(height: 14),
        _UpdateOption(
          icon: Icons.settings_rounded,
          label: vjodText(ctx, fr: 'Ouvrir le réglage', en: 'Open the setting', ru: 'Открыть настройку', zh: '打开设置'),
          value: 'settings',
        ),
        _UpdateOption(
          icon: Icons.schedule_rounded,
          label: vjodText(ctx, fr: 'Plus tard', en: 'Later', ru: 'Позже', zh: '稍后'),
          value: 'later',
        ),
      ],
    ),
  );
  if (choice != 'settings') return;
  try {
    await _apkChannel.invokeMethod<bool>('openInstallSettings');
  } catch (_) {}
}

/// Whether [update] installs inside the app (no choice to make).
bool installsAppUpdateInApp(DesktopUpdateInfo update) => _installsApkInApp(update);

Future<void> _downloadAndInstallWindowsUpdate(
  BuildContext context,
  DesktopUpdateInfo update,
) async {
  final l10n = AppLocalizations.of(context);
  final valueNotifier = ValueNotifier<double>(0.0);
  final errorNotifier = ValueNotifier<String?>(null);

  final builtAt = update.builtAt;
  final vjod = update.vjodVersion;
  showStyledPlayerDialog<void>(
    context,
    title: vjod != null
        ? vjodText(
            context,
            fr: 'Mise à jour vers VJOD $vjod…',
            en: 'Updating to VJOD $vjod…',
            ru: 'Обновление до VJOD $vjod…',
            zh: '正在更新到 VJOD $vjod…',
          )
        : builtAt != null
        ? vjodText(
            context,
            fr: 'Mise à jour de VJOD (${vjodBuildDate(context, builtAt)})…',
            en: 'Updating VJOD (${vjodBuildDate(context, builtAt)})…',
            ru: 'Обновление VJOD (${vjodBuildDate(context, builtAt)})…',
            zh: '正在更新 VJOD（${vjodBuildDate(context, builtAt)}）…',
          )
        : l10n.updating,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: AnimatedBuilder(
          animation: Listenable.merge([valueNotifier, errorNotifier]),
          builder: (context, child) {
            final error = errorNotifier.value;
            if (error != null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    error,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: Text(
                        l10n.close,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ],
              );
            }

            final progress = valueNotifier.value;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                  value: progress,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
                ),
                const SizedBox(height: 12),
                Text(
                  '${(progress * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  try {
    final tempDir = await getTemporaryDirectory();
    final apk = _installsApkInApp(update);
    final file = File(
      '${tempDir.path}${Platform.pathSeparator}'
      '${apk ? 'vjod_update.apk' : 'moonfin_updater.exe'}',
    );
    if (await file.exists()) {
      await file.delete();
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);

    try {
      final request = await client.getUrl(update.downloadUri);
      final response = await request.close();

      if (response.statusCode != 200) {
        throw Exception('Server returned status code ${response.statusCode}');
      }

      final contentLength = response.contentLength;
      var downloaded = 0;
      final sink = file.openWrite();

      await for (final chunk in response) {
        sink.add(chunk);
        downloaded += chunk.length;
        if (contentLength > 0) {
          valueNotifier.value = downloaded / contentLength;
        }
      }
      await sink.flush();
      await sink.close();
    } finally {
      client.close();
    }

    if (apk) {
      // Android shows its own install screen over the app; this dialog stays
      // behind it with a way out if the install is refused.
      await _apkChannel.invokeMethod<bool>('installApk', {'path': file.path});
      errorNotifier.value =
          'Installation lancée. Si rien ne s’affiche, autorisez VJOD à '
          'installer des applis inconnues dans les réglages Android, '
          'puis recommencez.';
      return;
    }

    await Process.start(
      file.path,
      [],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  } catch (e) {
    debugPrint('Windows in-app update failed: $e');
    errorNotifier.value = l10n.updateDownloadFailed;
  }
}

const _apkChannel = MethodChannel('org.moonfin.androidtv/perso_update');

/// An Android APK this app can download and hand to the system installer
/// itself, so a TV without a browser can update too.
bool _installsApkInApp(DesktopUpdateInfo update) =>
    !kIsWeb &&
    Platform.isAndroid &&
    update.downloadUri.isScheme('https') &&
    update.downloadUri.path.toLowerCase().endsWith('.apk');

/// The update dialog's scrolling list of changes and its install button,
/// found by the tests.
const appUpdateChangesKey = Key('app-update-changes');
const appUpdateDownloadKey = Key('app-update-download');

class _UpdateOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool autofocus;

  const _UpdateOption({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      autofocus: autofocus,
      onTap: () => Navigator.of(context).pop(value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 22, color: Colors.white70),
            const SizedBox(width: 16),
            // A long label wraps instead of running off a narrow screen.
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 15, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
