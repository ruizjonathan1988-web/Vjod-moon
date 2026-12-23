package org.moonfin.androidtv

import java.io.IOException
import java.io.InputStream

/**
 * Reads an event a DLNA renderer posts: a few headers, then a body whose
 * length it announces, in bytes.
 *
 * Whatever is on the home network can post here, so both parts are bounded. A
 * real event is a few kilobytes long.
 */
internal object GenaEventReader {
    private const val MAX_HEADER_BYTES = 16 * 1024
    private const val MAX_BODY_BYTES = 256 * 1024

    /** The body of the event, empty when it has none. */
    fun read(input: InputStream): String {
        val stream = input.buffered()
        val length = readHeaders(stream)
            .find { it.startsWith("Content-Length:", ignoreCase = true) }
            ?.substringAfter(":")?.trim()?.toIntOrNull() ?: 0
        if (length <= 0) return ""
        if (length > MAX_BODY_BYTES) throw IOException("Event too long")
        val body = ByteArray(length)
        var read = 0
        while (read < length) {
            val n = stream.read(body, read, length - read)
            if (n < 0) break
            read += n
        }
        return String(body, 0, read, Charsets.UTF_8)
    }

    private fun readHeaders(stream: InputStream): List<String> {
        val lines = mutableListOf<String>()
        val line = StringBuilder()
        repeat(MAX_HEADER_BYTES) {
            when (val byte = stream.read()) {
                -1 -> return lines
                '\r'.code -> Unit
                '\n'.code -> {
                    if (line.isEmpty()) return lines
                    lines.add(line.toString())
                    line.setLength(0)
                }
                else -> line.append(byte.toChar())
            }
        }
        throw IOException("Headers too long")
    }
}
