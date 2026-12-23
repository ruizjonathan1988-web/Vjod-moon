package org.moonfin.androidtv

import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class GenaEventReaderTest {

    private fun event(body: String, length: Any = body.toByteArray().size) =
        "NOTIFY /notify HTTP/1.1\r\nHOST: 192.168.1.20:4000\r\nCONTENT-LENGTH: $length\r\n\r\n$body"

    private fun read(text: String) = GenaEventReader.read(text.byteInputStream())

    @Test
    fun `an event gives its body`() {
        assertEquals("<LastChange/>", read(event("<LastChange/>")))
    }

    @Test
    fun `a title with accents is read whole, its length is in bytes`() {
        val body = "<LastChange>L’été à la mer, 日本</LastChange>"
        assertEquals(body, read(event(body)))
    }

    @Test
    fun `the length ends the body, the connection may stay open`() {
        val open = object : InputStream() {
            private val sent = ByteArrayInputStream(event("<été/>").toByteArray())
            override fun read(): Int =
                sent.read().also { check(it >= 0) { "waited for more than the body" } }
            override fun read(b: ByteArray, off: Int, len: Int): Int =
                sent.read(b, off, len).also { check(it >= 0) { "waited for more than the body" } }
        }
        assertEquals("<été/>", GenaEventReader.read(open))
    }

    @Test
    fun `an event with no body, or no readable length, is empty`() {
        assertEquals("", read("NOTIFY /notify HTTP/1.1\r\n\r\n"))
        assertEquals("", read(event("x", length = 0)))
        assertEquals("", read(event("x", length = -5)))
        assertEquals("", read(event("x", length = "beaucoup")))
        assertEquals("", read(""))
    }

    @Test
    fun `a body cut short gives what came`() {
        assertEquals("<Last", read(event("<Last", length = 400)))
    }

    @Test
    fun `more than an event ever needs is refused`() {
        assertThrows(IOException::class.java) { read(event("x", length = 2_000_000_000)) }
        assertThrows(IOException::class.java) {
            GenaEventReader.read(object : InputStream() {
                override fun read(): Int = 'a'.code
            })
        }
    }
}
