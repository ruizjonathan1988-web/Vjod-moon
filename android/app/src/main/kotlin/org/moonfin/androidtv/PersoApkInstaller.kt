package org.moonfin.androidtv

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import kotlin.concurrent.thread

/// Installs an update APK the app downloaded itself, through the system
/// installer, so a TV with no browser can update without Downloader.
object PersoApkInstaller {
    const val CHANNEL = "org.moonfin.androidtv/perso_update"

    private const val EXTRA_PATH = "org.moonfin.androidtv.PERSO_APK_PATH"

    /// Set by the activity: carries a refusal of the system back to Dart.
    var channel: MethodChannel? = null

    // Drawn on each run and handed to the installer alone, so [handle] answers
    // to nobody else.
    private val ACTION_STATUS = "org.moonfin.androidtv.PERSO_APK_STATUS." + UUID.randomUUID()

    fun install(activity: Activity, path: String, result: MethodChannel.Result) {
        thread(name = "moonfin-apk-install") {
            try {
                val installer = activity.packageManager.packageInstaller
                val params = PackageInstaller.SessionParams(
                    PackageInstaller.SessionParams.MODE_FULL_INSTALL,
                )
                // Android 12+ lets an app update itself without asking once it is
                // the one that installed itself; elsewhere the system asks as before.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    params.setRequireUserAction(
                        PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED,
                    )
                }
                val sessionId = installer.createSession(params)
                var committed = false
                try {
                    installer.openSession(sessionId).use { session ->
                        File(path).inputStream().use { input ->
                            session.openWrite("vjod.apk", 0, -1).use { output ->
                                input.copyTo(output)
                                session.fsync(output)
                            }
                        }
                        // Copied in the session: this one only takes room.
                        File(path).delete()
                        val status = Intent(activity, activity.javaClass)
                            .setAction(ACTION_STATUS)
                            .putExtra(EXTRA_PATH, path)
                        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                        } else {
                            PendingIntent.FLAG_UPDATE_CURRENT
                        }
                        val pending = PendingIntent.getActivity(activity, sessionId, status, flags)
                        session.commit(pending.intentSender)
                        committed = true
                    }
                } finally {
                    // A session left open keeps its share of the storage.
                    if (!committed) {
                        try {
                            installer.abandonSession(sessionId)
                        } catch (e: Exception) {
                        }
                    }
                }
                activity.runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                activity.runOnUiThread { result.error("install_failed", e.message, null) }
            }
        }
    }

    /// Whether VJOD may hand an APK to the installer. Android 8+ (Fire OS 7+)
    /// asks this per app: VJOD installed by Downloader has no right of its own
    /// to install, and Fire OS then shows a blocking « Pour votre sécurité »
    /// screen. Before Android 8 the global « sources inconnues » switch counts.
    fun canInstall(activity: Activity): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                activity.packageManager.canRequestPackageInstalls()
            } catch (e: Exception) {
                true
            }
        } else {
            true
        }

    /// Opens the setting that lets VJOD install its updates: the per-app page
    /// when the system has it, else the developer options (where Fire OS keeps
    /// « Installer des applications inconnues »), else the settings.
    fun openInstallSettings(activity: Activity): Boolean {
        val targets = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            targets.add(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + activity.packageName),
                ),
            )
        }
        targets.add(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))
        targets.add(Intent(Settings.ACTION_SETTINGS))
        for (intent in targets) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                activity.startActivity(intent)
                return true
            } catch (e: Exception) {
                // Try the next one.
            }
        }
        return false
    }

    /// When this copy was last installed or updated, in milliseconds.
    fun lastUpdateTime(activity: Activity): Long = try {
        @Suppress("DEPRECATION")
        activity.packageManager.getPackageInfo(activity.packageName, 0).lastUpdateTime
    } catch (e: Exception) {
        0L
    }

    /// The installer's answer comes back as an intent to the activity. When it
    /// needs the user to confirm, it carries the screen to show; when it
    /// refuses, Dart says why.
    fun handle(activity: Activity, intent: Intent?): Boolean {
        if (intent?.action != ACTION_STATUS) return false
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            val confirm: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_INTENT)
            }
            if (confirm != null) {
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    activity.startActivity(confirm)
                } catch (e: Exception) {
                    failed(intent, PackageInstaller.STATUS_FAILURE, e.message)
                }
            } else {
                failed(intent, PackageInstaller.STATUS_FAILURE, null)
            }
        } else if (status != PackageInstaller.STATUS_SUCCESS) {
            failed(intent, status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
        }
        return true
    }

    private fun failed(intent: Intent, status: Int, message: String?) {
        channel?.invokeMethod(
            "installFailed",
            mapOf("path" to intent.getStringExtra(EXTRA_PATH), "status" to status, "message" to message),
        )
    }
}
