package org.moonfin.androidtv

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Lets VJOD find the "Jeux" folder the viewer fills with their own games:
/// lists the storage volumes (internal memory, USB sticks, SD cards) with the
/// name the system gives them, and opens the "All files access" screen, or
/// the closest screen the box actually has.
object DeviceGamesStorage {
    const val CHANNEL = "org.moonfin.vjod/device_games"

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "volumes" -> result.success(
                runCatching { volumes(context) }.getOrDefault(emptyList()),
            )
            "openAllFilesAccess" -> result.success(openAllFilesAccess(context))
            else -> result.notImplemented()
        }
    }

    /// Every mounted volume, root path first. getExternalFilesDirs works on
    /// every version and only lists volumes the app can reach; on Android 11+
    /// StorageManager adds the ones it missed (some USB sticks on TV boxes).
    private fun volumes(context: Context): List<Map<String, Any?>> {
        val out = LinkedHashMap<String, Map<String, Any?>>()
        val sm = context.getSystemService(Context.STORAGE_SERVICE) as? StorageManager
        for (dir in context.getExternalFilesDirs(null)) {
            if (dir == null) continue
            val path = dir.absolutePath
            val cut = path.indexOf("/Android/")
            if (cut <= 0) continue
            val root = path.substring(0, cut)
            val volume = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                runCatching { sm?.getStorageVolume(dir) }.getOrNull()
            } else {
                null
            }
            val state = runCatching { Environment.getExternalStorageState(dir) }
                .getOrDefault(Environment.MEDIA_UNKNOWN)
            out[root] = describe(context, root, dir, volume, state)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && sm != null) {
            for (volume in runCatching { sm.storageVolumes }.getOrDefault(emptyList())) {
                val dir = volume.directory ?: continue
                val root = dir.absolutePath
                if (out.containsKey(root)) continue
                out[root] = describe(context, root, dir, volume, volume.state)
            }
        }
        return out.values.toList()
    }

    private fun describe(
        context: Context,
        root: String,
        dir: File,
        volume: StorageVolume?,
        state: String,
    ): Map<String, Any?> {
        val primary = volume?.isPrimary ?: (root == Environment.getExternalStorageDirectory().absolutePath)
        val removable = volume?.isRemovable
            ?: runCatching { Environment.isExternalStorageRemovable(dir) }.getOrDefault(!primary)
        val description = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            runCatching { volume?.getDescription(context) }.getOrNull()
        } else {
            null
        }
        return mapOf(
            "path" to root,
            "description" to description,
            "primary" to primary,
            "removable" to removable,
            "mounted" to (state == Environment.MEDIA_MOUNTED ||
                state == Environment.MEDIA_MOUNTED_READ_ONLY),
        )
    }

    /// Opens, in order: VJOD's own "All files access" switch, the list of
    /// apps with that access, then VJOD's app info page. Many TV boxes ship
    /// without the first two screens. Returns which one opened: "app",
    /// "list", "details", or null when none did.
    private fun openAllFilesAccess(context: Context): String? {
        val pkg = Uri.parse("package:${context.packageName}")
        val targets = mutableListOf<Pair<String, Intent>>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            targets.add("app" to Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, pkg))
            targets.add("list" to Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
        }
        targets.add("details" to Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg))
        for ((name, intent) in targets) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
                return name
            } catch (_: Exception) {
                // Try the next screen.
            }
        }
        return null
    }
}
