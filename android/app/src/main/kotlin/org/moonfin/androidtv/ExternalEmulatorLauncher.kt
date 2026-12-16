package org.moonfin.androidtv

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// VJOD 5.48 : ouvre un jeu préparé par VJOD dans un émulateur installé
/// (Dolphin, PPSSPP, melonDS, Flycast). Le fichier reste dans VJOD ; il est
/// prêté à l'émulateur par un lien de partage en lecture seule.
object ExternalEmulatorLauncher {
    const val CHANNEL = "org.moonfin.vjod/emulators"

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installed" -> {
                val packages = call.argument<List<String>>("packages") ?: emptyList()
                val pm = context.packageManager
                result.success(packages.filter { pkg ->
                    pm.getLaunchIntentForPackage(pkg) != null ||
                        pm.getLeanbackLaunchIntentForPackage(pkg) != null
                })
            }
            "launch" -> result.success(launch(context, call))
            "openStore" -> {
                val pkg = call.argument<String>("package")
                result.success(pkg != null && openStore(context, pkg))
            }
            else -> result.notImplemented()
        }
    }

    private fun launch(context: Context, call: MethodCall): Boolean {
        val pkg = call.argument<String>("package") ?: return false
        val activity = call.argument<String>("activity") ?: return false
        val action = call.argument<String>("action") ?: Intent.ACTION_VIEW
        val path = call.argument<String>("path") ?: return false
        val extraKey = call.argument<String>("extraKey")
        val clearTask = call.argument<Boolean>("clearTask") ?: false
        val file = File(path)
        if (!file.exists()) return false
        return try {
            val uri: Uri = FileProvider.getUriForFile(
                context,
                context.packageName + ".games",
                file,
            )
            context.grantUriPermission(pkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            val intent = Intent(action).setClassName(pkg, activity)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (clearTask) intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            if (extraKey != null) {
                intent.putExtra(extraKey, uri.toString())
                // Un extra ne porte pas la permission : le ClipData, si.
                intent.clipData = ClipData.newRawUri(file.name, uri)
            } else {
                intent.setDataAndType(uri, "application/octet-stream")
            }
            context.startActivity(intent)
            true
        } catch (e: Exception) {
            android.util.Log.w("VJOD", "Émulateur : ${e.message}")
            false
        }
    }

    private fun openStore(context: Context, pkg: String): Boolean {
        val targets = listOf(
            Uri.parse("market://details?id=$pkg"),
            Uri.parse("https://play.google.com/store/apps/details?id=$pkg"),
        )
        for (uri in targets) {
            try {
                context.startActivity(
                    Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }
}

/// Le fournisseur de liens de partage des jeux (sa propre classe, pour ne pas
/// se mêler à celui d'un plugin).
class VjodGameFileProvider : FileProvider()
