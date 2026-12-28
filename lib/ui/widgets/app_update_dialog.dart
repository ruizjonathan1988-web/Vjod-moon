import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/app_update_service.dart';
import '../../data/services/update_install.dart';
import '../../data/services/vjod/ma_tv_reports.dart';
import '../../l10n/app_localizations.dart';
import '../../util/platform_detection.dart';
import '../../util/vjod_text.dart';
import '../navigation/app_router.dart' show PlayerRouteObserver, appRouter;
import '../screensaver/screensaver_controller.dart';
import 'track_selector_dialog.dart';
import 'vjod/vjod_empty.dart';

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
        // Assez haut pour ne rien prendre aux nouveautés ni aux boutons.
        if (MediaQuery.sizeOf(ctx).height >= 520)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Image.asset(
              VjodEmptyArt.update.asset,
              height: 84,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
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
  final builtAt = update.builtAt;
  final vjod = update.vjodVersion;
  await showUpdateProgress(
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
    failed: l10n.updateDownloadFailed,
    work: (job) async {
      final tempDir = await getTemporaryDirectory();
      final apk = _installsApkInApp(update);
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}'
        '${apk ? 'vjod_update.apk' : 'moonfin_updater.exe'}',
      );
      await job.download.run(update.downloadUri, file, onProgress: job.advance);
      if (job.closed) return deleteQuietly(file);

      if (!apk) {
        await Process.start(file.path, [], mode: ProcessStartMode.detached);
        exit(0);
      }
      // The window may be gone, and a film started since: installing closes VJOD.
      while (updateWouldInterrupt()) {
        job.say('La mise à jour s’installera à la fin de la lecture.');
        await Future<void>.delayed(const Duration(seconds: 5));
      }
      job.say('Installation en cours…');
      await _installApk(job, file);
    },
  );
}

/// Whether a film or a channel is being watched, paused or not.
bool updateWouldInterrupt() {
  // A paused film is no longer « playing », but its screen is still there.
  if (PlayerRouteObserver.instance.isPlayerActive.value) return true;
  final getIt = GetIt.instance;
  return getIt.isRegistered<ScreensaverController>() && getIt<ScreensaverController>().playbackActive;
}

/// Hands [file] to Android, which shows its own screen over the app or
/// installs without asking. Its refusal, now or later, comes back to [job].
Future<void> _installApk(UpdateJob job, File file) async {
  _apkChannel.setMethodCallHandler((call) async {
    if (call.method != 'installFailed') return;
    final a = call.arguments as Map;
    // The same installer also serves the emulators.
    if (a['path'] != file.path) return;
    final refused = ApkInstallRefused((a['status'] as num?)?.toInt() ?? 1, '${a['message'] ?? ''}');
    _reportUpdateFailure(refused);
    job.fail(updateFailureText(refused)!);
  });
  try {
    await _apkChannel.invokeMethod<bool>('installApk', {'path': file.path});
  } on PlatformException catch (e) {
    // The copy to the installer failed: the file would keep its room.
    await deleteQuietly(file);
    throw ApkInstallRefused(1, e.message ?? '');
  }
  job.say('Installation lancée. Suivez l’écran d’Android s’il s’affiche.');
}

void _reportUpdateFailure(Object error) {
  debugPrint('[Mise à jour] $error');
  if (error is ApkInstallRefused && error.byUser) return;
  MaTvReports.instance.report(MaTvReport(kind: 'error', where: 'maj', message: 'Mise à jour : $error'));
}

/// What the update window shows while [showUpdateProgress] works.
class UpdateJob extends ChangeNotifier {
  UpdateJob(this.title, [UpdateDownload? download]) : download = download ?? UpdateDownload();

  final String title;
  final UpdateDownload download;
  double progress = 0;

  /// The window, while it is open.
  Future<void>? window;

  final _done = Completer<void>();

  /// Replaces the bar once the download is over.
  String? message;
  bool failed = false;

  /// The person gave up during the download: what still runs stops there. A
  /// window taken away by a change of screen is not that, the work goes on.
  bool closed = false;

  /// Tells a failure when the window is no longer there to show it.
  void Function(String text)? unseen;

  void advance(double value) {
    progress = value;
    notifyListeners();
  }

  void say(String text) {
    // A refusal can come before the end of the call that asked.
    if (failed) return;
    message = text;
    notifyListeners();
  }

  void fail(String text) {
    failed = true;
    message = text;
    notifyListeners();
    unseen?.call(text);
  }

  /// « Plus tard » or the Back key. Past the download, Android is already at
  /// work: only the window goes.
  void leave() {
    if (message != null) return;
    closed = true;
    download.cancel();
  }
}

Future<void> _showUpdateFailure(BuildContext context, String title, String text) => showStyledPlayerDialog<void>(
  context,
  title: title,
  builder: (ctx) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(text, style: const TextStyle(color: Colors.redAccent, fontSize: 14)),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.bottomRight,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(AppLocalizations.of(ctx).close, style: const TextStyle(color: Colors.white)),
          ),
        ),
      ],
    ),
  ),
);

/// Runs [work] behind a window that can always be left: « Plus tard » and the
/// Back key stop the download. Returns once the window is closed. One update
/// at a time: a second call shows the one under way.
Future<void> showUpdateProgress(
  BuildContext context, {
  required String title,
  required String failed,
  required Future<void> Function(UpdateJob job) work,
  UpdateDownload? download,
}) async {
  final current = _currentJob;
  if (current != null && !current.closed) return _openUpdateWindow(context, current);
  // Given up a moment ago: it still has its file to erase.
  if (current != null) await current._done.future;
  if (!context.mounted) return;

  final job = _currentJob = UpdateJob(title, download);
  final window = _openUpdateWindow(context, job);
  try {
    await work(job);
  } catch (e) {
    // Giving up breaks the download: that is not a failure.
    if (!job.closed) {
      _reportUpdateFailure(e);
      job.fail(updateFailureText(e) ?? failed);
    }
  } finally {
    _currentJob = null;
    job._done.complete();
  }
  await window;
}

UpdateJob? _currentJob;

Future<void> _openUpdateWindow(BuildContext context, UpdateJob job) {
  job.unseen = null;
  return job.window ??= showStyledPlayerDialog<void>(
    context,
    title: job.title,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) job.leave();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: ListenableBuilder(
          listenable: job,
          builder: (context, _) {
            final message = job.message;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (message != null)
                  Text(
                    message,
                    style: TextStyle(
                      color: job.failed ? Colors.redAccent : Colors.white70,
                      fontSize: 14,
                    ),
                  )
                else ...[
                  LinearProgressIndicator(
                    value: job.progress,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${(job.progress * 100).toStringAsFixed(0)}%',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ],
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.bottomRight,
                  child: TextButton(
                    key: appUpdateLeaveKey,
                    autofocus: true,
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text(
                      message == null
                          ? vjodText(context, fr: 'Plus tard', en: 'Later', ru: 'Позже', zh: '稍后')
                          : AppLocalizations.of(context).close,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  ).whenComplete(() {
    job.window = null;
    job.unseen = (text) {
      // The screen that asked may be gone too.
      final shown = context.mounted ? context : appRouter.routerDelegate.navigatorKey.currentContext;
      if (shown != null && shown.mounted) unawaited(_showUpdateFailure(shown, job.title, text));
    };
  });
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

/// The way out of the progress window: « Plus tard », then « Fermer ».
const appUpdateLeaveKey = Key('app-update-leave');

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
