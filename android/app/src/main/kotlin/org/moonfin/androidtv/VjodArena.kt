package org.moonfin.androidtv

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.view.PixelCopy
import android.view.Surface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.Locale

/**
 * VJOD 5.89, VJOD Arena : une petite image du jeu en cours pour la chaîne
 * Arena, et la voix de Pop.
 *
 * Rien ici ne touche au moteur de jeu : PixelCopy relit la dernière image déjà
 * affichée, et la compression se fait sur son propre fil. En cas de refus
 * (appareil, surface partie entre-temps), la réponse est null, jamais une
 * erreur.
 */
class VjodArena(
    context: Context,
    private val gameSurface: () -> Surface?,
) {
    companion object {
        const val CHANNEL = "vjod/arena"
        private const val JPEG_QUALITY = 70
    }

    private val appContext = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var worker: HandlerThread? = null

    // L'image relue, gardée d'un envoi à l'autre (fil « vjod.arena » seulement).
    private var picture: Bitmap? = null

    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var waiting: String? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "frame" -> frame(
                (call.argument<Int>("width") ?: 320).coerceIn(16, 640),
                (call.argument<Int>("height") ?: 240).coerceIn(16, 640),
                result,
            )
            "speak" -> {
                speak(call.argument<String>("text") ?: "")
                result.success(null)
            }
            "hush" -> {
                waiting = null
                runCatching { tts?.stop() }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun workerHandler(): Handler {
        val running = worker ?: HandlerThread("vjod.arena").also {
            it.start()
            worker = it
        }
        return Handler(running.looper)
    }

    private fun frame(width: Int, height: Int, result: MethodChannel.Result) {
        val surface = gameSurface()
        if (surface == null || !surface.isValid) {
            result.success(null)
            return
        }
        val handler = workerHandler()
        // Jusqu'à Android 13, PixelCopy copie dans le fil qui l'appelle : sur le
        // fil principal, chaque image envoyée retardait les boutons du joueur.
        val queued = handler.post {
            try {
                val bitmap = pictureOf(width, height)
                PixelCopy.request(surface, bitmap, { status ->
                    val jpeg = if (status == PixelCopy.SUCCESS) encode(bitmap) else null
                    main.post { result.success(jpeg) }
                }, handler)
            } catch (e: Exception) {
                // La surface vient de partir (jeu quitté, veille).
                main.post { result.success(null) }
            }
        }
        if (!queued) result.success(null)
    }

    private fun pictureOf(width: Int, height: Int): Bitmap {
        val kept = picture
        if (kept != null && kept.width == width && kept.height == height) return kept
        return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { picture = it }
    }

    private fun encode(bitmap: Bitmap): ByteArray? = runCatching {
        val out = ByteArrayOutputStream(32 * 1024)
        if (bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, out)) out.toByteArray() else null
    }.getOrNull()

    private fun speak(text: String) {
        if (text.isBlank()) return
        if (tts == null) {
            waiting = text
            tts = TextToSpeech(appContext) { status ->
                main.post {
                    val engine = tts
                    if (status == TextToSpeech.SUCCESS && engine != null) {
                        val french = runCatching { engine.setLanguage(Locale.FRANCE) }
                            .getOrDefault(TextToSpeech.LANG_NOT_SUPPORTED)
                        ttsReady = french >= TextToSpeech.LANG_AVAILABLE
                        runCatching { engine.setPitch(1.15f) }
                        waiting?.let { say(it) }
                    }
                    waiting = null
                }
            }
            return
        }
        if (ttsReady) say(text) else waiting = text
    }

    private fun say(text: String) {
        if (!ttsReady) return
        runCatching { tts?.speak(text, TextToSpeech.QUEUE_ADD, null, "vjod-arena") }
    }

    fun dispose() {
        runCatching { tts?.stop() }
        runCatching { tts?.shutdown() }
        tts = null
        ttsReady = false
        worker?.quitSafely()
        worker = null
    }
}
