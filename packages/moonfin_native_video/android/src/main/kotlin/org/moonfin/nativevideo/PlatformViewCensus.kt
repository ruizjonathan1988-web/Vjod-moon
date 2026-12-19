package org.moonfin.nativevideo

/**
 * The plugin's platform views that are alive right now, by kind. Flutter
 * composes each one with hybrid composition, which is where some TV GPU
 * drivers crash, so the app keeps this next to the record of how its process
 * ended.
 */
object PlatformViewCensus {
    private val counts = mutableMapOf<String, Int>()

    /** Called with [describe]'s answer every time a view joins or leaves. */
    @Volatile
    var listener: ((String) -> Unit)? = null

    /** Counts a view of [kind] until the returned call, which only counts once. */
    fun join(kind: String): () -> Unit {
        change(kind, 1)
        var left = false
        return {
            if (!left) {
                left = true
                change(kind, -1)
            }
        }
    }

    // What the player is decoding, so a native crash in the middle of a
    // film says which formats were being decoded (a TV's decoder that dies
    // on one of them is the usual cause).
    private var video = ""
    private var audio = ""
    private var audioDecoder = ""

    // Le décodeur vidéo de l'appareil, et où en était la lecture : un
    // plantage avant tout format (télé Philips, 19/12) ne disait pas si le
    // lecteur attendait encore la source ou montrait déjà l'image.
    private var videoDecoder = ""
    private var playback = ""
    private var picture = false

    fun describe(): String = synchronized(counts) { summary() }

    private fun summary(): String =
        describeViews(counts) + describeMedia(video, audio, audioDecoder, videoDecoder) +
            describeStage(playback, picture)

    /** The video format now decoded, as its MIME type. */
    fun noteVideo(mime: String?) = noteMedia { video = shortCodec(mime) }

    /** The audio format now decoded, as its MIME type. */
    fun noteAudio(mime: String?) = noteMedia { audio = shortCodec(mime) }

    /** The audio decoder now in use (FFmpeg's, or the device's). */
    fun noteAudioDecoder(name: String?) = noteMedia { audioDecoder = name ?: "" }

    /** The video decoder now in use (the device's, by its name). */
    fun noteVideoDecoder(name: String?) = noteMedia { videoDecoder = shortDecoder(name) }

    /** Where the player is: "idle", "buffering", "ready" or "ended". */
    fun notePlayback(state: String) = noteMedia { playback = state }

    /** The first picture of the current source is on screen. */
    fun notePicture() = noteMedia { picture = true }

    /** A new source starts: its decoder and its first picture are still to come. */
    fun noteNewSource() = noteMedia {
        videoDecoder = ""
        picture = false
    }

    private fun noteMedia(change: () -> Unit) {
        val summary = synchronized(counts) {
            change()
            summary()
        }
        listener?.invoke(summary)
    }

    private fun change(kind: String, by: Int) {
        val summary = synchronized(counts) {
            val count = (counts[kind] ?: 0) + by
            if (count > 0) counts[kind] = count else counts.remove(kind)
            if (counts.isEmpty()) {
                video = ""
                audio = ""
                audioDecoder = ""
                videoDecoder = ""
                playback = ""
                picture = false
            }
            summary()
        }
        listener?.invoke(summary)
    }
}

/** "video/hevc" reads "hevc", "audio/vnd.dts.hd" reads "dts.hd". */
internal fun shortCodec(mime: String?): String =
    (mime ?: "").substringAfter('/').removePrefix("vnd.").removePrefix("x-").take(12)

/**
 * "OMX.MTK.VIDEO.DECODER.AVC" reads "mtk.avc", "c2.mtk.hevc.decoder" reads
 * "mtk.hevc": the maker and the format, short enough for the summary.
 */
internal fun shortDecoder(name: String?): String {
    var n = (name ?: "").trim().lowercase()
    for (prefix in listOf("omx.", "c2.")) n = n.removePrefix(prefix)
    for (word in listOf("video.", "decoder.", ".decoder", ".video")) n = n.replace(word, "")
    return n.take(14)
}

/**
 * " v=hevc/mtk.hevc a=eac3", with "/ff" when FFmpeg decodes the audio: short,
 * because Android keeps 128 bytes of the whole summary.
 */
internal fun describeMedia(
    video: String,
    audio: String,
    audioDecoder: String,
    videoDecoder: String = "",
): String {
    val parts = mutableListOf<String>()
    if (video.isNotEmpty()) parts.add(if (videoDecoder.isEmpty()) "v=$video" else "v=$video/$videoDecoder")
    else if (videoDecoder.isNotEmpty()) parts.add("v=?/$videoDecoder")
    if (audio.isNotEmpty()) {
        val ff = if (audioDecoder.contains("ffmpeg", ignoreCase = true)) "/ff" else ""
        parts.add("a=$audio$ff")
    }
    return if (parts.isEmpty()) "" else " " + parts.joinToString(" ")
}

/** "none", or each kind in name order, with a count when there's more than one. */
internal fun describeViews(counts: Map<String, Int>): String =
    if (counts.isEmpty()) {
        "none"
    } else {
        counts.toSortedMap().entries.joinToString(",") { (kind, count) ->
            if (count == 1) kind else "$kind*$count"
        }
    }

/**
 * " s=att" : la lecture attend la source, sans image encore ; " s=buf" : elle
 * attend des données après avoir montré l'image ; " s=ok" : elle joue ;
 * " s=fin" : finie. Rien quand aucun lecteur n'a encore démarré.
 */
internal fun describeStage(playback: String, picture: Boolean): String = when (playback) {
    "buffering" -> if (picture) " s=buf" else " s=att"
    "ready" -> if (picture) " s=ok" else " s=pret"
    "ended" -> " s=fin"
    "idle" -> " s=arret"
    else -> ""
}
