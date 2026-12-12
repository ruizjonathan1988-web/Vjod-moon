package org.moonfin.androidtv

import android.content.Context
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Ouvre Moonlight sur un jeu du PC de jeu (Sunshine). VJOD ne fait que
/// passer le nom du PC et du jeu à l'activité ShortcutTrampoline de
/// Moonlight, qui démarre la partie sur un PC déjà appairé.
object GamePcLauncher {
    const val CHANNEL = "org.moonfin.vjod/game_pc"

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isInstalled" -> {
                val packages = call.argument<List<String>>("packages") ?: emptyList()
                result.success(installed(context, packages) != null)
            }
            "launch" -> {
                val packages = call.argument<List<String>>("packages") ?: emptyList()
                val activity = call.argument<String>("activity")
                val extras = call.argument<Map<String, String>>("extras") ?: emptyMap()
                val pkg = installed(context, packages)
                if (pkg == null || activity == null) {
                    result.success(false)
                    return
                }
                val intent = Intent().setClassName(pkg, activity)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                for ((key, value) in extras) intent.putExtra(key, value)
                try {
                    context.startActivity(intent)
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "openStore" -> {
                val pkg = call.argument<String>("package")
                result.success(pkg != null && openStore(context, pkg))
            }
            else -> result.notImplemented()
        }
    }

    private fun installed(context: Context, packages: List<String>): String? {
        val pm = context.packageManager
        return packages.firstOrNull { pkg ->
            pm.getLeanbackLaunchIntentForPackage(pkg) != null ||
                pm.getLaunchIntentForPackage(pkg) != null
        }
    }

    private fun openStore(context: Context, pkg: String): Boolean {
        val targets = listOf(
            Uri.parse("market://details?id=$pkg"),
            Uri.parse("amzn://apps/android?p=$pkg"),
            Uri.parse("https://play.google.com/store/apps/details?id=$pkg"),
        )
        for (uri in targets) {
            val intent = Intent(Intent.ACTION_VIEW, uri)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }
}
