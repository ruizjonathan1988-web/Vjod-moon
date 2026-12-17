package org.moonfin.androidtv

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import com.github.dart_lang.jni.JniPlugin
import com.github.dart_lang.jni_flutter.JniFlutterPlugin
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import dev.fluttercommunity.plus.device_info.DeviceInfoPlusPlugin
import dev.fluttercommunity.plus.packageinfo.PackageInfoPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * VJOD 5.55 : les alertes « nouvel épisode » quand VJOD est fermé. Toutes
 * les 30 minutes (au mieux, Android décide), un moteur Dart sans écran lance
 * `vjodEpisodesBackgroundMain` : la même vérification que dans l'appli,
 * avec la connexion enregistrée.
 */
class VjodEpisodesWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val done = CompletableDeferred<Boolean>()
        var engine: FlutterEngine? = null
        try {
            withContext(Dispatchers.Main) {
                val loader = FlutterInjector.instance().flutterLoader()
                if (!loader.initialized()) {
                    loader.startInitialization(applicationContext)
                    loader.ensureInitializationComplete(applicationContext, null)
                }
                val flutterEngine = FlutterEngine(applicationContext, null, false)
                engine = flutterEngine
                flutterEngine.plugins.add(SharedPreferencesPlugin())
                flutterEngine.plugins.add(PackageInfoPlugin())
                flutterEngine.plugins.add(DeviceInfoPlusPlugin())
                flutterEngine.plugins.add(JniPlugin())
                flutterEngine.plugins.add(JniFlutterPlugin())
                flutterEngine.plugins.add(FlutterSecureStoragePlugin())
                flutterEngine.plugins.add(FlutterLocalNotificationsPlugin())
                MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
                    .setMethodCallHandler { call, result ->
                        when (call.method) {
                            "done" -> {
                                result.success(null)
                                done.complete(call.argument<Boolean>("ok") ?: false)
                            }
                            else -> result.notImplemented()
                        }
                    }
                flutterEngine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "vjodEpisodesBackgroundMain"),
                )
            }
            withTimeoutOrNull(TIMEOUT_MS) { done.await() }
            return Result.success()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            return Result.success()
        } finally {
            withContext(NonCancellable + Dispatchers.Main) {
                runCatching { engine?.destroy() }
            }
        }
    }

    companion object {
        const val CHANNEL = "org.moonfin.androidtv/vjod_episodes"
        private const val UNIQUE = "vjod_episodes"
        private const val TIMEOUT_MS = 90_000L

        fun schedule(context: Context) {
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                UNIQUE,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<VjodEpisodesWorker>(30, TimeUnit.MINUTES)
                    .setInitialDelay(15, TimeUnit.MINUTES)
                    .setConstraints(
                        Constraints.Builder()
                            .setRequiredNetworkType(NetworkType.CONNECTED)
                            .setRequiresBatteryNotLow(true)
                            .build(),
                    )
                    .build(),
            )
        }
    }
}
